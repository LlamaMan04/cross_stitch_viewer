import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_engine.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

import 'support/pdfium_test_worker.dart';

/// Compares transient evidence without writing pattern content to disk.
Object evidence(ExtractedPdfPage page) => [
  [page.bounds.left, page.bounds.top, page.bounds.right, page.bounds.bottom],
  page.rotationDegrees,
  for (final span in page.textSpans)
    [
      span.text,
      span.bounds.left,
      span.bounds.top,
      span.bounds.right,
      span.bounds.bottom,
    ],
  for (final path in page.paths)
    [
      path.paintOperation,
      for (final command in path.commands)
        [command.operation, ...command.coordinates],
    ],
  for (final image in page.images)
    [
      image.width,
      image.height,
      image.colorSpace,
      image.bounds.left,
      image.bounds.top,
      image.bounds.right,
      image.bounds.bottom,
    ],
  page.omissions,
];

/// Exercises locally supplied pattern PDFs against independently inspected page boxes.
void main() {
  final limits = ParserResourceLimits(
    sourceBytes: 8 * 1024 * 1024,
    pages: 100,
    decompressedBytes: 256 * 1024 * 1024,
    objects: 500000,
    nestingDepth: 64,
    imageDimension: 32768,
    imagePixels: 100000000,
    renderDpi: 300,
    crops: 100,
    stageTime: const Duration(seconds: 30),
    jobTime: const Duration(minutes: 2),
    stageMemoryBytes: 256 * 1024 * 1024,
    totalMemoryBytes: 512 * 1024 * 1024,
  );
  // Page counts and first-page boxes were read independently with pypdf.
  final fixtures = <String, (int, double, double)>{
    'bojack-planetarium': (3, 595, 842),
    'cats-eye': (13, 595.32001, 841.91998),
    'christmas-desserts': (5, 595.276, 841.89),
    'got-stark': (19, 595, 842),
    'n-7-logo': (6, 841.91998, 595.32001),
    'netcracker': (4, 595.276, 841.89),
    'rainbow-dragon': (31, 612, 792),
  };
  // An optional directory also permits checking the missing-fixture behavior.
  final fixtureDirectory =
      Platform.environment['PDFIUM_PATTERN_FIXTURE_DIR'] ??
      'test/parser/fixtures/patterns';
  for (final entry in fixtures.entries) {
    final file = File('$fixtureDirectory/${entry.key}.pdf');
    test(
      'extracts ${entry.key} repeatably',
      () async {
        final bytes = file.readAsBytesSync();
        final runtime = PdfiumRuntime(
          maxSourceBytes: limits.sourceBytes,
          workerExecutable: pdfiumTestWorker(),
        );
        final engine = PdfiumEngine(runtime);
        try {
          final inspection = await engine.inspect(
            bytes,
            limits,
            CancellationToken(),
          );
          expect(inspection.pageCount, entry.value.$1);
          expect(inspection.isEncrypted, isFalse);
          for (final index in [0, 1]) {
            final first = await engine.extractPage(
              bytes,
              index,
              limits,
              CancellationToken(),
            );
            final second = await engine.extractPage(
              bytes,
              index,
              limits,
              CancellationToken(),
            );
            expect(evidence(first), evidence(second));
            expect(
              first.textSpans.length + first.paths.length + first.images.length,
              greaterThan(0),
            );
            if (index == 0) {
              expect(first.bounds.right, closeTo(entry.value.$2, 0.02));
              expect(first.bounds.bottom, closeTo(entry.value.$3, 0.02));
            }
          }
        } finally {
          await runtime.close();
        }
      },
      skip: !(Platform.isWindows || Platform.isLinux)
          ? 'Desktop worker required'
          : !file.existsSync()
          ? 'Local pattern PDF not supplied'
          : false,
    );
  }
}
