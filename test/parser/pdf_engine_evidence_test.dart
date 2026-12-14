import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

void main() {
  test('page evidence copies collections and validates rotation', () {
    final commands = [
      PdfPathCommand('move', [1, 2]),
    ];
    final paths = [
      PdfVectorPath(bounds: PageRect(0, 0, 10, 10), commands: commands),
    ];
    final page = ExtractedPdfPage(
      pageIndex: 0,
      bounds: PageRect(0, 0, 10, 10),
      paths: paths,
      rotationDegrees: 90,
    );
    paths.clear();
    commands.clear();
    expect(page.paths.single.commands, hasLength(1));
    expect(
      () => ExtractedPdfPage(
        pageIndex: 0,
        bounds: PageRect(0, 0, 10, 10),
        rotationDegrees: 45,
      ),
      throwsArgumentError,
    );
  });

  test('rendered region rejects invalid pixel buffers', () {
    expect(
      () => RenderedPdfRegion(
        width: 2,
        height: 1,
        pageToImage: PageTransform(1, 0, 0, 1, 0, 0),
        pixels: Uint8List(4),
      ),
      throwsArgumentError,
    );
  });
}
