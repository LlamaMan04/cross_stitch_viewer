import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/interfaces/recognition.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

void main() {
  // Supply small budgets without depending on any native engine.
  final limits = ParserResourceLimits(
    sourceBytes: 100,
    pages: 2,
    decompressedBytes: 100,
    objects: 10,
    nestingDepth: 10,
    imageDimension: 10,
    imagePixels: 100,
    renderDpi: 72,
    crops: 5,
    stageTime: const Duration(seconds: 1),
    jobTime: const Duration(seconds: 2),
    stageMemoryBytes: 100,
    totalMemoryBytes: 200,
  );
  // Create a bounded, independently owned raster crop.
  final bytes = Uint8List.fromList([1, 2, 3, 4]);
  final region = RenderedPdfRegion(
    width: 1,
    height: 1,
    pageToImage: PageTransform(1, 0, 0, 1, 0, 0),
    pixels: bytes,
  );

  test('rendered pixels are defensively copied', () {
    bytes[0] = 9;
    final copy = region.pixels;
    expect(copy[0], 1);
    copy[0] = 8;
    expect(region.pixels[0], 1);
  });

  test(
    'disabled recognizers report unavailable rather than empty evidence',
    () async {
      const ocr = DisabledOcrEngine();
      const classifier = DisabledVisualSymbolClassifier();
      expect(ocr.isAvailable, isFalse);
      expect(classifier.isAvailable, isFalse);
      await expectLater(
        ocr.recognize(region, {'en'}, limits, CancellationToken()),
        throwsUnsupportedError,
      );
      await expectLater(
        classifier.classify(region, {'symbol'}, limits, CancellationToken()),
        throwsUnsupportedError,
      );
    },
  );

  test('disabled recognizers honor cancellation first', () async {
    final token = CancellationToken()..cancel();
    await expectLater(
      const DisabledOcrEngine().recognize(region, {'en'}, limits, token),
      throwsA(isA<ParseOperationCancelled>()),
    );
    await expectLater(
      const DisabledVisualSymbolClassifier().classify(
        region,
        {'x'},
        limits,
        token,
      ),
      throwsA(isA<ParseOperationCancelled>()),
    );
  });
}
