import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_engine.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

import 'support/pdfium_test_worker.dart';

/// Exercises text, vector, form, image and box evidence in the real worker.
void main() {
  final supported = Platform.isWindows || Platform.isLinux;

  ParserResourceLimits limits() => ParserResourceLimits(
    sourceBytes: 1024 * 1024,
    pages: 10,
    decompressedBytes: 16 * 1024 * 1024,
    objects: 10000,
    nestingDepth: 32,
    imageDimension: 4096,
    imagePixels: 16 * 1024 * 1024,
    renderDpi: 300,
    crops: 100,
    stageTime: const Duration(seconds: 20),
    jobTime: const Duration(seconds: 30),
    stageMemoryBytes: 64 * 1024 * 1024,
    totalMemoryBytes: 128 * 1024 * 1024,
  );

  Future<ExtractedPdfPage> extract(String fixture) async {
    final bytes = File('test/parser/engine_fixtures/$fixture')
        .readAsBytesSync();
    final runtime = PdfiumRuntime(
      maxSourceBytes: 1024 * 1024,
      workerExecutable: pdfiumTestWorker(),
    );
    try {
      return await PdfiumEngine(runtime)
          .extractPage(bytes, 0, limits(), CancellationToken());
    } finally {
      await runtime.close();
    }
  }

  test('copies Unicode, character bounds and known vector landmarks', () async {
    final page = await extract('vector_grid_text.pdf');

    expect(page.bounds.left, 0);
    expect(page.bounds.top, 0);
    expect(page.bounds.right, closeTo(100, 0.01));
    expect(page.bounds.bottom, closeTo(100, 0.01));
    final text = page.textSpans.singleWhere((span) => span.text.contains('A'));
    expect(text.textStatus, PdfEvidenceStatus.complete);
    expect(text.characterText, ['A']);
    expect(text.characterBoundsStatus, PdfEvidenceStatus.complete);
    expect(text.characterBounds.single, isNotNull);
    expect(text.fontId, isNull);
    expect(text.glyphCodes, isEmpty);
    expect(text.glyphCodeMapping, PdfEvidenceStatus.unavailable);

    expect(page.paths, hasLength(6));
    expect(
      page.paths.any(
        (path) => path.commands.any(
          (command) =>
              command.operation == 'move' &&
              command.coordinates[0] == 10 &&
              command.coordinates[1] == 90,
        ),
      ),
      isTrue,
    );
    expect(page.omissions, isNot(contains('unsupported_object')));
  }, skip: !supported);

  test(
    'normalizes non-zero media and crop origins and preserves rotation',
    () async {
      final page = await extract('rotated_crop.pdf');

      expect(page.rotationDegrees, 90);
      expect(page.bounds.right, closeTo(180, 0.01));
      expect(page.bounds.bottom, closeTo(90, 0.01));
      expect(page.cropBox, isNotNull);
      expect(page.cropBox!.left, closeTo(0, 0.01));
      expect(page.cropBox!.top, closeTo(0, 0.01));
      expect(page.cropBox!.right, closeTo(180, 0.01));
      expect(page.cropBox!.bottom, closeTo(90, 0.01));
      expect(page.mediaBox!.left, closeTo(-10, 0.01));
      expect(page.mediaBox!.top, closeTo(-10, 0.01));
      expect(page.mediaBox!.right, closeTo(190, 0.01));
      expect(page.mediaBox!.bottom, closeTo(110, 0.01));
      expect(page.paths, hasLength(1));
      expect(page.paths.single.bounds.left, closeTo(0, 0.01));
      expect(page.paths.single.bounds.top, closeTo(80, 0.01));
      expect(page.paths.single.bounds.right, closeTo(10, 0.01));
      expect(page.paths.single.bounds.bottom, closeTo(90, 0.01));
    },
    skip: !supported,
  );

  test(
    'composes nested form transforms using outer-after-inner order',
    () async {
      final page = await extract('nested_forms.pdf');

      expect(page.paths, hasLength(1));
      final commands = page.paths.single.commands;
      expect(commands.first.operation, 'move');
      expect(commands.first.coordinates, [30, 95]);
      expect(commands[1].operation, 'line');
      expect(commands[1].coordinates, [20, 85]);
      expect(page.omissions, isNot(contains('form_children_unavailable')));
    },
    skip: !supported,
  );

  test('preserves cubic Bezier control points in page coordinates', () async {
    final page = await extract('cubic_path.pdf');

    expect(page.paths, hasLength(1));
    expect(page.paths.single.commands.first.operation, 'move');
    expect(page.paths.single.commands.first.coordinates, [10, 80]);
    expect(page.paths.single.commands[1].operation, 'curve');
    expect(page.paths.single.commands[1].coordinates, [20, 70, 40, 50, 60, 30]);
  }, skip: !supported);

  test(
    'returns image metadata and transformed bounds without pixel decoding',
    () async {
      final page = await extract('image_metadata.pdf');

      expect(page.images, hasLength(1));
      final image = page.images.single;
      expect((image.width, image.height), (2, 1));
      expect(image.colorSpace, 'device_rgb');
      expect(
        (
          image.bounds.left,
          image.bounds.top,
          image.bounds.right,
          image.bounds.bottom,
        ),
        (30, 50, 50, 60),
      );
      expect(
        (
          image.transform!.a,
          image.transform!.b,
          image.transform!.c,
          image.transform!.d,
          image.transform!.e,
          image.transform!.f,
        ),
        (20, 0, 0, -10, 30, 60),
      );
    },
    skip: !supported,
  );
}
