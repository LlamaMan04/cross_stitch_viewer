import '../../parser/interfaces/pdf_engine.dart';

/// Image metadata copied from a PDFium page object before native handles close.
class PdfiumImageSnapshot {
  /// Creates one pointer-free snapshot of native image metadata.
  const PdfiumImageSnapshot({
    required this.bounds,
    required this.width,
    required this.height,
    required this.colorSpaceCode,
    required this.transform,
  });

  /// Image bounds in the adapter's unrotated page coordinate system.
  final PageRect bounds;

  /// Native image width in pixels.
  final int width;

  /// Native image height in pixels.
  final int height;

  /// PDFium FPDF_COLORSPACE value, preserved as a numeric code.
  final int colorSpaceCode;

  /// Image-space to page-space matrix when PDFium provides it.
  final PageTransform? transform;
}

/// Resource limits for metadata-only image inventory.
class PdfiumImageLimits {
  /// Creates positive limits for image dimensions, count, pixels and output.
  const PdfiumImageLimits({
    this.maxImages = 10000,
    this.maxDimension = 32768,
    this.maxPixels = 100000000,
    this.maxEvidenceBytes = 16 * 1024 * 1024,
  });

  /// Maximum image objects retained in one page result.
  final int maxImages;

  /// Maximum width or height reported for one image.
  final int maxDimension;

  /// Maximum pixel product reported for one image.
  final int maxPixels;

  /// Maximum estimated serialized metadata bytes retained for the page.
  final int maxEvidenceBytes;
}

/// Bounded image metadata and stable reasons for omitted entries.
class PdfiumImageExtraction {
  /// Copies metadata and omission identifiers into immutable collections.
  PdfiumImageExtraction({
    required Iterable<PdfImageEvidence> images,
    required Iterable<String> omissions,
    required this.estimatedEvidenceBytes,
  }) : images = List.unmodifiable(images),
       omissions = List.unmodifiable(omissions);

  /// Extracted image metadata, without decoded image bytes.
  final List<PdfImageEvidence> images;

  /// Stable, redacted reasons why image metadata may be incomplete.
  final List<String> omissions;

  /// Estimated bounded metadata size, excluding source PDF bytes.
  final int estimatedEvidenceBytes;

  /// Whether each supplied image snapshot was represented.
  bool get isComplete => omissions.isEmpty;
}

/// Converts PDFium image metadata snapshots into bounded portable evidence.
class PdfiumImageMapper {
  /// Creates the mapper with explicitly measurable resource limits.
  PdfiumImageMapper(this.limits) {
    if (limits.maxImages <= 0 ||
        limits.maxDimension <= 0 ||
        limits.maxPixels <= 0 ||
        limits.maxEvidenceBytes <= 0) {
      throw ArgumentError('Image limits must be positive.');
    }
  }

  /// Resource policy used for each page inventory.
  final PdfiumImageLimits limits;

  /// Maps snapshots without decoding or copying any image pixels.
  PdfiumImageExtraction map(Iterable<PdfiumImageSnapshot> snapshots) {
    final images = <PdfImageEvidence>[];
    final omissions = <String>{};
    var estimatedBytes = 0;
    var seen = 0;

    for (final snapshot in snapshots) {
      seen++;
      if (seen > limits.maxImages) {
        omissions.add('image_count_limit');
        break;
      }
      if (snapshot.width <= 0 || snapshot.height <= 0) {
        omissions.add('invalid_image_dimensions');
        continue;
      }
      if (snapshot.width > limits.maxDimension ||
          snapshot.height > limits.maxDimension) {
        omissions.add('image_dimension_limit');
        continue;
      }
      if (snapshot.width > limits.maxPixels ~/ snapshot.height) {
        omissions.add('image_pixel_limit');
        continue;
      }
      // The wire record includes bounds, dimensions, color-space and matrix.
      const recordBytes = 96;
      if (estimatedBytes > limits.maxEvidenceBytes - recordBytes) {
        omissions.add('image_evidence_limit');
        continue;
      }
      final colorSpace = _colorSpaceName(snapshot.colorSpaceCode);
      if (colorSpace == null) omissions.add('image_color_space_unknown');
      images.add(
        PdfImageEvidence(
          bounds: snapshot.bounds,
          width: snapshot.width,
          height: snapshot.height,
          colorSpace: colorSpace,
          colorSpaceCode: snapshot.colorSpaceCode,
          transform: snapshot.transform,
        ),
      );
      estimatedBytes += recordBytes;
    }

    return PdfiumImageExtraction(
      images: images,
      omissions: omissions,
      estimatedEvidenceBytes: estimatedBytes,
    );
  }
}

/// Returns a stable name for a PDFium color-space code.
String? _colorSpaceName(int code) => switch (code) {
  0 => 'unknown',
  1 => 'device_gray',
  2 => 'device_rgb',
  3 => 'device_cmyk',
  4 => 'cal_gray',
  5 => 'cal_rgb',
  6 => 'lab',
  7 => 'icc_based',
  8 => 'separation',
  9 => 'device_n',
  10 => 'indexed',
  11 => 'pattern',
  _ => null,
};
