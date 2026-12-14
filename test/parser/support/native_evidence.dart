import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

/// FFI representation of an unrotated page-space rectangle.
final class NativeRect extends Struct {
  /// Rectangle coordinates in points.
  @Double()
  external double left;

  /// Upper edge in top-down page space.
  @Double()
  external double top;

  /// Right edge in page space.
  @Double()
  external double right;

  /// Lower edge in page space.
  @Double()
  external double bottom;
}

/// FFI representation of an affine coordinate transform.
final class NativeTransform extends Struct {
  /// Horizontal x coefficient.
  @Double()
  external double a;

  /// Vertical x coefficient.
  @Double()
  external double b;

  /// Horizontal y coefficient.
  @Double()
  external double c;

  /// Vertical y coefficient.
  @Double()
  external double d;

  /// Horizontal translation.
  @Double()
  external double e;

  /// Vertical translation.
  @Double()
  external double f;
}

/// Native text evidence with length-delimited UTF-8 and glyph codes.
final class NativeTextSpan extends Struct {
  /// Page-space text bounds.
  external NativeRect bounds;

  /// Owned UTF-8 text bytes.
  external Pointer<Uint8> utf8;

  /// Number of UTF-8 bytes.
  @Size()
  external int utf8Length;

  /// Optional font identifier bytes.
  external Pointer<Uint8> fontId;

  /// Number of font identifier bytes.
  @Size()
  external int fontIdLength;

  /// Original engine glyph codes.
  external Pointer<Uint32> glyphCodes;

  /// Number of glyph codes.
  @Size()
  external int glyphCount;

  /// Optional text-to-page transform.
  external NativeTransform transform;

  /// Whether the transform is present.
  @Uint32()
  external int hasTransform;
}

/// Native vector path command with up to six coordinates.
final class NativePathCommand extends Struct {
  /// Engine-neutral operation code.
  @Uint32()
  external int operation;

  /// Number of coordinates used.
  @Uint32()
  external int coordinateCount;

  /// Fixed-size command coordinate storage.
  @Array(6)
  external Array<Double> coordinates;
}

/// Native vector path and its owned commands.
final class NativePath extends Struct {
  /// Page-space path bounds.
  external NativeRect bounds;

  /// Pointer to commands owned by the page.
  external Pointer<NativePathCommand> commands;

  /// Number of commands.
  @Size()
  external int commandCount;

  /// Engine-provided paint flags.
  @Uint32()
  external int paintFlags;

  /// Clipping state: zero unknown, one unclipped, two clipped.
  @Uint32()
  external int clippingState;
}

/// Native embedded image metadata.
final class NativeImage extends Struct {
  /// Page-space image bounds.
  external NativeRect bounds;

  /// Image width in source pixels.
  @Uint32()
  external int width;

  /// Image height in source pixels.
  @Uint32()
  external int height;

  /// Optional UTF-8 color-space name.
  external Pointer<Uint8> colorSpace;

  /// Color-space name length in bytes.
  @Size()
  external int colorSpaceLength;

  /// Optional image-to-page transform.
  external NativeTransform transform;

  /// Whether the transform is present.
  @Uint32()
  external int hasTransform;
}

/// Native page evidence, owned by the producing native library.
final class NativePage extends Struct {
  /// Zero-based source page index.
  @Int32()
  external int pageIndex;

  /// Clockwise page rotation in degrees.
  @Int32()
  external int rotationDegrees;

  /// Normalized page bounds.
  external NativeRect bounds;

  /// Optional media box.
  external NativeRect mediaBox;

  /// Optional crop box.
  external NativeRect cropBox;

  /// Whether the media box is present.
  @Uint32()
  external int hasMediaBox;

  /// Whether the crop box is present.
  @Uint32()
  external int hasCropBox;

  /// Native text records.
  external Pointer<NativeTextSpan> textSpans;

  /// Number of text records.
  @Size()
  external int textCount;

  /// Native vector path records.
  external Pointer<NativePath> paths;

  /// Number of vector path records.
  @Size()
  external int pathCount;

  /// Native image metadata records.
  external Pointer<NativeImage> images;

  /// Number of image metadata records.
  @Size()
  external int imageCount;
}

/// Native owned RGBA8 raster and page-to-image mapping.
final class NativeRaster extends Struct {
  /// Raster width in pixels.
  @Uint32()
  external int width;

  /// Raster height in pixels.
  @Uint32()
  external int height;

  /// Mapping from unrotated page space to image pixels.
  external NativeTransform pageToImage;

  /// Owned, tightly packed pixel bytes.
  external Pointer<Uint8> pixels;

  /// Number of pixel bytes.
  @Size()
  external int pixelsLength;
}

/// Converts a finite native rectangle to validated Dart page geometry.
PageRect _rect(NativeRect value) =>
    PageRect(value.left, value.top, value.right, value.bottom);

/// Copies an affine transform from native memory.
PageTransform _transform(NativeTransform value) =>
    PageTransform(value.a, value.b, value.c, value.d, value.e, value.f);

/// Tracks the total bytes claimed by an owned native result.
class _Budget {
  /// Creates a budget for all arrays in one page.
  _Budget(this.remaining);

  /// Unclaimed bytes in the result ceiling.
  int remaining;

  /// Validates and reserves one native array before it is read.
  void reserve(Pointer<NativeType> pointer, int count, int elementBytes) {
    if (count < 0 ||
        count > remaining ~/ elementBytes ||
        (count > 0 && pointer == nullptr)) {
      throw const FormatException('Invalid native evidence array.');
    }
    remaining -= count * elementBytes;
  }
}

/// Copies and validates a length-delimited native UTF-8 string.
String _utf8(Pointer<Uint8> bytes, int length, _Budget budget) {
  budget.reserve(bytes, length, 1);
  return length == 0 ? '' : utf8.decode(bytes.asTypedList(length));
}

/// Copies page evidence into Dart-owned immutable models before native release.
ExtractedPdfPage copyNativePage(NativePage page, {required int maxBytes}) {
  if (maxBytes < sizeOf<NativePage>()) {
    throw const FormatException('Native page exceeds the result budget.');
  }
  final budget = _Budget(maxBytes - sizeOf<NativePage>());
  budget.reserve(page.textSpans, page.textCount, sizeOf<NativeTextSpan>());
  budget.reserve(page.paths, page.pathCount, sizeOf<NativePath>());
  budget.reserve(page.images, page.imageCount, sizeOf<NativeImage>());
  final spans = <PdfTextSpan>[];
  for (var index = 0; index < page.textCount; index++) {
    final span = page.textSpans[index];
    if (span.hasTransform > 1) {
      throw const FormatException('Invalid transform flag.');
    }
    budget.reserve(span.glyphCodes, span.glyphCount, sizeOf<Uint32>());
    spans.add(
      PdfTextSpan(
        text: _utf8(span.utf8, span.utf8Length, budget),
        bounds: _rect(span.bounds),
        fontId: span.fontIdLength == 0
            ? null
            : _utf8(span.fontId, span.fontIdLength, budget),
        glyphCodes: span.glyphCount == 0
            ? const []
            : span.glyphCodes.asTypedList(span.glyphCount),
        transform: span.hasTransform == 0 ? null : _transform(span.transform),
      ),
    );
  }
  final paths = <PdfVectorPath>[];
  for (var index = 0; index < page.pathCount; index++) {
    final path = page.paths[index];
    budget.reserve(
      path.commands,
      path.commandCount,
      sizeOf<NativePathCommand>(),
    );
    final commands = <PdfPathCommand>[];
    for (var i = 0; i < path.commandCount; i++) {
      final command = path.commands[i];
      const names = {1: 'move', 2: 'line', 3: 'cubic', 4: 'close'};
      final name = names[command.operation];
      final expected = {1: 2, 2: 2, 3: 6, 4: 0}[command.operation];
      if (name == null || command.coordinateCount != expected) {
        throw const FormatException('Invalid native path command.');
      }
      commands.add(
        PdfPathCommand(
          name,
          List.generate(command.coordinateCount, (i) => command.coordinates[i]),
        ),
      );
    }
    if (path.clippingState > 2 || path.paintFlags > 7) {
      throw const FormatException('Invalid clipping state.');
    }
    paths.add(
      PdfVectorPath(
        bounds: _rect(path.bounds),
        commands: commands,
        paintOperation: path.paintFlags == 0
            ? null
            : 'flags:${path.paintFlags}',
        isClipped: path.clippingState == 0 ? null : path.clippingState == 2,
      ),
    );
  }
  final images = <PdfImageEvidence>[];
  for (var index = 0; index < page.imageCount; index++) {
    final image = page.images[index];
    if (image.hasTransform > 1) {
      throw const FormatException('Invalid transform flag.');
    }
    images.add(
      PdfImageEvidence(
        bounds: _rect(image.bounds),
        width: image.width,
        height: image.height,
        colorSpace: image.colorSpaceLength == 0
            ? null
            : _utf8(image.colorSpace, image.colorSpaceLength, budget),
        transform: image.hasTransform == 0 ? null : _transform(image.transform),
      ),
    );
  }
  if (page.hasMediaBox > 1 || page.hasCropBox > 1) {
    throw const FormatException('Invalid page-box flag.');
  }
  return ExtractedPdfPage(
    pageIndex: page.pageIndex,
    bounds: _rect(page.bounds),
    mediaBox: page.hasMediaBox == 0 ? null : _rect(page.mediaBox),
    cropBox: page.hasCropBox == 0 ? null : _rect(page.cropBox),
    rotationDegrees: page.rotationDegrees,
    textSpans: spans,
    paths: paths,
    images: images,
  );
}

/// Copies a bounded raster before releasing the native-owned result.
RenderedPdfRegion copyNativeRaster(
  NativeRaster raster, {
  required int maxPixels,
}) {
  if (maxPixels <= 0 ||
      raster.width <= 0 ||
      raster.height <= 0 ||
      raster.width > maxPixels ~/ raster.height ||
      raster.pixelsLength != raster.width * raster.height * 4 ||
      raster.pixels == nullptr) {
    throw const FormatException('Invalid native raster.');
  }
  return RenderedPdfRegion(
    width: raster.width,
    height: raster.height,
    pageToImage: _transform(raster.pageToImage),
    pixels: Uint8List.fromList(raster.pixels.asTypedList(raster.pixelsLength)),
  );
}
