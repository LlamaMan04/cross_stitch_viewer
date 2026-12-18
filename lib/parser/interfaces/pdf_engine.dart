import 'dart:typed_data';

import '../models/parse_result.dart';
import '../models/parser_options.dart';
import '../models/parser_progress.dart';

/// A rectangle in unrotated page points, with x right and y down.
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

  /// Whether the source declares encryption, or null when it is unknown.
  final bool? isEncrypted;
}

/// Extracted native text and its location on a page.
class PdfTextSpan {
  /// Creates a native text span.
  PdfTextSpan({
    required this.text,
    required this.bounds,
    this.fontId,
    Iterable<int> glyphCodes = const [],
    this.transform,
  }) : glyphCodes = List.unmodifiable(glyphCodes);

  /// Source text; transient evidence only.
  final String text;

  /// Source page bounds.
  final PageRect bounds;

  /// Engine-provided font identifier, scoped to the source document.
  final String? fontId;

  /// Original glyph codes, which need not be Unicode.
  final List<int> glyphCodes;

  /// Optional transform from text space to unrotated page space.
  final PageTransform? transform;
}

/// A vector path command and its page-space coordinates.
class PdfPathCommand {
  /// Creates a command with immutable coordinates.
  PdfPathCommand(this.operation, Iterable<double> coordinates)
    : coordinates = List.unmodifiable(coordinates) {
    if (operation.trim().isEmpty || this.coordinates.any((v) => !v.isFinite)) {
      throw ArgumentError('Invalid path command.');
    }
  }

  /// Engine-neutral operation name.
  final String operation;

  /// Coordinates in unrotated page space.
  final List<double> coordinates;
}

/// Vector path and its paint and clipping evidence.
class PdfVectorPath {
  /// Creates a path with immutable commands.
  PdfVectorPath({
    required this.bounds,
    required Iterable<PdfPathCommand> commands,
    this.paintOperation,
    this.isClipped,
  }) : commands = List.unmodifiable(commands);

  /// Bounds in unrotated page space.
  final PageRect bounds;

  /// Ordered path commands.
  final List<PdfPathCommand> commands;

  /// Paint operation, when available.
  final String? paintOperation;

  /// Whether clipping applies, when known.
  final bool? isClipped;
}

/// Metadata about an embedded image without its decoded pixels.
class PdfImageEvidence {
  /// Creates image metadata.
  PdfImageEvidence({
    required this.bounds,
    required this.width,
    required this.height,
    this.colorSpace,
    this.transform,
  }) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Invalid image dimensions.');
    }
  }

  /// Bounds in unrotated page space.
  final PageRect bounds;

  /// Source pixel width.
  final int width;

  /// Source pixel height.
  final int height;

  /// Source color space, when available.
  final String? colorSpace;

  /// Image-space to page-space transform, when available.
  final PageTransform? transform;
}

/// Extraction evidence for one zero-based source page.
class ExtractedPdfPage {
  /// Copies native text evidence from the adapter.
  ExtractedPdfPage({
    required this.pageIndex,
    required this.bounds,
    Iterable<PdfTextSpan> textSpans = const [],
    this.mediaBox,
    this.cropBox,
    this.rotationDegrees = 0,
    Iterable<PdfVectorPath> paths = const [],
    Iterable<PdfImageEvidence> images = const [],
  }) : textSpans = List.unmodifiable(textSpans),
       paths = List.unmodifiable(paths),
       images = List.unmodifiable(images) {
    if (pageIndex < 0 || ![0, 90, 180, 270].contains(rotationDegrees)) {
      throw ArgumentError('Invalid page index or rotation.');
    }
  }

  /// Zero-based source page index.
  final int pageIndex;

  /// Page bounds in source coordinates.
  final PageRect bounds;

  /// Native text evidence; never include it in a redacted report.
  final List<PdfTextSpan> textSpans;

  /// Unrotated media box when available.
  final PageRect? mediaBox;

  /// Unrotated crop box when available.
  final PageRect? cropBox;

  /// Clockwise display rotation in degrees.
  final int rotationDegrees;

  /// Extracted vector evidence.
  final List<PdfVectorPath> paths;

  /// Embedded image metadata.
  final List<PdfImageEvidence> images;
}

/// Bounded, tightly packed RGBA8 pixels in sRGB, top row first.
class RenderedPdfRegion {
  /// Copies image bytes to retain ownership independently of the adapter.
  RenderedPdfRegion({
    required this.width,
    required this.height,
    required this.pageToImage,
    required Uint8List pixels,
  }) : _pixels = Uint8List.fromList(pixels) {
    if (width <= 0 || height <= 0 || pixels.length != width * height * 4) {
      throw ArgumentError('Invalid RGBA image size.');
    }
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

/// Stable adapter failure categories without native error messages.
enum PdfEngineFailureKind {
  /// The source cannot be parsed.
  malformed,

  /// A password is required or encryption is unsupported.
  encrypted,

  /// A configured resource limit was exceeded.
  resourceLimit,

  /// The engine cannot handle the requested feature.
  unsupported,

  /// Rasterization failed.
  rendering,

  /// The native worker stopped unexpectedly.
  workerFailure,
}

/// Redacted failure returned across the adapter boundary.
class PdfEngineException implements Exception {
  /// Creates a failure with a stable category.
  const PdfEngineException(this.kind);

  /// Category safe to report without source details.
  final PdfEngineFailureKind kind;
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
