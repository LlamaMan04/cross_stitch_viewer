import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_engine.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Tests source policy against the actual native worker.
void main() {
  test(
    'inspection enforces source limits and reports unknown encryption',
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
        workerExecutable: Platform.isWindows
            ? File('build/windows/x64/runner/Release/pdfium_worker.exe')
                  .absolute
                  .path
            : null,
      );
      final engine = PdfiumEngine(runtime);
      try {
        final result = await engine.inspect(
          bytes,
          options.limits,
          CancellationToken(),
        );
        expect(result.pageCount, 1);
        expect(result.isEncrypted, isNull);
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
