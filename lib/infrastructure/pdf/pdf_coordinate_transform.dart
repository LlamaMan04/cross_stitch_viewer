import '../../parser/interfaces/pdf_engine.dart';

/// An axis-aligned PDF box in native user-space coordinates (y increases up).
class PdfUserSpaceBox {
  /// Creates finite, nonempty PDF user-space bounds.
  PdfUserSpaceBox({
    required this.left,
    required this.bottom,
    required this.right,
    required this.top,
  }) {
    if (![left, bottom, right, top].every((value) => value.isFinite) ||
        right <= left ||
        top <= bottom) {
      throw ArgumentError('PDF user-space box must be finite and nonempty.');
    }
  }

  /// Minimum x coordinate.
  final double left;

  /// Minimum y coordinate in PDF's upward-positive coordinates.
  final double bottom;

  /// Maximum x coordinate.
  final double right;

  /// Maximum y coordinate in PDF's upward-positive coordinates.
  final double top;

  /// Width in PDF points.
  double get width => right - left;

  /// Height in PDF points.
  double get height => top - bottom;
}

/// Converts PDF user-space geometry into the adapter's page coordinate system.
///
/// Evidence coordinates use the unrotated effective CropBox (or MediaBox when
/// CropBox is absent) as their origin: x increases right, y increases down,
/// and the box's upper-left corner is (0, 0). Rotation is kept as page
/// metadata and applied only when mapping to display/render coordinates.
class PdfCoordinateTransform {
  /// Creates a conversion for an effective page box and display rotation.
  PdfCoordinateTransform({required this.box, required this.rotationDegrees}) {
    if (![0, 90, 180, 270].contains(rotationDegrees)) {
      throw ArgumentError.value(rotationDegrees, 'rotationDegrees');
    }
  }

  /// Effective unrotated box in native PDF user-space points (y up).
  final PdfUserSpaceBox box;

  /// Clockwise PDF page display rotation.
  final int rotationDegrees;

  /// Converts PDF user-space point to unrotated, top-down page evidence.
  PagePoint userToPage(PagePoint point) =>
      PagePoint(point.x - box.left, box.top - point.y);

  /// Converts unrotated page evidence point to native PDF user space.
  PagePoint pageToUser(PagePoint point) =>
      PagePoint(box.left + point.x, box.top - point.y);

  /// Converts a raw PDF box to evidence coordinates relative to [box].
  ///
  /// The effective box itself normalizes to `(0, 0, width, height)`. Other
  /// boxes, such as MediaBox when CropBox is effective, may extend negative.
  PageRect userBoxToEvidence(PdfUserSpaceBox source) => PageRect(
    source.left - box.left,
    box.top - source.top,
    source.right - box.left,
    box.top - source.bottom,
  );

  /// Maps unrotated page evidence to the displayed page's top-left origin.
  PagePoint pageToDisplay(PagePoint point) {
    final width = box.width;
    final height = box.height;
    return switch (rotationDegrees) {
      0 => point,
      90 => PagePoint(height - point.y, point.x),
      180 => PagePoint(width - point.x, height - point.y),
      270 => PagePoint(point.y, width - point.x),
      _ => throw StateError('Rotation validated at construction.'),
    };
  }

  /// Converts an object-space point using a PDF affine matrix and page origin.
  ///
  /// PDF matrices are [a b c d e f], mapping (x, y) to
  /// (a*x + c*y + e, b*x + d*y + f). Nested forms compose outer * inner.
  PagePoint objectToPage(PagePoint point, PageTransform matrix) => userToPage(
    PagePoint(
      matrix.a * point.x + matrix.c * point.y + matrix.e,
      matrix.b * point.x + matrix.d * point.y + matrix.f,
    ),
  );

  /// Composes transforms so the returned matrix applies [inner] then [outer].
  static PageTransform compose(PageTransform outer, PageTransform inner) =>
      PageTransform(
        outer.a * inner.a + outer.c * inner.b,
        outer.b * inner.a + outer.d * inner.b,
        outer.a * inner.c + outer.c * inner.d,
        outer.b * inner.c + outer.d * inner.d,
        outer.a * inner.e + outer.c * inner.f + outer.e,
        outer.b * inner.e + outer.d * inner.f + outer.f,
      );

  /// Maps displayed page coordinates to a pixel grid with top-down rows.
  ///
  /// [width] and [height] are the actual allocated pixel dimensions. The
  /// scale is therefore exact even when the requested DPI rounds dimensions.
  PageTransform displayToPixels({required int width, required int height}) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Pixel dimensions must be positive.');
    }
    final pageWidth = box.width;
    final pageHeight = box.height;
    final displayWidth = rotationDegrees == 90 || rotationDegrees == 270
        ? pageHeight
        : pageWidth;
    final displayHeight = rotationDegrees == 90 || rotationDegrees == 270
        ? pageWidth
        : pageHeight;
    final sx = width / displayWidth;
    final sy = height / displayHeight;
    final rotation = switch (rotationDegrees) {
      0 => PageTransform(1, 0, 0, 1, 0, 0),
      90 => PageTransform(0, 1, -1, 0, pageHeight, 0),
      180 => PageTransform(-1, 0, 0, -1, pageWidth, pageHeight),
      270 => PageTransform(0, -1, 1, 0, 0, pageWidth),
      _ => throw StateError('Rotation validated at construction.'),
    };
    final pixels = PageTransform(sx, 0, 0, sy, 0, 0);
    return compose(pixels, rotation);
  }
}

/// A finite 2D point, used for intermediate PDF geometry conversions.
class PagePoint {
  /// Creates a point with finite coordinates.
  PagePoint(this.x, this.y) {
    if (!x.isFinite || !y.isFinite) {
      throw ArgumentError('Point must be finite.');
    }
  }

  /// Horizontal coordinate.
  final double x;

  /// Vertical coordinate.
  final double y;
}
