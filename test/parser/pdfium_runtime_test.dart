import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Exercises process initialization across disposable worker instances.
void main() {
  test('workers reopen documents and clean up after failures', () async {
    final bytes = File('test/parser/engine_fixtures/vector_grid_text.pdf')
        .readAsBytesSync();
    for (var i = 0; i < 2; i++) {
      final runtime = PdfiumRuntime(maxSourceBytes: bytes.length);
      expect(
        await runtime.pageCount(bytes, CancellationToken()),
        greaterThan(0),
      );
      await expectLater(
        runtime.pageCount(Uint8List(0), CancellationToken()),
        throwsA(isA<PdfEngineException>()),
      );
      expect(
        await runtime.pageCount(bytes, CancellationToken()),
        greaterThan(0),
      );
      await runtime.close();
      await expectLater(
        runtime.pageCount(bytes, CancellationToken()),
        throwsA(isA<PdfEngineException>()),
      );
    }
  });
}
