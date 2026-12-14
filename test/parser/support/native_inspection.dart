import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

import 'native_evidence.dart';

/// Opaque document allocated by the native evaluation boundary.
final class _Document extends Opaque {}

/// Native and Dart signatures for ABI version and feature queries.
typedef _NativeQuery = Uint32 Function();
typedef _Query = int Function();

/// Native and Dart signatures for querying evidence structure sizes.
typedef _NativeEvidenceSize = Size Function(Uint32);
typedef _EvidenceSize = int Function(int);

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

/// Native and Dart signatures for bounded page evidence extraction.
typedef _NativeExtract = Int32 Function(
  Pointer<_Document>,
  Int32,
  Size,
  Pointer<Pointer<NativePage>>,
);
typedef _Extract = int Function(
  Pointer<_Document>,
  int,
  int,
  Pointer<Pointer<NativePage>>,
);

/// Native and Dart signatures for bounded crop rendering.
typedef _NativeRender = Int32 Function(
  Pointer<_Document>,
  Int32,
  Pointer<NativeRect>,
  Uint32,
  Uint32,
  Size,
  Pointer<Pointer<NativeRaster>>,
);
typedef _Render = int Function(
  Pointer<_Document>,
  int,
  Pointer<NativeRect>,
  int,
  int,
  int,
  Pointer<Pointer<NativeRaster>>,
);

/// Native and Dart signatures for releasing page evidence.
typedef _NativeFreePage = Void Function(Pointer<NativePage>);
typedef _FreePage = void Function(Pointer<NativePage>);

/// Native and Dart signatures for releasing raster evidence.
typedef _NativeFreeRaster = Void Function(Pointer<NativeRaster>);
typedef _FreeRaster = void Function(Pointer<NativeRaster>);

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
    if (version != 2) {
      throw StateError('Unsupported native inspection ABI: $version');
    }
    capabilities = _library.lookupFunction<_NativeQuery, _Query>(
      'pdf_eval_capabilities',
    )();
    if ((capabilities & 3) != 3) {
      throw StateError('Native inspection capabilities are missing.');
    }
    // Verify structure sizes before exposing any native evidence to Dart.
    final nativeSize = _library
        .lookupFunction<_NativeEvidenceSize, _EvidenceSize>(
          'pdf_eval_evidence_sizeof',
        );
    final sizes = [
      sizeOf<NativeRect>(),
      sizeOf<NativeTransform>(),
      sizeOf<NativeTextSpan>(),
      sizeOf<NativePathCommand>(),
      sizeOf<NativePath>(),
      sizeOf<NativeImage>(),
      sizeOf<NativePage>(),
      sizeOf<NativeRaster>(),
    ];
    for (var index = 0; index < sizes.length; index++) {
      if (nativeSize(index + 1) != sizes[index]) {
        throw StateError('Incompatible native evidence layout.');
      }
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
    _extract = _library.lookupFunction<_NativeExtract, _Extract>(
      'pdf_eval_extract_page',
    );
    _render = _library.lookupFunction<_NativeRender, _Render>(
      'pdf_eval_render_region',
    );
    _freePage = _library.lookupFunction<_NativeFreePage, _FreePage>(
      'pdf_eval_page_free',
    );
    _freeRaster = _library.lookupFunction<_NativeFreeRaster, _FreeRaster>(
      'pdf_eval_raster_free',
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

  /// Extracts bounded native page evidence.
  late final _Extract _extract;

  /// Requests a bounded native raster.
  late final _Render _render;

  /// Releases native page evidence.
  late final _FreePage _freePage;

  /// Releases native raster evidence.
  late final _FreeRaster _freeRaster;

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

  /// Requests page evidence and copies it before releasing native ownership.
  ExtractedPdfPage extract(
    Uint8List bytes, {
    required int maxSourceBytes,
    required int maxResultBytes,
    int pageIndex = 0,
  }) {
    if (maxResultBytes <= 0) {
      throw ArgumentError.value(maxResultBytes, 'maxResultBytes');
    }
    return _withDocument(bytes, maxSourceBytes, pageIndex, (document, arena) {
      final result = arena<Pointer<NativePage>>();
      result.value = nullptr;
      try {
        _check(_extract(document, pageIndex, maxResultBytes, result));
        if (result.value == nullptr) {
          throw StateError('Native engine returned empty evidence.');
        }
        return copyNativePage(result.value.ref, maxBytes: maxResultBytes);
      } finally {
        if (result.value != nullptr) _freePage(result.value);
      }
    });
  }

  /// Requests RGBA pixels and copies them before releasing native ownership.
  RenderedPdfRegion render(
    Uint8List bytes, {
    required int maxSourceBytes,
    required int maxPixels,
    required int maxDimension,
    required int dpi,
    required PageRect bounds,
    int pageIndex = 0,
  }) {
    if (maxPixels <= 0 ||
        maxDimension <= 0 ||
        maxDimension > 0xffffffff ||
        dpi <= 0 ||
        dpi > 0xffffffff) {
      throw ArgumentError('Invalid raster limits.');
    }
    return _withDocument(bytes, maxSourceBytes, pageIndex, (document, arena) {
      final rect = arena<NativeRect>();
      rect.ref
        ..left = bounds.left
        ..top = bounds.top
        ..right = bounds.right
        ..bottom = bounds.bottom;
      final result = arena<Pointer<NativeRaster>>();
      result.value = nullptr;
      try {
        _check(
          _render(
            document,
            pageIndex,
            rect,
            dpi,
            maxDimension,
            maxPixels,
            result,
          ),
        );
        if (result.value == nullptr) {
          throw StateError('Native engine returned an empty raster.');
        }
        if (result.value.ref.width > maxDimension ||
            result.value.ref.height > maxDimension) {
          throw const FormatException('Native raster exceeds dimension limit.');
        }
        return copyNativeRaster(result.value.ref, maxPixels: maxPixels);
      } finally {
        if (result.value != nullptr) _freeRaster(result.value);
      }
    });
  }

  /// Opens a source for one operation and closes it before releasing the arena.
  T _withDocument<T>(
    Uint8List bytes,
    int maxSourceBytes,
    int pageIndex,
    T Function(Pointer<_Document>, Arena) operation,
  ) {
    if (_disposed) throw StateError('Native engine is shut down.');
    if (maxSourceBytes <= 0 || pageIndex < 0 || pageIndex > 0x7fffffff) {
      throw ArgumentError('Invalid source limit or page index.');
    }
    if (bytes.length > maxSourceBytes) throw const NativeInspectionException(4);
    final arena = Arena();
    try {
      final data = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
      final document = arena<Pointer<_Document>>();
      document.value = nullptr;
      try {
        data.asTypedList(bytes.length).setAll(0, bytes);
        _check(_open(data, bytes.length, maxSourceBytes, document));
        if (document.value == nullptr) {
          throw StateError('Native engine returned an empty handle.');
        }
        return operation(document.value, arena);
      } finally {
        if (document.value != nullptr) _close(document.value);
      }
    } finally {
      arena.releaseAll();
    }
  }
}
