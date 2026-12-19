import 'package:stitch_scope/infrastructure/pdf/pdfium_vector_mapper.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PdfiumVectorMapper', () {
    test('maps supported commands into page space', () {
      final result = PdfiumVectorMapper(const PdfiumVectorLimits()).map([
        PdfiumVectorObjectSnapshot(
          kind: PdfiumVectorObjectKind.path,
          bounds: PageRect(0, 0, 10, 10),
          transform: PageTransform(2, 0, 0, 2, 5, 7),
          commands: [
            PdfPathCommand('move', [1, 2]),
            PdfPathCommand('line', [3, 4]),
            PdfPathCommand('curve', [0, 0, 1, 1, 2, 2]),
            PdfPathCommand('close', []),
          ],
          paintOperation: 'fill_stroke',
        ),
      ]);

      expect(result.isComplete, isFalse);
      expect(result.omissions, contains('clipping_state_unknown'));
      expect(result.visitedObjectCount, 1);
      expect(result.commandCount, 4);
      expect(result.paths.single.commands.first.coordinates, [7, 11]);
      expect(result.paths.single.bounds, isA<PageRect>());
      expect(result.paths.single.paintOperation, 'fill_stroke');
      expect(result.paths.single.isClipped, isNull);
    });

    test(
      'composes nested form transforms and distinguishes unavailable children',
      () {
        final result = PdfiumVectorMapper(const PdfiumVectorLimits()).map([
          PdfiumVectorObjectSnapshot(
            kind: PdfiumVectorObjectKind.form,
            bounds: PageRect(0, 0, 10, 10),
            transform: PageTransform(1, 0, 0, 1, 10, 0),
            childrenAvailable: true,
            children: [
              PdfiumVectorObjectSnapshot(
                kind: PdfiumVectorObjectKind.path,
                bounds: PageRect(0, 0, 2, 2),
                transform: PageTransform(1, 0, 0, 1, 0, 3),
                commands: [
                  PdfPathCommand('move', [1, 1]),
                ],
              ),
            ],
          ),
          PdfiumVectorObjectSnapshot(
            kind: PdfiumVectorObjectKind.form,
            bounds: PageRect(0, 0, 1, 1),
          ),
        ]);

        expect(result.paths.single.commands.single.coordinates, [11, 4]);
        expect(result.omissions, contains('form_children_unavailable'));
      },
    );

    test('treats a successfully enumerated empty form as complete', () {
      final result = PdfiumVectorMapper(const PdfiumVectorLimits()).map([
        PdfiumVectorObjectSnapshot(
          kind: PdfiumVectorObjectKind.form,
          bounds: PageRect(0, 0, 1, 1),
          childrenAvailable: true,
        ),
      ]);

      expect(result.isComplete, isTrue);
      expect(result.paths, isEmpty);
    });

    test('records object, depth, command and unsupported omissions', () {
      final mapper = PdfiumVectorMapper(
        const PdfiumVectorLimits(maxDepth: 0, maxObjects: 1, maxCommands: 1),
      );
      final result = mapper.map([
        PdfiumVectorObjectSnapshot(
          kind: PdfiumVectorObjectKind.form,
          bounds: PageRect(0, 0, 1, 1),
          childrenAvailable: true,
          children: [
            PdfiumVectorObjectSnapshot(
              kind: PdfiumVectorObjectKind.unsupported,
              bounds: PageRect(0, 0, 1, 1),
            ),
          ],
        ),
        PdfiumVectorObjectSnapshot(
          kind: PdfiumVectorObjectKind.path,
          bounds: PageRect(0, 0, 1, 1),
          commands: [
            PdfPathCommand('move', [0, 0]),
            PdfPathCommand('line', [1, 1]),
          ],
        ),
      ]);

      expect(result.omissions, contains('depth_limit'));
      expect(result.omissions, contains('object_limit'));
      final commandLimited =
          PdfiumVectorMapper(const PdfiumVectorLimits(maxCommands: 1)).map([
            PdfiumVectorObjectSnapshot(
              kind: PdfiumVectorObjectKind.path,
              bounds: PageRect(0, 0, 1, 1),
              commands: [
                PdfPathCommand('move', [0, 0]),
                PdfPathCommand('line', [1, 1]),
              ],
            ),
          ]);
      expect(commandLimited.omissions, contains('result_limit'));
    });

    test(
      'reports unknown commands and paint without claiming clipping state',
      () {
        final result = PdfiumVectorMapper(const PdfiumVectorLimits()).map([
          PdfiumVectorObjectSnapshot(
            kind: PdfiumVectorObjectKind.path,
            bounds: PageRect(0, 0, 4, 4),
            commands: [
              PdfPathCommand('quadratic', [1, 1, 2, 2]),
            ],
            paintOperation: 'pattern_fill',
          ),
        ]);

        expect(result.omissions, contains('unsupported_path_command'));
        expect(result.omissions, contains('unsupported_paint_operation'));
        expect(result.paths.single.commands, isEmpty);
        expect(result.paths.single.paintOperation, isNull);
        expect(result.paths.single.isClipped, isNull);
      },
    );

    test(
      'copies snapshot lists and exposes omissions on the page contract',
      () {
        final commands = <PdfPathCommand>[PdfPathCommand('close', [])];
        final snapshot = PdfiumVectorObjectSnapshot(
          kind: PdfiumVectorObjectKind.path,
          bounds: PageRect(0, 0, 1, 1),
          commands: commands,
        );
        commands.clear();
        final extraction = PdfiumVectorMapper(const PdfiumVectorLimits())
            .map([snapshot]);
        final page = ExtractedPdfPage(
          pageIndex: 0,
          bounds: PageRect(0, 0, 1, 1),
          paths: extraction.paths,
          omissions: extraction.omissions,
        );

        expect(page.paths.single.commands, hasLength(1));
        expect(page.omissions, contains('clipping_state_unknown'));
      },
    );
  });
}
