import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';

/// Exercises resource-policy validation independently of native adapters.
void main() {
  /// Builds a small valid set of budgets for each test.
  ParserResourceLimits limits({
    int objects = 10,
    int memory = 100,
    Duration stage = const Duration(seconds: 1),
  }) => ParserResourceLimits(
    sourceBytes: 100,
    pages: 2,
    decompressedBytes: 200,
    objects: objects,
    nestingDepth: 3,
    imageDimension: 20,
    imagePixels: 400,
    renderDpi: 72,
    crops: 10,
    stageTime: stage,
    jobTime: const Duration(seconds: 2),
    stageMemoryBytes: memory,
    totalMemoryBytes: 100,
    ceilings: const ParserResourceCeilings(objects: 10),
  );

  test('accepts limits at approved ceilings', () {
    expect(limits().objects, 10);
  });
  test('rejects zero and values beyond application ceilings', () {
    expect(() => limits(objects: 0), throwsArgumentError);
    expect(() => limits(objects: 11), throwsArgumentError);
  });
  test('rejects stage budgets exceeding the job budget', () {
    expect(() => limits(memory: 101), throwsArgumentError);
    expect(
      () => limits(stage: const Duration(seconds: 3)),
      throwsArgumentError,
    );
  });
}
