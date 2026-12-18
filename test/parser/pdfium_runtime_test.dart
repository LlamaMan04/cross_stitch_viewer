import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

import 'support/pdfium_test_worker.dart';

/// Exercises process initialization across disposable worker instances.
void main() {
  // Flutter's test runner is outside the application bundle.
  final worker = pdfiumTestWorker();

  test('rejects input above the process limit before staging a copy', () async {
    const processLimit = 256 * 1024 * 1024;
    final bytes = Uint8List(processLimit + 1);
    final runtime = PdfiumRuntime(
      maxSourceBytes: processLimit + 1,
      workerExecutable: worker,
    );
    try {
      await expectLater(
        runtime.pageCount(bytes, CancellationToken()),
        throwsA(
          isA<PdfEngineException>().having(
            (error) => error.kind,
            'kind',
            PdfEngineFailureKind.resourceLimit,
          ),
        ),
      );
    } finally {
      await runtime.close();
    }
  });

  test('missing helper produces a redacted worker failure', () async {
    if (!Platform.isWindows && !Platform.isLinux) return;
    final runtime = PdfiumRuntime(
      maxSourceBytes: 10,
      workerExecutable: File('missing_pdfium_worker.exe').absolute.path,
    );
    try {
      await expectLater(
        runtime.pageCount(Uint8List(0), CancellationToken()),
        throwsA(
          isA<PdfEngineException>().having(
            (error) => error.kind,
            'kind',
            PdfEngineFailureKind.workerFailure,
          ),
        ),
      );
    } finally {
      await runtime.close();
    }
  });

  test('rejects concurrent requests and observes cancellation', () async {
    final bytes = File('test/parser/engine_fixtures/vector_grid_text.pdf')
        .readAsBytesSync();
    final runtime = PdfiumRuntime(
      maxSourceBytes: bytes.length,
      workerExecutable: worker,
    );
    try {
      final cancelled = CancellationToken()..cancel();
      await expectLater(
        runtime.pageCount(bytes, cancelled),
        throwsA(isA<ParseOperationCancelled>()),
      );
      final token = CancellationToken();
      final first = runtime.pageCount(bytes, token);
      await expectLater(
        runtime.pageCount(bytes, CancellationToken()),
        throwsA(
          isA<PdfEngineException>().having(
            (error) => error.kind,
            'kind',
            PdfEngineFailureKind.resourceLimit,
          ),
        ),
      );
      token.cancel();
      await expectLater(first, throwsA(isA<ParseOperationCancelled>()));
      expect(
        await runtime.pageCount(bytes, CancellationToken()),
        greaterThan(0),
      );
    } finally {
      await runtime.close();
    }
  });

  test('workers reopen documents and clean up after failures', () async {
    final bytes = File('test/parser/engine_fixtures/vector_grid_text.pdf')
        .readAsBytesSync();
    for (var i = 0; i < 2; i++) {
      final runtime = PdfiumRuntime(
        maxSourceBytes: bytes.length,
        workerExecutable: worker,
      );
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
