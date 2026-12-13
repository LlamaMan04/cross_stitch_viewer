import 'dart:typed_data';

import '../models/parse_result.dart';
import '../models/parser_options.dart';
import '../models/parser_progress.dart';

/// A rectangle in unrotated PDF page coordinates.
class PageRect {
  /// Creates finite, nonempty page-space bounds.
  PageRect(this.left, this.top, this.right, this.bottom) {
    if (![left, top, right, bottom].every((value) => value.isFinite) ||
        right <= left ||
        bottom <= top) {
      throw ArgumentError('Page bounds must be finite and nonempty.');
    }
  }

  /// Left edge of the rectangle.
  final double left;

  /// Top edge of the rectangle.
  final double top;

  /// Right edge of the rectangle.
  final double right;

  /// Bottom edge of the rectangle.
  final double bottom;
}

/// Affine transform mapping page coordinates to rendered-image coordinates.
class PageTransform {
  /// Creates a finite transform: x' = ax + cy + e, y' = bx + dy + f.
  PageTransform(this.a, this.b, this.c, this.d, this.e, this.f) {
    if (![a, b, c, d, e, f].every((value) => value.isFinite)) {
      throw ArgumentError('Transform coefficients must be finite.');
    }
  }

  /// Horizontal scale coefficient.
  final double a;

  /// Vertical contribution of page x.
  final double b;

  /// Horizontal contribution of page y.
  final double c;

  /// Vertical scale coefficient.
  final double d;

  /// Horizontal translation.
  final double e;

  /// Vertical translation.
  final double f;
}

/// Source facts available before page extraction.
class PdfSourceInspection {
  /// Creates inspection findings.
  PdfSourceInspection({required this.pageCount, required this.isEncrypted}) {
    if (pageCount < 0) throw ArgumentError.value(pageCount, 'pageCount');
  }

  /// Number of source pages.
  final int pageCount;

  /// Whether the source declares encryption.
  final bool isEncrypted;
}

/// Extracted native text and its location on a page.
class PdfTextSpan {
  /// Creates a native text span.
  const PdfTextSpan({required this.text, required this.bounds});

  /// Source text; transient evidence only.
  final String text;

  /// Source page bounds.
  final PageRect bounds;
}

/// Extraction evidence for one zero-based source page.
class ExtractedPdfPage {
  /// Copies native text evidence from the adapter.
  ExtractedPdfPage({
    required this.pageIndex,
    required this.bounds,
    Iterable<PdfTextSpan> textSpans = const [],
  }) : textSpans = List.unmodifiable(textSpans) {
    if (pageIndex < 0) throw ArgumentError.value(pageIndex, 'pageIndex');
  }

  /// Zero-based source page index.
  final int pageIndex;

  /// Page bounds in source coordinates.
  final PageRect bounds;

  /// Native text evidence; never include it in a redacted report.
  final List<PdfTextSpan> textSpans;
}

/// Bounded raster pixels and the exact page-to-image mapping.
class RenderedPdfRegion {
  /// Copies image bytes to retain ownership independently of the adapter.
  RenderedPdfRegion({
    required this.width,
    required this.height,
    required this.pageToImage,
    required Uint8List pixels,
  }) : _pixels = Uint8List.fromList(pixels) {
    if (width <= 0 || height <= 0) throw ArgumentError('Invalid image size.');
  }

  /// Image width in pixels.
  final int width;

  /// Image height in pixels.
  final int height;

  /// Transform from page coordinates to this image.
  final PageTransform pageToImage;

  /// Owned image bytes.
  final Uint8List _pixels;

  /// Returns a defensive copy of transient image bytes.
  Uint8List get pixels => Uint8List.fromList(_pixels);
}

/// Cooperative cancellation raised by an adapter at an operation boundary.
class ParseOperationCancelled implements Exception {
  /// Creates a cancellation signal without source details.
  const ParseOperationCancelled();
}

/// Portable adapter for inspecting, extracting and rendering PDF content.
///
/// Implementations enforce the limits they can measure and report omissions in
/// capabilities. They check cancellation between page or region operations;
/// a blocking native call may not be interruptible.
abstract interface class PdfEngine {
  /// Adapter and engine version, free of source details.
  String get version;

  /// Supported and omitted features and limit enforcement capabilities.
  CapabilityReport get capabilities;

  /// Inspects a source without executing its active content.
  Future<PdfSourceInspection> inspect(
    Uint8List bytes,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  );

  /// Extracts one page of native evidence.
  Future<ExtractedPdfPage> extractPage(
    Uint8List bytes,
    int pageIndex,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  );

  /// Renders one bounded page region at the requested DPI.
  Future<RenderedPdfRegion> renderRegion(
    Uint8List bytes,
    int pageIndex,
    PageRect bounds,
    int dpi,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  );
}
