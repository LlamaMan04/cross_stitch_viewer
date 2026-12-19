import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_engine.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

import 'support/pdfium_test_worker.dart';

/// Constructs a valid two-page PDF with byte-accurate cross references.
Uint8List _twoPagePdf() {
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>',
  ];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = buffer.length;
  buffer.write('xref\n0 5\n0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write('trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return Uint8List.fromList(ascii.encode(buffer.toString()));
}

/// Exercises the actual worker at source and page-count boundaries.
void main() {
  test(
    'inspection rejects malformed and truncated input and excessive pages',
    () async {
      final bytes = _twoPagePdf();
      final options = ParserOptions(
        maxSourceBytes: bytes.length,
        maxPages: 1,
        maxRenderDpi: 100,
        maxImagePixels: 100,
        timeout: const Duration(seconds: 5),
        stageMemoryBytes: 1024,
        enableOcr: false,
        ocrLocales: {},
        reviewConfidenceThreshold: .8,
        featureProfileVersion: '1',
        parserVersion: '1',
      );
      final runtime = PdfiumRuntime(
        maxSourceBytes: bytes.length + 1,
        workerExecutable: pdfiumTestWorker(),
      );
      final engine = PdfiumEngine(runtime);
      try {
        Future<void> expectFailure(
          Uint8List input,
          PdfEngineFailureKind kind,
        ) async {
          await expectLater(
            engine.inspect(input, options.limits, CancellationToken()),
            throwsA(
              isA<PdfEngineException>().having(
                (error) => error.kind,
                'kind',
                kind,
              ),
            ),
          );
        }

        await expectFailure(bytes, PdfEngineFailureKind.resourceLimit);
        await expectFailure(
          Uint8List(bytes.length + 1),
          PdfEngineFailureKind.resourceLimit,
        );
        await expectFailure(Uint8List(0), PdfEngineFailureKind.malformed);
        await expectFailure(
          Uint8List.fromList(ascii.encode('not a PDF')),
          PdfEngineFailureKind.malformed,
        );
        await expectFailure(
          File('test/parser/engine_fixtures/truncated_page_tree.pdf')
              .readAsBytesSync(),
          PdfEngineFailureKind.malformed,
        );
      } finally {
        await runtime.close();
      }
    },
  );
}
