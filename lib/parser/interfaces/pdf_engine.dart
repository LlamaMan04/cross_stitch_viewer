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
///
/// This record contains Dart-owned values only. Adapters copy all native data
/// before releasing the text page, page, document, or native input buffer.
class PdfTextSpan {
  /// Creates a native text span.
  PdfTextSpan({
    required this.text,
    required this.bounds,
    this.fontId,
    this.fontFaceName,
    this.fontFlags,
    Iterable<int> glyphCodes = const [],
    this.glyphCodeMapping = PdfEvidenceStatus.unavailable,
    Iterable<String?> characterText = const [],
    this.characterTextStatus = PdfEvidenceStatus.unavailable,
    Iterable<PageRect?> characterBounds = const [],
    this.characterBoundsStatus = PdfEvidenceStatus.unavailable,
    this.textStatus = PdfEvidenceStatus.complete,
    this.transform,
  }) : glyphCodes = List.unmodifiable(glyphCodes),
       characterText = List.unmodifiable(characterText),
       characterBounds = List.unmodifiable(characterBounds) {
    if (glyphCodeMapping == PdfEvidenceStatus.unavailable &&
        this.glyphCodes.isNotEmpty) {
      throw ArgumentError('Unavailable glyph mapping cannot contain codes.');
    }
    if (characterBoundsStatus == PdfEvidenceStatus.unavailable &&
        this.characterBounds.any((bound) => bound != null)) {
      throw ArgumentError('Unavailable character bounds cannot contain data.');
    }
    if (textStatus == PdfEvidenceStatus.unavailable && text.isNotEmpty) {
      throw ArgumentError('Unavailable text cannot contain extracted content.');
    }
    if (characterBoundsStatus == PdfEvidenceStatus.complete &&
        this.characterBounds.any((bound) => bound == null)) {
      throw ArgumentError('Complete character bounds cannot contain gaps.');
    }
    if (characterBoundsStatus == PdfEvidenceStatus.partial &&
        (this.characterBounds.isEmpty ||
            this.characterBounds.every((bound) => bound == null) ||
            this.characterBounds.every((bound) => bound != null))) {
      throw ArgumentError(
        'Partial character bounds must have values and gaps.',
      );
    }
    if (characterTextStatus == PdfEvidenceStatus.unavailable &&
        this.characterText.any((value) => value != null)) {
      throw ArgumentError('Unavailable character text cannot contain data.');
    }
    if (characterTextStatus == PdfEvidenceStatus.complete &&
        this.characterText.any((value) => value == null)) {
      throw ArgumentError('Complete character text cannot contain gaps.');
    }
    if (characterTextStatus == PdfEvidenceStatus.partial &&
        (this.characterText.isEmpty ||
            this.characterText.every((value) => value == null) ||
            this.characterText.every((value) => value != null))) {
      throw ArgumentError('Partial character text must have values and gaps.');
    }
    if (this.characterText.isNotEmpty &&
        this.characterBounds.isNotEmpty &&
        this.characterText.length != this.characterBounds.length) {
      throw ArgumentError('Per-character evidence must use aligned indexes.');
    }
  }

  /// Source text; transient evidence only.
  final String text;

  /// Source page bounds.
  final PageRect bounds;

  /// Engine-provided font identifier, scoped to the source document.
  final String? fontId;

  /// Engine-reported face name; this is descriptive metadata, not a stable ID.
  final String? fontFaceName;

  /// PDF font descriptor flags reported by the engine, when available.
  final int? fontFlags;

  /// Original glyph codes, which need not be Unicode.
  final List<int> glyphCodes;

  /// Whether original character codes were exposed by the native engine.
  /// Unicode values must never be substituted for missing glyph codes.
  final PdfEvidenceStatus glyphCodeMapping;

  /// Optional Unicode text for each engine character, in engine order.
  /// Null entries indicate that PDFium did not provide a Unicode mapping.
  final List<String?> characterText;

  /// Completeness of the per-character Unicode mapping.
  final PdfEvidenceStatus characterTextStatus;

  /// One optional bound per engine character when the binding supplies them.
  /// A null entry represents a character whose bounds could not be obtained.
  final List<PageRect?> characterBounds;

  /// Completeness of [characterBounds] for this text span.
  final PdfEvidenceStatus characterBoundsStatus;

  /// Completeness of the extracted text for this span.
  final PdfEvidenceStatus textStatus;

  /// Optional transform from text space to unrotated page space.
  final PageTransform? transform;
}

/// Whether a kind of extracted evidence is present and complete.
enum PdfEvidenceStatus {
  /// All evidence for this field was obtained.
  complete,

  /// Some evidence was obtained, but one or more values are missing.
  partial,

  /// The engine or adapter did not provide this evidence.
  unavailable,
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
    this.colorSpaceCode,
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

  /// Native PDFium color-space code preserved when no stable name is known.
  final int? colorSpaceCode;

  /// Image-space to page-space transform, when available.
  final PageTransform? transform;
}

/// Extraction evidence for one zero-based source page.
///
/// The constructor takes defensive copies of all collections. Its nested
/// evidence types are immutable value records, so the result remains valid
/// after native page resources are released.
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
    Iterable<String> omissions = const [],
  }) : textSpans = List.unmodifiable(textSpans),
       paths = List.unmodifiable(paths),
       images = List.unmodifiable(images),
       omissions = List.unmodifiable(omissions) {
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

  /// Stable, redacted reason keys why any page evidence may be incomplete.
  ///
  /// An empty list means no omission was reported; it does not prove that
  /// unsupported native content is absent unless the adapter says so.
  final List<String> omissions;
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
  ///
  /// The returned page must not retain native pointers, buffers, or mutable
  /// collection views; all evidence is copied before native handles close.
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
