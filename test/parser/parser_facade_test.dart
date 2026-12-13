import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/domain/pattern_document.dart';
import 'package:stitch_scope/domain/pattern_grid.dart';
import 'package:stitch_scope/domain/value_objects.dart';
import 'package:stitch_scope/parser/models/parse_result.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';
import 'package:stitch_scope/parser/parser_facade.dart';

/// Exercises the facade using deterministic in-memory work.
void main() {
  final options = ParserOptions(
    maxSourceBytes: 10,
    maxPages: 2,
    maxRenderDpi: 100,
    maxImagePixels: 100,
    timeout: const Duration(seconds: 1),
    stageMemoryBytes: 100,
    enableOcr: false,
    ocrLocales: {},
    reviewConfidenceThreshold: 0.8,
    featureProfileVersion: '1',
    parserVersion: '1',
  );
  final report = ParseReport(
    engineVersion: 'fake',
    capabilities: CapabilityReport({}),
    stageTimings: {},
    pageCount: 1,
  );
  final review = ParseNeedsReview(
    draft: NormalizedPatternDraft(
      dimensions: const PatternDimensions(1, 1),
      cells: {
        const GridCoordinate(0, 0): DraftCell(state: DraftCellState.blank),
      },
    ),
    report: report,
    diagnostics: [],
    evidence: [],
  );
  final document = PatternDocument(
    id: 'id',
    title: 'title',
    schemaVersion: 1,
    grid: PatternGrid(dimensions: const PatternDimensions(1, 1), cells: []),
    threads: [],
    symbols: [],
  );

  test(
    'automatic work enters review and approval validates finalization',
    () async {
      final facade = ParserFacade(
        initialReport: report,
        work: (_, _, context) async {
          context.completeStage(ParseStage.inspection);
          return review;
        },
      );
      expect(await facade.parsePatternPdf(Uint8List(1), options), same(review));
      expect(
        facade.finalizeReview(
          review: review,
          document: document,
          approved: false,
        ),
        same(review),
      );
      expect(
        facade.finalizeReview(
          review: review,
          document: document,
          approved: true,
        ),
        isA<ParseSucceeded>(),
      );
    },
  );

  test('cancellation records last completed stage', () async {
    final token = CancellationToken();
    final facade = ParserFacade(
      initialReport: report,
      work: (_, _, context) async {
        context.completeStage(ParseStage.inspection);
        token.cancel();
        return review;
      },
    );
    final result = await facade.parsePatternPdf(
      Uint8List(1),
      options,
      cancellationToken: token,
    );
    expect(
      (result as ParseCancelled).lastCompletedStage,
      ParseStage.inspection,
    );
  });

  test('input and unexpected failures are redacted', () async {
    final facade = ParserFacade(
      initialReport: report,
      work: (_, _, _) async => throw StateError('secret source path'),
    );
    final failure =
        await facade.parsePatternPdf(Uint8List(1), options) as ParseFailed;
    expect(failure.diagnostics.single.message, isNot(contains('secret')));
    final tooLarge =
        await facade.parsePatternPdf(Uint8List(11), options) as ParseFailed;
    expect(tooLarge.diagnostics.single.message, contains('limit'));
    final invalid = ParserFacade(
      initialReport: report,
      work: (_, _, _) async =>
          throw const ParserInputException(ParserFailureKind.malformedSource),
    );
    expect(
      (await invalid.parsePatternPdf(
        Uint8List(1),
        options,
      ) as ParseFailed).diagnostics.single.message,
      contains('malformed'),
    );
  });
}
