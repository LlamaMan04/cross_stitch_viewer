import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdf_coordinate_transform.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

void main() {
  // Non-zero and negative coordinates ensure the box origin is not assumed.
  final crop = PdfUserSpaceBox(left: 17, bottom: 23, right: 217, top: 123);

  test('converts PDF user space through a non-zero crop origin', () {
    final conversion = PdfCoordinateTransform(box: crop, rotationDegrees: 0);
    final pageTopLeft = conversion.userToPage(PagePoint(17, 123));
    final pageBottomRight = conversion.userToPage(PagePoint(217, 23));

    expect((pageTopLeft.x, pageTopLeft.y), (0, 0));
    expect((pageBottomRight.x, pageBottomRight.y), (200, 100));
    expect(
      (
        conversion.userBoxToEvidence(crop).left,
        conversion.userBoxToEvidence(crop).top,
        conversion.userBoxToEvidence(crop).right,
        conversion.userBoxToEvidence(crop).bottom,
      ),
      (0, 0, 200, 100),
    );
    expect(conversion.pageToUser(PagePoint(41, 32)).x, 58);
    expect(conversion.pageToUser(PagePoint(41, 32)).y, 91);
  });

  test('normalizes a media box that extends outside a non-zero crop box', () {
    final conversion = PdfCoordinateTransform(box: crop, rotationDegrees: 0);
    final media = conversion.userBoxToEvidence(
      PdfUserSpaceBox(left: 5, bottom: 3, right: 230, top: 150),
    );
    expect(
      (media.left, media.top, media.right, media.bottom),
      (-12, -27, 213, 120),
    );
  });

  test('maps all four clockwise rotations using known landmarks', () {
    final point = PagePoint(20, 10);
    final expected = <int, (double, double)>{
      0: (20, 10),
      90: (90, 20),
      180: (180, 90),
      270: (10, 180),
    };
    for (final rotation in expected.keys) {
      final conversion = PdfCoordinateTransform(
        box: crop,
        rotationDegrees: rotation,
      );
      final mapped = conversion.pageToDisplay(point);
      expect((mapped.x, mapped.y), expected[rotation]);
    }
  });

  test('composes nested form matrices in outer-after-inner order', () {
    final inner = PageTransform(2, 0, 0, 2, 3, 4);
    final outer = PageTransform(0, 1, -1, 0, 10, 20);
    final composed = PdfCoordinateTransform.compose(outer, inner);
    final converted = PdfCoordinateTransform(
      box: crop,
      rotationDegrees: 0,
    ).objectToPage(PagePoint(5, 6), composed);

    // Inner gives (13, 16); outer gives (-6, 33), then crop/top-down gives
    // (-23, 90). These values independently exercise both translations.
    expect((converted.x, converted.y), (-23, 90));
  });

  test('returns exact pixel transform for rotated, non-integral scale', () {
    final conversion = PdfCoordinateTransform(box: crop, rotationDegrees: 90);
    final pixels = conversion.displayToPixels(width: 150, height: 300);
    expect(
      (pixels.a, pixels.b, pixels.c, pixels.d, pixels.e, pixels.f),
      (0.0, 1.5, -1.5, 0.0, 150.0, 0.0),
    );
  });
}
