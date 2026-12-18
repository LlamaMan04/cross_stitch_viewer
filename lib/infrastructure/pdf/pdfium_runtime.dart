import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_flutter/pdfium_flutter.dart';

import '../../parser/interfaces/pdf_engine.dart';
import '../../parser/models/parser_progress.dart';

/// Redacted failure values sent by the worker.
enum _WorkerFailure { encrypted, malformed, worker }

/// A disposable worker for PDFium inspection.
///
/// Isolate-based PDFium users must participate in the package gate and leave
/// the library initialized until process termination.
class PdfiumRuntime {
  /// Creates a worker with an upper bound on accepted source bytes.
  PdfiumRuntime({required this.maxSourceBytes, this.workerExecutable}) {
    if (maxSourceBytes <= 0) throw ArgumentError.value(maxSourceBytes);
  }

  /// Largest request accepted before copying or allocating native memory.
  final int maxSourceBytes;

  /// Optional absolute helper path, primarily for integration tests.
  final String? workerExecutable;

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
  /// A successful open does not establish that the source is unencrypted.
  Future<int> pageCount(Uint8List bytes, CancellationToken cancellation) {
    if (_closed) {
      return Future.error(
        const PdfEngineException(PdfEngineFailureKind.workerFailure),
      );
    }
    if (bytes.length > maxSourceBytes) {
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
          final value = await _processPageCount(copy);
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

  /// Whether a request already owns the bounded worker queue.
  bool _busy = false;

  /// Runs one inspection in a fresh process and reaps it on every path.
  Future<int> _processPageCount(Uint8List bytes) async {
    if (bytes.length > 256 * 1024 * 1024) {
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
    final process = await Process.start(executable, const []);
    try {
      // Read framed messages with a strict total bound, including trailing data.
      final iterator = StreamIterator<List<int>>(process.stdout);
      final output = <int>[];
      var offset = 0;
      Future<Uint8List> read(int length) async {
        while (output.length - offset < length) {
          if (!await iterator.moveNext()) {
            throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
          }
          output.addAll(iterator.current);
          if (output.length > 32) {
            throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
          }
        }
        final value = Uint8List.fromList(
          output.sublist(offset, offset + length),
        );
        offset += length;
        return value;
      }

      // Drain stderr concurrently; it never enters diagnostics.
      final stderrDone = process.stderr.drain<void>();
      try {
        final hello = ByteData.sublistView(await read(12));
        if (hello.getUint32(0, Endian.little) != 8 ||
            hello.getUint32(4, Endian.little) != 1 ||
            hello.getUint32(8, Endian.little) != 256 * 1024 * 1024) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        // One request per process; the ID still detects mismatched responses.
        final id = 1;
        final limit = maxSourceBytes < 256 * 1024 * 1024
            ? maxSourceBytes
            : 256 * 1024 * 1024;
        final header = ByteData(24)
          ..setUint32(0, 20 + bytes.length, Endian.little)
          ..setUint32(4, 1, Endian.little)
          ..setUint32(8, id, Endian.little)
          ..setUint32(12, 1, Endian.little)
          ..setUint32(16, limit, Endian.little)
          ..setUint32(20, bytes.length, Endian.little);
        process.stdin.add(header.buffer.asUint8List());
        process.stdin.add(bytes);
        await process.stdin.close();
        final response = ByteData.sublistView(await read(20));
        if (response.getUint32(0, Endian.little) != 16 ||
            response.getUint32(4, Endian.little) != 1 ||
            response.getUint32(8, Endian.little) != id) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        final type = response.getUint32(12, Endian.little);
        final value = response.getUint32(16, Endian.little);
        if (offset != output.length ||
            await iterator.moveNext() ||
            await process.exitCode != 0) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        if (type == 1 && value <= 0x7fffffff) return value;
        if (value != 0) {
          throw const PdfEngineException(PdfEngineFailureKind.workerFailure);
        }
        throw PdfEngineException(
          type == 2
              ? PdfEngineFailureKind.encrypted
              : type == 3
              ? PdfEngineFailureKind.malformed
              : PdfEngineFailureKind.workerFailure,
        );
      } finally {
        process.kill();
        await iterator.cancel();
        await stderrDone;
      }
    } finally {
      process.kill();
      await process.exitCode;
    }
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
              result = pdfium.FPDF_GetPageCount(document);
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
