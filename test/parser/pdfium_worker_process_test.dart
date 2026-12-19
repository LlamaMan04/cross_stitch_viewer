import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Exercises process failures in a standalone helper, never in the test runner.
void main() {
  final helper = File(
    'build/pdfium_controllable_worker${Platform.isWindows ? '.exe' : ''}',
  ).absolute;
  final supported = Platform.isWindows || Platform.isLinux;
  final failure = isA<PdfEngineException>().having(
    (error) => error.kind,
    'kind',
    PdfEngineFailureKind.workerFailure,
  );
  final limit = isA<PdfEngineException>().having(
    (error) => error.kind,
    'kind',
    PdfEngineFailureKind.resourceLimit,
  );

  PdfiumRuntime runtime([String mode = 'request', String? pidFile]) =>
      PdfiumRuntime(
        maxSourceBytes: 1024,
        workerExecutable: helper.path,
        workerArguments: [mode, ?pidFile],
        startupTimeout: const Duration(seconds: 2),
        shutdownGrace: const Duration(milliseconds: 100),
      );

  Future<int> request(
    PdfiumRuntime worker,
    int scenario, {
    CancellationToken? cancellation,
    Duration operation = const Duration(seconds: 3),
    Duration job = const Duration(seconds: 5),
  }) => worker.pageCount(
    Uint8List.fromList([scenario]),
    cancellation ?? CancellationToken(),
    operationTimeout: operation,
    jobTimeout: job,
  );

  ParserResourceLimits limits() => ParserResourceLimits(
    sourceBytes: 1024,
    pages: 10,
    decompressedBytes: 1024,
    objects: 100,
    nestingDepth: 10,
    imageDimension: 64,
    imagePixels: 4096,
    renderDpi: 72,
    crops: 10,
    stageTime: const Duration(seconds: 2),
    jobTime: const Duration(seconds: 5),
    stageMemoryBytes: 1024 * 1024,
    totalMemoryBytes: 2 * 1024 * 1024,
  );

  setUpAll(() async {
    if (!supported) return;
    await helper.parent.create(recursive: true);
    final result = await Process.run('dart', [
      'compile',
      'exe',
      'test/parser/support/pdfium_controllable_worker.dart',
      '-o',
      helper.path,
    ], runInShell: Platform.isWindows);
    if (result.exitCode != 0) {
      fail('Could not build process test helper: ${result.stderr}');
    }
  });

  for (final mode in ['startupCrash', 'badHello', 'brokenPipe']) {
    test('redacts $mode failure', () async {
      final worker = runtime(mode);
      try {
        await expectLater(request(worker, 0), throwsA(failure));
      } finally {
        await worker.close();
      }
    }, skip: !supported);
  }

  for (final scenario in [2, 3, 4, 5, 6, 7]) {
    test(
      'failure $scenario is contained and the next worker succeeds',
      () async {
        final worker = runtime();
        try {
          await expectLater(request(worker, scenario), throwsA(failure));
          expect(await request(worker, 0), 2);
        } finally {
          await worker.close();
        }
      },
      skip: !supported,
    );
  }

  test('startup deadline terminates a stalled helper', () async {
    final worker = runtime('startupHang');
    final clock = Stopwatch()..start();
    try {
      await expectLater(request(worker, 0), throwsA(limit));
      expect(clock.elapsed, lessThan(const Duration(seconds: 8)));
    } finally {
      await worker.close();
    }
  }, skip: !supported);

  test('job deadline and cancellation also interrupt startup', () async {
    final worker = runtime('startupHang');
    try {
      await expectLater(
        request(worker, 0, job: const Duration(milliseconds: 300)),
        throwsA(limit),
      );
      final cancellation = CancellationToken();
      final pending = request(worker, 0, cancellation: cancellation);
      Timer(const Duration(milliseconds: 300), cancellation.cancel);
      await expectLater(pending, throwsA(isA<ParseOperationCancelled>()));
    } finally {
      await worker.close();
    }
  }, skip: !supported);

  test(
    'operation and job deadlines terminate blocked work and recover',
    () async {
      final worker = runtime();
      try {
        await expectLater(
          request(worker, 1, operation: const Duration(milliseconds: 500)),
          throwsA(limit),
        );
        expect(await request(worker, 0), 2);
        await expectLater(
          request(worker, 1, job: const Duration(milliseconds: 500)),
          throwsA(limit),
        );
        expect(await request(worker, 0), 2);
      } finally {
        await worker.close();
      }
    },
    skip: !supported,
  );

  test('versioned extraction request transfers a bounded payload', () async {
    final worker = runtime();
    try {
      final payload = await worker.extractPageEvidence(
        Uint8List.fromList([8]),
        0,
        limits(),
        CancellationToken(),
      );
      expect(payload, [1, 0, 0, 0]);
    } finally {
      await worker.close();
    }
  }, skip: !supported);

  test('extraction operation deadline terminates a blocked worker', () async {
    final worker = runtime();
    final bounded = ParserResourceLimits(
      sourceBytes: 1024,
      pages: 10,
      decompressedBytes: 1024,
      objects: 100,
      nestingDepth: 10,
      imageDimension: 64,
      imagePixels: 4096,
      renderDpi: 72,
      crops: 10,
      stageTime: const Duration(milliseconds: 300),
      jobTime: const Duration(seconds: 2),
      stageMemoryBytes: 1024 * 1024,
      totalMemoryBytes: 2 * 1024 * 1024,
    );
    try {
      await expectLater(
        worker.extractPageEvidence(
          Uint8List.fromList([1]),
          0,
          bounded,
          CancellationToken(),
        ),
        throwsA(limit),
      );
    } finally {
      await worker.close();
    }
  }, skip: !supported);

  test(
    'cancellation interrupts blocked work and permits a later job',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'pdfium_worker_test_',
      );
      final pidFile = File('${directory.path}${Platform.pathSeparator}pid');
      final worker = runtime('request', pidFile.path);
      final token = CancellationToken();
      try {
        final pending = request(worker, 1, cancellation: token);
        // Wait until the helper has consumed the request and entered its hang.
        for (var i = 0; i < 100 && !pidFile.existsSync(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        expect(pidFile.existsSync(), isTrue);
        final childPid = int.parse(await pidFile.readAsString());
        token.cancel();
        await expectLater(pending, throwsA(isA<ParseOperationCancelled>()));
        if (Platform.isLinux) {
          expect(Directory('/proc/$childPid').existsSync(), isFalse);
        } else {
          final processes = await Process.run('tasklist', [
            '/FI',
            'PID eq $childPid',
            '/NH',
          ]);
          expect(processes.stdout.toString(), isNot(contains(' $childPid ')));
        }
        expect(await request(worker, 0), 2);
      } finally {
        await worker.close();
        await directory.delete(recursive: true);
      }
    },
    skip: !supported,
  );
}
