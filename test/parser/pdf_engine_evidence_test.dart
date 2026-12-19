import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

void main() {
  test('text evidence keeps unavailable glyph mappings explicit', () {
    final characters = <String?>['A', null];
    final bounds = <PageRect?>[PageRect(10, 10, 20, 20), null];
    final span = PdfTextSpan(
      text: 'A',
      bounds: PageRect(10, 10, 20, 20),
      fontId: null,
      fontFaceName: 'Helvetica',
      fontFlags: 32,
      characterText: characters,
      characterTextStatus: PdfEvidenceStatus.partial,
      characterBounds: bounds,
      characterBoundsStatus: PdfEvidenceStatus.partial,
    );
    characters.clear();
    bounds.clear();

    expect(span.glyphCodes, isEmpty);
    expect(span.glyphCodeMapping, PdfEvidenceStatus.unavailable);
    expect(span.fontId, isNull);
    expect(span.fontFaceName, 'Helvetica');
    expect(span.fontFlags, 32);
    expect(span.characterTextStatus, PdfEvidenceStatus.partial);
    expect(span.characterText, ['A', null]);
    expect(span.characterBoundsStatus, PdfEvidenceStatus.partial);
    expect(span.characterBounds, [isA<PageRect>(), isNull]);
    expect(
      () => PdfTextSpan(
        text: 'A',
        bounds: PageRect(10, 10, 20, 20),
        glyphCodes: [65],
      ),
      throwsArgumentError,
    );
    expect(
      () => PdfTextSpan(
        text: 'AB',
        bounds: PageRect(10, 10, 20, 20),
        characterText: ['A', null],
        characterTextStatus: PdfEvidenceStatus.complete,
      ),
      throwsArgumentError,
    );
  });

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
