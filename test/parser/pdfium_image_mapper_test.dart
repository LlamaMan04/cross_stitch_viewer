import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_image_mapper.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

/// Verifies bounded metadata conversion without decoding image pixels.
void main() {
  test('maps dimensions, color space and object transform', () {
    final extraction = PdfiumImageMapper(const PdfiumImageLimits()).map([
      PdfiumImageSnapshot(
        bounds: PageRect(2, 3, 12, 13),
        width: 20,
        height: 10,
        colorSpaceCode: 2,
        transform: PageTransform(10, 0, 0, 10, 2, 3),
      ),
    ]);

    expect(extraction.images, hasLength(1));
    expect(extraction.images.single.width, 20);
    expect(extraction.images.single.height, 10);
    expect(extraction.images.single.colorSpace, 'device_rgb');
    expect(extraction.images.single.transform?.e, 2);
    expect(extraction.estimatedEvidenceBytes, 96);
    expect(extraction.omissions, isEmpty);
  });

  test('omits images exceeding measurable budgets', () {
    final extraction =
        PdfiumImageMapper(
          const PdfiumImageLimits(
            maxImages: 2,
            maxDimension: 8,
            maxPixels: 32,
            maxEvidenceBytes: 96,
          ),
        ).map([
          _snapshot(width: 9, height: 2),
          _snapshot(width: 4, height: 9),
          _snapshot(width: 4, height: 4),
        ]);

    expect(extraction.images, isEmpty);
    expect(
      extraction.omissions,
      containsAll(['image_dimension_limit', 'image_count_limit']),
    );
  });

  test('retains a partial inventory when evidence budget is exhausted', () {
    final extraction = PdfiumImageMapper(
      const PdfiumImageLimits(maxEvidenceBytes: 96),
    ).map([_snapshot(), _snapshot()]);

    expect(extraction.images, hasLength(1));
    expect(extraction.estimatedEvidenceBytes, 96);
    expect(extraction.omissions, ['image_evidence_limit']);
    expect(extraction.isComplete, isFalse);
  });

  test('rejects invalid limits and reports unknown color-space codes', () {
    expect(
      () => PdfiumImageMapper(const PdfiumImageLimits(maxPixels: 0)),
      throwsArgumentError,
    );
    final extraction = PdfiumImageMapper(const PdfiumImageLimits())
        .map([_snapshot(colorSpace: 99)]);
    expect(extraction.images.single.colorSpace, isNull);
    expect(extraction.images.single.colorSpaceCode, 99);
    expect(extraction.omissions, ['image_color_space_unknown']);
  });
}

/// Creates a valid synthetic image metadata snapshot.
PdfiumImageSnapshot _snapshot({
  int width = 4,
  int height = 4,
  int colorSpace = 1,
}) => PdfiumImageSnapshot(
  bounds: PageRect(0, 0, 4, 4),
  width: width,
  height: height,
  colorSpaceCode: colorSpace,
  transform: null,
);
