import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_vector_mapper.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

void main() {
  test('page evidence owns immutable nested evidence and omission values', () {
    final glyphCodes = <int>[17, 29];
    final characterBounds = <PageRect?>[PageRect(1, 1, 2, 2), null];
    final text = PdfTextSpan(
      text: 'AB',
      bounds: PageRect(1, 1, 3, 2),
      glyphCodes: glyphCodes,
      glyphCodeMapping: PdfEvidenceStatus.partial,
      characterBounds: characterBounds,
      characterBoundsStatus: PdfEvidenceStatus.partial,
      textStatus: PdfEvidenceStatus.complete,
      transform: PageTransform(1, 0, 0, 1, 0, 0),
    );
    final coordinates = <double>[1, 1];
    final commands = <PdfPathCommand>[
      PdfPathCommand('move', coordinates),
      PdfPathCommand('close', []),
    ];
    final paths = <PdfVectorPath>[
      PdfVectorPath(
        bounds: PageRect(1, 1, 3, 3),
        commands: commands,
        paintOperation: 'stroke',
        isClipped: null,
      ),
    ];
    final images = <PdfImageEvidence>[
      PdfImageEvidence(
        bounds: PageRect(4, 4, 8, 8),
        width: 12,
        height: 20,
        colorSpace: 'DeviceRGB',
        transform: PageTransform(4, 0, 0, 4, 4, 4),
      ),
    ];
    final omissions = <String>['unsupported_shading'];
    final page = ExtractedPdfPage(
      pageIndex: 0,
      bounds: PageRect(0, 0, 10, 10),
      textSpans: [text],
      paths: paths,
      images: images,
      omissions: omissions,
    );

    glyphCodes.add(31);
    characterBounds.clear();
    coordinates[0] = 100;
    commands.clear();
    paths.clear();
    images.clear();
    omissions.clear();

    expect(page.textSpans.single.glyphCodes, [17, 29]);
    expect(page.textSpans.single.characterBounds, hasLength(2));
    expect(page.textSpans.single.characterBounds.last, isNull);
    expect(page.textSpans.single.glyphCodeMapping, PdfEvidenceStatus.partial);
    expect(page.paths.single.commands.first.coordinates, [1, 1]);
    expect(page.images.single.width, 12);
    expect(page.omissions, ['unsupported_shading']);
  });

  test('page and nested evidence collections reject mutation', () {
    final page = ExtractedPdfPage(
      pageIndex: 0,
      bounds: PageRect(0, 0, 10, 10),
      textSpans: [
        PdfTextSpan(
          text: 'x',
          bounds: PageRect(1, 1, 2, 2),
          glyphCodes: [5],
          glyphCodeMapping: PdfEvidenceStatus.complete,
          characterBounds: [PageRect(1, 1, 2, 2)],
          characterBoundsStatus: PdfEvidenceStatus.complete,
        ),
      ],
      paths: [
        PdfVectorPath(
          bounds: PageRect(2, 2, 4, 4),
          commands: [
            PdfPathCommand('line', [2, 2]),
          ],
        ),
      ],
      images: [
        PdfImageEvidence(bounds: PageRect(5, 5, 8, 8), width: 2, height: 3),
      ],
      omissions: ['image_color_space_unknown'],
    );

    expect(() => page.textSpans.clear(), throwsUnsupportedError);
    expect(() => page.paths.clear(), throwsUnsupportedError);
    expect(() => page.images.clear(), throwsUnsupportedError);
    expect(() => page.omissions.clear(), throwsUnsupportedError);
    expect(
      () => page.textSpans.single.glyphCodes.clear(),
      throwsUnsupportedError,
    );
    expect(
      () => page.textSpans.single.characterBounds.clear(),
      throwsUnsupportedError,
    );
    expect(() => page.paths.single.commands.clear(), throwsUnsupportedError);
    expect(
      () => page.paths.single.commands.single.coordinates.clear(),
      throwsUnsupportedError,
    );
  });

  test(
    'mixed support is represented by page omissions rather than absence',
    () {
      final page = ExtractedPdfPage(
        pageIndex: 2,
        bounds: PageRect(0, 0, 50, 50),
        paths: [
          PdfVectorPath(
            bounds: PageRect(1, 1, 5, 5),
            commands: [
              PdfPathCommand('move', [1, 1]),
            ],
            isClipped: null,
          ),
        ],
        omissions: ['form_children_unavailable', 'image_color_space_unknown'],
      );

      expect(page.paths, hasLength(1));
      expect(page.images, isEmpty);
      expect(page.omissions, [
        'form_children_unavailable',
        'image_color_space_unknown',
      ]);
    },
  );

  test('form snapshots and mapped extraction own their child collections', () {
    final children = <PdfiumVectorObjectSnapshot>[
      PdfiumVectorObjectSnapshot(
        kind: PdfiumVectorObjectKind.path,
        bounds: PageRect(1, 1, 4, 4),
        commands: [
          PdfPathCommand('move', [1, 1]),
        ],
      ),
    ];
    final form = PdfiumVectorObjectSnapshot(
      kind: PdfiumVectorObjectKind.form,
      bounds: PageRect(0, 0, 5, 5),
      children: children,
      childrenAvailable: true,
    );
    children.clear();

    final mapped = PdfiumVectorMapper(const PdfiumVectorLimits()).map([form]);
    expect(mapped.paths, hasLength(1));
    expect(() => form.children.clear(), throwsUnsupportedError);
    expect(() => mapped.paths.clear(), throwsUnsupportedError);
    expect(() => mapped.omissions.clear(), throwsUnsupportedError);
  });
}
