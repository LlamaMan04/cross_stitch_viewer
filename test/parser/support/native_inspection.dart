import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Opaque document allocated by the native evaluation boundary.
final class _Document extends Opaque {}

/// Native and Dart signatures for ABI version and feature queries.
typedef _NativeQuery = Uint32 Function();
typedef _Query = int Function();

/// Native and Dart signatures for a status-returning initialization.
typedef _NativeInitialize = Int32 Function();
typedef _Initialize = int Function();

/// Native and Dart signatures for a source open with a byte limit.
typedef _NativeOpen = Int32 Function(
  Pointer<Uint8>,
  Size,
  Size,
  Pointer<Pointer<_Document>>,
);
typedef _Open = int Function(
  Pointer<Uint8>,
  int,
  int,
  Pointer<Pointer<_Document>>,
);

/// Native and Dart signatures for reading a document's page count.
typedef _NativeCount = Int32 Function(Pointer<_Document>, Pointer<Int32>);
typedef _Count = int Function(Pointer<_Document>, Pointer<Int32>);

/// Native and Dart signatures for reading engine-specific page bounds.
typedef _NativeBounds = Int32 Function(
  Pointer<_Document>,
  Int32,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
);
typedef _Bounds = int Function(
  Pointer<_Document>,
  int,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
);

/// Native and Dart signatures for releasing a document.
typedef _NativeClose = Void Function(Pointer<_Document>);
typedef _Close = void Function(Pointer<_Document>);

/// Native and Dart signatures for process-wide shutdown.
typedef _NativeShutdown = Void Function();
typedef _Shutdown = void Function();

/// Stable status code returned by the evaluation ABI.
class NativeInspectionException implements Exception {
  /// Stores the redacted native status without source information.
  const NativeInspectionException(this.status);

  /// Raw ABI status code, including malformed, encrypted, and limit errors.
  final int status;
}

/// An inspection-only native library for use by evaluation tests.
///
/// Use one instance at a time per native engine. Calls are synchronous, and
/// the caller must keep this instance alive until each document is closed.
class NativeInspectionLibrary {
  /// Loads a library, validates its ABI, and initializes the engine.
  NativeInspectionLibrary(String path) : _library = DynamicLibrary.open(path) {
    final version = _library.lookupFunction<_NativeQuery, _Query>(
      'pdf_eval_abi_version',
    )();
    if (version != 1) {
      throw StateError('Unsupported native inspection ABI: $version');
    }
    capabilities = _library.lookupFunction<_NativeQuery, _Query>(
      'pdf_eval_capabilities',
    )();
    if ((capabilities & 3) != 3) {
      throw StateError('Native inspection capabilities are missing.');
    }
    _open = _library.lookupFunction<_NativeOpen, _Open>(
      'pdf_eval_open_bounded',
    );
    _count = _library.lookupFunction<_NativeCount, _Count>(
      'pdf_eval_page_count',
    );
    _bounds = _library.lookupFunction<_NativeBounds, _Bounds>(
      'pdf_eval_page_bounds',
    );
    _close = _library.lookupFunction<_NativeClose, _Close>('pdf_eval_close');
    _shutdown = _library.lookupFunction<_NativeShutdown, _Shutdown>(
      'pdf_eval_shutdown',
    );
    _check(
      _library.lookupFunction<_NativeInitialize, _Initialize>(
        'pdf_eval_initialize',
      )(),
    );
  }

  /// Loaded module retained while function pointers are in use.
  final DynamicLibrary _library;

  /// Bit mask reported by the native library, not a parser capability report.
  late final int capabilities;

  /// Opens source bytes under a caller-supplied size ceiling.
  late final _Open _open;

  /// Reads a native document's page count.
  late final _Count _count;

  /// Reads raw engine-reported page bounds.
  late final _Bounds _bounds;

  /// Releases an open native document.
  late final _Close _close;

  /// Releases process-wide engine state.
  late final _Shutdown _shutdown;

  /// Whether this instance has been shut down.
  bool _disposed = false;

  /// Rejects errors without exposing native diagnostic messages.
  static void _check(int status) {
    if (status != 0) throw NativeInspectionException(status);
  }

  /// Opens one source, reads a page, and closes all native resources.
  ({int pageCount, (double, double, double, double) bounds}) inspect(
    Uint8List bytes, {
    required int maxSourceBytes,
    int pageIndex = 0,
  }) {
    if (_disposed) throw StateError('Native engine is shut down.');
    if (maxSourceBytes <= 0 || pageIndex < 0 || pageIndex > 0x7fffffff) {
      throw ArgumentError('Invalid source limit or page index.');
    }
    // Reject oversized sources before allocating a native copy.
    if (bytes.length > maxSourceBytes) throw const NativeInspectionException(4);
    final arena = Arena();
    try {
      final data = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
      final document = arena<Pointer<_Document>>();
      final count = arena<Int32>();
      final bounds = arena<Double>(4);
      document.value = nullptr;
      try {
        data.asTypedList(bytes.length).setAll(0, bytes);
        _check(_open(data, bytes.length, maxSourceBytes, document));
        if (document.value == nullptr) {
          throw StateError('Native engine returned an empty handle.');
        }
        _check(_count(document.value, count));
        _check(
          _bounds(
            document.value,
            pageIndex,
            bounds,
            bounds + 1,
            bounds + 2,
            bounds + 3,
          ),
        );
        return (
          pageCount: count.value,
          bounds: (bounds[0], bounds[1], bounds[2], bounds[3]),
        );
      } finally {
        if (document.value != nullptr) _close(document.value);
      }
    } finally {
      arena.releaseAll();
    }
  }

  /// Shuts down the native engine after all calls have completed.
  void dispose() {
    if (!_disposed) {
      _shutdown();
      _disposed = true;
    }
  }
}
