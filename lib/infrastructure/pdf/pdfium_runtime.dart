import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_flutter/pdfium_flutter.dart';

import '../../parser/interfaces/pdf_engine.dart';
import '../../parser/models/parser_options.dart';
import '../../parser/models/parser_progress.dart';

/// Maximum source size accepted by the disposable process protocol.
const int _maxProcessSourceBytes = 256 * 1024 * 1024;

/// Largest extraction evidence payload accepted from a helper process.
const int _maxProcessEvidenceBytes = 16 * 1024 * 1024;

/// Redacted failure values sent by the worker.
enum _WorkerFailure { encrypted, malformed, worker }

/// One typed, source-free worker response.
class _WorkerReply {
  /// Copies the bounded payload returned by one completed worker job.
  _WorkerReply(this.type, this.payload);

  /// Versioned protocol result type.
  final int type;

  /// Bounded operation result bytes.
  final Uint8List payload;
}

/// Deadlines and cancellation for one disposable process job.
class _WorkerDeadline {
  /// Starts the startup and overall job clocks.
  _WorkerDeadline(
    CancellationToken cancellation,
    Duration startup,
    Duration job,
  ) {
    _job = Timer(job, _timeout);
    _phase = Timer(startup, _timeout);
    cancellation.whenCancelled.then((_) {
      if (!_aborted.isCompleted) {
        _aborted.complete(const ParseOperationCancelled());
      }
    });
  }

  /// The first cancellation or deadline to occur.
  final Completer<Object> _aborted = Completer<Object>();

  /// Timer for the current startup or operation phase.
  late Timer _phase;

  /// Timer for the entire process job.
  late Timer _job;

  /// Signals a resource limit without exposing process details.
  void _timeout() {
    if (!_aborted.isCompleted) {
      _aborted.complete(
        const PdfEngineException(PdfEngineFailureKind.resourceLimit),
      );
    }
  }

  /// Replaces the startup clock with the operation clock.
  void startOperation(Duration duration) {
    _phase.cancel();
    _phase = Timer(duration, _timeout);
  }

  /// Races an asynchronous step against cancellation and deadlines.
  Future<T> guard<T>(Future<T> operation) => Future.any<T>([
    operation,
    _aborted.future.then<T>((error) => throw error),
  ]);

  /// Releases timers after the worker has finished.
  void dispose() {
    _phase.cancel();
    _job.cancel();
  }
}

/// A disposable worker for PDFium inspection.
///
/// Isolate-based PDFium users must participate in the package gate and leave
/// the library initialized until process termination.
class PdfiumRuntime {
  /// Creates a worker with an upper bound on accepted source bytes.
  PdfiumRuntime({
    required this.maxSourceBytes,
    this.workerExecutable,
    this.workerArguments = const [],
    this.startupTimeout = const Duration(seconds: 15),
    this.shutdownGrace = const Duration(milliseconds: 250),
  }) {
    if (maxSourceBytes <= 0) throw ArgumentError.value(maxSourceBytes);
    if (startupTimeout <= Duration.zero || shutdownGrace < Duration.zero) {
      throw ArgumentError('Invalid worker timing policy.');
    }
  }

  /// Largest request accepted before copying or allocating native memory.
  final int maxSourceBytes;

  /// Optional absolute helper path, primarily for integration tests.
  final String? workerExecutable;

  /// Arguments for a custom helper, used by the process test harness.
  final List<String> workerArguments;

  /// Maximum time to launch a process and receive its handshake.
  final Duration startupTimeout;

  /// Time allowed for natural exit before forcing termination.
  final Duration shutdownGrace;

  /// Serializes requests and ensures close waits for active work.
  Future<void> _tail = Future.value();

  /// Whether shutdown has begun.
  bool _closed = false;

  /// Requests are assigned monotonically increasing identifiers.
  int _nextId = 0;

  /// Worker command port after startup.
  SendPort? _commands;

  /// Worker isolate, retained until shutdown.
  Isolate? _isolate;

  /// Receives worker messages and exit notifications.
  ReceivePort? _responses;

  /// Pending response for the sole active request.
  Completer<Object?>? _pending;

  /// Starts the worker and resolves its command port.
  Future<void> _start() async {
    if (_commands != null) return;
    final port = ReceivePort();
    _responses = port;
    final ready = Completer<SendPort>();
    port.listen((message) {
      if (message is SendPort && !ready.isCompleted) {
        ready.complete(message);
      } else if (message == null) {
        _closed = true;
        if (!ready.isCompleted) {
          ready.completeError(
            const PdfEngineException(PdfEngineFailureKind.workerFailure),
          );
        }
        final pending = _pending;
        if (pending != null && !pending.isCompleted) {
          pending.completeError(
            const PdfEngineException(PdfEngineFailureKind.workerFailure),
          );
        }
      } else if (message is List &&
          message.length == 2 &&
          message[0] == _nextId) {
        final pending = _pending;
        if (pending != null && !pending.isCompleted) {
          pending.complete(message[1]);
        }
      }
    });
    try {
      _isolate = await Isolate.spawn(
        _pdfiumWorker,
        port.sendPort,
        onExit: port.sendPort,
        onError: port.sendPort,
        errorsAreFatal: true,
      );
      _commands = await ready.future;
    } catch (_) {
      port.close();
      rethrow;
    }
  }

  /// Opens a source for one operation and returns its page count.
  ///
  /// Rejects protected sources before returning the count.
  Future<int> pageCount(
    Uint8List bytes,
    CancellationToken cancellation, {
    Duration operationTimeout = const Duration(minutes: 30),
    Duration jobTimeout = const Duration(hours: 2),
  }) {
    if (operationTimeout <= Duration.zero || jobTimeout <= Duration.zero) {
      return Future.error(ArgumentError('Invalid worker deadline.'));
    }
    if (_closed) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.workerFailure),
      );
    }
    final effectiveMaxSourceBytes = maxSourceBytes < _maxProcessSourceBytes
        ? maxSourceBytes
        : _maxProcessSourceBytes;
    if (bytes.length > effectiveMaxSourceBytes) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.resourceLimit),
      );
    }
    // Bound the queue to one request so copied source data cannot accumulate.
    if (_busy) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.resourceLimit),
      );
    }
    _busy = true;
    final copy = Uint8List.fromList(bytes);
    final result = Completer<int>();
    _tail = _tail.then((_) async {
      try {
        if (cancellation.isCancelled) throw const ParseOperationCancelled();
        if (Platform.isWindows || Platform.isLinux) {
          final value = await _processPageCount(
            copy,
            cancellation,
            operationTimeout,
            jobTimeout,
          );
          if (cancellation.isCancelled) throw const ParseOperationCancelled();
          result.complete(value);
          return;
        }
        await _start();
        if (cancellation.isCancelled) throw const ParseOperationCancelled();
        final id = ++_nextId;
        final response = Completer<Object?>();
        _pending = response;
        _commands!.send([
          id,
          TransferableTypedData.fromList([copy]),
        ]);
        final value = await response.future;
        _pending = null;
        if (cancellation.isCancelled) throw const ParseOperationCancelled();
        if (value is int && value >= 0) {
          result.complete(value);
        } else {
          final kind = value == _WorkerFailure.encrypted
              ? PdfEngineFailureKind.encrypted
              : value == _WorkerFailure.malformed
              ? PdfEngineFailureKind.malformed
              : PdfEngineFailureKind.workerFailure;
          throw PdfEngineException(kind);
        }
      } catch (error) {
        result.completeError(
          error is PdfEngineException || error is ParseOperationCancelled
              ? error
              : const PdfEngineException(PdfEngineFailureKind.workerFailure),
        );
      } finally {
        _pending = null;
        _busy = false;
      }
    });
    return result.future;
  }

  /// Extracts one page through the disposable desktop worker protocol.
  Future<Uint8List> extractPageEvidence(
    Uint8List bytes,
    int pageIndex,
    ParserResourceLimits limits,
    CancellationToken cancellation,
  ) {
    if (cancellation.isCancelled) {
      return Future.error(const ParseOperationCancelled());
    }
    if (!Platform.isWindows && !Platform.isLinux) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.unsupported),
      );
    }
    if (_closed) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.workerFailure),
      );
    }
    final effectiveMaxSourceBytes = maxSourceBytes < _maxProcessSourceBytes
        ? maxSourceBytes
        : _maxProcessSourceBytes;
    if (bytes.length > effectiveMaxSourceBytes ||
        pageIndex < 0 ||
        pageIndex > 0x7fffffff ||
        pageIndex >= limits.pages) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.resourceLimit),
      );
    }
    if (limits.stageTime <= Duration.zero || limits.jobTime <= Duration.zero) {
      return Future.error(ArgumentError('Invalid worker deadline.'));
    }
    if (_busy) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.resourceLimit),
      );
    }
    _busy = true;
    final copy = Uint8List.fromList(bytes);
    final result = Completer<Uint8List>();
    final evidenceLimit = limits.stageMemoryBytes ~/ 2;
    final boundedEvidenceLimit = evidenceLimit < _maxProcessEvidenceBytes
        ? (evidenceLimit > 0 ? evidenceLimit : 1)
        : _maxProcessEvidenceBytes;
    _tail = _tail.then((_) async {
      try {
        if (cancellation.isCancelled) throw const ParseOperationCancelled();
        final reply = await _processRequest(
          copy,
          cancellation,
          operation: 2,
          pageIndex: pageIndex,
          objectLimit: limits.objects > 0x7fffffff
              ? 0x7fffffff
              : limits.objects,
          depthLimit: limits.nestingDepth > 1024 ? 1024 : limits.nestingDepth,
          evidenceLimit: boundedEvidenceLimit,
          operationTimeout: limits.stageTime,
          jobTimeout: limits.jobTime,
        );
        if (cancellation.isCancelled) throw const ParseOperationCancelled();
        if (reply.type == 4) {
          result.complete(reply.payload);
        } else {
          throw _failureForReply(reply.type);
        }
      } catch (error) {
        result.completeError(
          error is PdfEngineException || error is ParseOperationCancelled
              ? error
              : const PdfEngineException(PdfEngineFailureKind.workerFailure),
        );
      } finally {
        _busy = false;
      }
    });
    return result.future;
  }

  /// Whether a request already owns the bounded worker queue.
  bool _busy = false;

  /// Runs one inspection in a fresh process and reaps it on every path.
  Future<int> _processPageCount(
    Uint8List bytes,
    CancellationToken cancellation,
    Duration operationTimeout,
    Duration jobTimeout,
  ) async {
    final reply = await _processRequest(
      bytes,
      cancellation,
      operation: 1,
      operationTimeout: operationTimeout,
      jobTimeout: jobTimeout,
    );
    if (reply.type != 1 || reply.payload.length != 4) {
      throw _failureForReply(reply.type);
    }
    final count = ByteData.sublistView(reply.payload)
        .getUint32(0, Endian.little);
    if (count > 0x7fffffff) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    return count;
  }

  /// Maps a versioned helper result to its stable public failure category.
  PdfEngineException _failureForReply(int type) => PdfEngineException(
    type == 2
        ? PdfEngineFailureKind.encrypted
        : type == 3
        ? PdfEngineFailureKind.malformed
        : type == 6
        ? PdfEngineFailureKind.resourceLimit
        : PdfEngineFailureKind.workerFailure,
  );

  /// Runs one bounded operation in a fresh process and reaps it on every path.
  Future<_WorkerReply> _processRequest(
    Uint8List bytes,
    CancellationToken cancellation, {
    required int operation,
    int pageIndex = 0,
    int objectLimit = 0,
    int depthLimit = 0,
    int evidenceLimit = 0,
    required Duration operationTimeout,
    required Duration jobTimeout,
  }) async {
    if (bytes.length > _maxProcessSourceBytes) {
      throw const PdfEngineException(PdfEngineFailureKind.resourceLimit);
    }
    final executable =
        workerExecutable ??
        File(Platform.resolvedExecutable).parent.uri
            .resolve(Platform.isWindows ? 'pdfium_worker.exe' : 'pdfium_worker')
            .toFilePath();
    if (!File(executable).isAbsolute) {
      throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
    }
    final deadline = _WorkerDeadline(cancellation, startupTimeout, jobTimeout);
    final started = Process.start(executable, workerArguments);
    late final Process process;
    try {
      process = await deadline.guard(started);
    } catch (_) {
      // If spawning completes after cancellation, dispose of the late child.
      unawaited(
        started.then((child) async {
          // A late child has no normal pipe listeners, so drain both outputs.
          final pipes = Future.wait([
            child.stdout.drain<void>(),
            child.stderr.drain<void>(),
            child.stdin.done,
          ]).then<void>((_) {}, onError: (Object _) {});
          try {
            await _stopProcess(child);
          } finally {
            await pipes;
          }
        }, onError: (Object _) {}),
      );
      deadline.dispose();
      rethrow;
    }
    // Attach error handlers immediately so broken pipes never escape as
    // unhandled asynchronous errors or expose native error details.
    final stdinDone = process.stdin.done.then<bool>(
      (_) => true,
      onError: (Object _) => false,
    );
    final stderrDone = process.stderr.drain<void>().then<bool>(
      (_) => true,
      onError: (Object _) => false,
    );
    final iterator = StreamIterator<List<int>>(process.stdout);
    var exitedNormally = false;
    try {
      // Read framed messages with a strict total bound, including trailing data.
      final chunks = <Uint8List?>[];
      var currentChunk = 0;
      var currentChunkOffset = 0;
      var totalOutputBytes = 0;
      var consumedOutputBytes = 0;

      // A nonzero exit must fail the exchange even if a pipe remains open.
      // A zero exit can precede delivery of buffered stdout, so keep reading.
      Future<T> monitor<T>(Future<T> operation) {
        return deadline.guard(
          Future.any<T>([
            operation,
            process.exitCode.then((code) {
              if (code != 0) {
                throw const PdfEngineException(
                  PdfEngineFailureKind.workerFailure,
                );
              }
              return operation;
            }),
          ]),
        );
      }

      Future<Uint8List> read(int length) async {
        final result = Uint8List(length);
        var written = 0;
        while (written < length) {
          while (currentChunk >= chunks.length) {
            if (!await monitor(iterator.moveNext())) {
              throw const PdfEngineException(
                PdfEngineFailureKind.workerFailure,
              );
            }
            if (iterator.current.length >
                _maxProcessEvidenceBytes + 32 - totalOutputBytes) {
              throw const PdfEngineException(
                PdfEngineFailureKind.workerFailure,
              );
            }
            final chunk = Uint8List.fromList(iterator.current);
            chunks.add(chunk);
            totalOutputBytes += chunk.length;
          }
          final chunk = chunks[currentChunk]!;
          final available = chunk.length - currentChunkOffset;
          final copied = available < length - written
              ? available
              : length - written;
          result.setRange(written, written + copied, chunk, currentChunkOffset);
          written += copied;
          currentChunkOffset += copied;
          consumedOutputBytes += copied;
          if (currentChunkOffset == chunk.length) {
            chunks[currentChunk] = null;
            currentChunk++;
            currentChunkOffset = 0;
          }
        }
        return result;
      }

      {
        final hello = ByteData.sublistView(await read(12));
        if (hello.getUint32(0, Endian.little) != 8 ||
            hello.getUint32(4, Endian.little) != 3 ||
            hello.getUint32(8, Endian.little) != _maxProcessSourceBytes) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        deadline.startOperation(operationTimeout);
        // One request per process; the ID still detects mismatched responses.
        final id = 1;
        final limit = maxSourceBytes < _maxProcessSourceBytes
            ? maxSourceBytes
            : _maxProcessSourceBytes;
        final extraBytes = operation == 2 ? 16 : 0;
        final header = ByteData(24 + extraBytes)
          ..setUint32(0, 20 + extraBytes + bytes.length, Endian.little)
          ..setUint32(4, 3, Endian.little)
          ..setUint32(8, id, Endian.little)
          ..setUint32(12, operation, Endian.little)
          ..setUint32(16, limit, Endian.little)
          ..setUint32(20, bytes.length, Endian.little);
        if (operation == 2) {
          header
            ..setUint32(24, pageIndex, Endian.little)
            ..setUint32(28, objectLimit, Endian.little)
            ..setUint32(32, depthLimit, Endian.little)
            ..setUint32(36, evidenceLimit, Endian.little);
        }
        process.stdin.add(header.buffer.asUint8List());
        process.stdin.add(bytes);
        await monitor(process.stdin.close());
        if (!await stdinDone) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        final response = ByteData.sublistView(await read(20));
        final frameLength = response.getUint32(0, Endian.little);
        final type = response.getUint32(12, Endian.little);
        final payloadLength = response.getUint32(16, Endian.little);
        if (frameLength != 16 + payloadLength ||
            response.getUint32(4, Endian.little) != 3 ||
            response.getUint32(8, Endian.little) != id) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        if (payloadLength > _maxProcessEvidenceBytes ||
            (type != 1 && type != 4 && payloadLength != 0) ||
            (type == 1 && payloadLength != 4)) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        final payload = payloadLength == 0
            ? Uint8List(0)
            : await read(payloadLength);
        if (consumedOutputBytes != totalOutputBytes ||
            await monitor(iterator.moveNext()) ||
            await monitor(process.exitCode) != 0) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        if (!await monitor(stderrDone)) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        exitedNormally = true;
        return _WorkerReply(type, payload);
      }
    } finally {
      deadline.dispose();
      // Closing input requests a graceful exit if the worker is still reading.
      if (!exitedNormally) {
        await _stopProcess(process);
      }
      try {
        await process.stdin.close();
      } catch (_) {
        // Pipe errors are reported as a redacted worker failure by the caller.
      }
      try {
        await iterator.cancel();
      } catch (_) {
        // Cleanup must continue even if a pipe has already failed.
      }
      await stdinDone;
      await stderrDone;
      await process.exitCode;
    }
  }

  /// Closes input, gives the child a bounded grace period, and reaps it.
  Future<void> _stopProcess(Process process) async {
    // Never wait on a blocked input flush before terminating the child.
    unawaited(process.stdin.close().then<void>((_) {}, onError: (Object _) {}));
    final exited = await Future.any<bool>([
      process.exitCode.then((_) => true),
      Future<bool>.delayed(shutdownGrace, () => false),
    ]);
    if (!exited) {
      process.kill(
        Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
      );
    }
    await process.exitCode;
  }

  /// Waits for active cleanup, then stops the isolate without destroying PDFium.
  Future<void> close() async {
    _closed = true;
    await _tail;
    _isolate?.kill(priority: Isolate.immediate);
    _responses?.close();
    _commands = null;
    _isolate = null;
  }
}

/// Owns native calls and releases each document before replying.
void _pdfiumWorker(SendPort replies) {
  final commands = ReceivePort();
  replies.send(commands.sendPort);
  commands.listen((message) {
    final request = message as List;
    final id = request[0] as int;
    Object result = _WorkerFailure.worker;
    try {
      final bytes = (request[1] as TransferableTypedData)
          .materialize()
          .asUint8List();
      PdfiumProcessGate.enable();
      PdfiumProcessGate.acquire();
      try {
        final pdfium = getPdfium();
        if (PdfiumProcessGate.claimInit()) pdfium.FPDF_InitLibrary();
        final buffer = calloc<Uint8>(bytes.isEmpty ? 1 : bytes.length);
        try {
          buffer.asTypedList(bytes.length).setAll(0, bytes);
          final document = pdfium.FPDF_LoadMemDocument64(
            buffer.cast<Void>(),
            bytes.length,
            nullptr,
          );
          if (document == nullptr) {
            result = pdfium.FPDF_GetLastError() == FPDF_ERR_PASSWORD
                ? _WorkerFailure.encrypted
                : _WorkerFailure.malformed;
          } else {
            try {
              result = pdfium.FPDF_GetSecurityHandlerRevision(document) == -1
                  ? pdfium.FPDF_GetPageCount(document)
                  : _WorkerFailure.encrypted;
            } finally {
              pdfium.FPDF_CloseDocument(document);
            }
          }
        } finally {
          calloc.free(buffer);
        }
      } finally {
        PdfiumProcessGate.release();
      }
    } catch (_) {
      result = _WorkerFailure.worker;
    }
    replies.send([id, result]);
  });
}
