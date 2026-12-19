import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_engine.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

import 'support/pdfium_test_worker.dart';

/// Tests source policy against the actual native worker.
void main() {
  test('rejects password and empty-password encrypted documents', () async {
    final runtime = PdfiumRuntime(
      maxSourceBytes: 1024 * 1024,
      workerExecutable: pdfiumTestWorker(),
    );
    try {
      for (final name in [
        'encrypted_password.pdf',
        'encrypted_empty_password.pdf',
      ]) {
        final bytes = File('test/parser/engine_fixtures/$name')
            .readAsBytesSync();
        await expectLater(
          runtime.pageCount(bytes, CancellationToken()),
          throwsA(
            isA<PdfEngineException>().having(
              (error) => error.kind,
              'kind',
              PdfEngineFailureKind.encrypted,
            ),
          ),
        );
      }
    } finally {
      await runtime.close();
    }
  });
  test(
    'inspection enforces source limits and reports unencrypted sources',
    () async {
      final bytes = File('test/parser/engine_fixtures/vector_grid_text.pdf')
          .readAsBytesSync();
      final options = ParserOptions(
        maxSourceBytes: bytes.length,
        maxPages: 2,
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
        final result = await engine.inspect(
          bytes,
          options.limits,
          CancellationToken(),
        );
        expect(result.pageCount, 1);
        expect(result.isEncrypted, isFalse);
        await expectLater(
          engine.inspect(
            Uint8List(bytes.length + 1),
            options.limits,
            CancellationToken(),
          ),
          throwsA(
            isA<PdfEngineException>().having(
              (e) => e.kind,
              'kind',
              PdfEngineFailureKind.resourceLimit,
            ),
          ),
        );
        await expectLater(
          engine.inspect(Uint8List(0), options.limits, CancellationToken()),
          throwsA(
            isA<PdfEngineException>().having(
              (e) => e.kind,
              'kind',
              PdfEngineFailureKind.malformed,
            ),
          ),
        );
      } finally {
        await runtime.close();
      }
    },
  );
}
