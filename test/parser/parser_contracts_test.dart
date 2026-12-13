import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/domain/value_objects.dart';
import 'package:stitch_scope/parser/models/parse_result.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Exercises the parser's public value contracts without a native engine.
void main() {
  test('options validate limits and retain an immutable locale set', () {
    // Keep a mutable input to verify that options take their own snapshot.
    final locales = <String>{'en'};
    final options = ParserOptions(
      maxSourceBytes: 100,
      maxPages: 2,
      maxRenderDpi: 300,
      maxImagePixels: 1000,
      timeout: const Duration(seconds: 1),
      stageMemoryBytes: 1000,
      enableOcr: true,
      ocrLocales: locales,
      reviewConfidenceThreshold: 0.8,
      featureProfileVersion: '1',
      parserVersion: '1',
    );
    locales.add('fr');
    expect(options.ocrLocales, {'en'});
    expect(() => options.ocrLocales.add('de'), throwsUnsupportedError);
    expect(
      () => ParserOptions(
        maxSourceBytes: 0,
        maxPages: 2,
        maxRenderDpi: 300,
        maxImagePixels: 1000,
        timeout: const Duration(seconds: 1),
        stageMemoryBytes: 1000,
        enableOcr: false,
        ocrLocales: {},
        reviewConfidenceThreshold: 0.8,
        featureProfileVersion: '1',
        parserVersion: '1',
      ),
      throwsArgumentError,
    );
  });

  test('draft preserves blank, unknown and stitch states', () {
    // The omitted cell must remain unknown, rather than becoming blank.
    final cells = <GridCoordinate, DraftCell>{
      const GridCoordinate(0, 0): DraftCell(state: DraftCellState.blank),
      const GridCoordinate(0, 1): DraftCell(
        state: DraftCellState.stitch,
        symbolId: 's',
      ),
    };
    final draft = NormalizedPatternDraft(
      dimensions: const PatternDimensions(1, 3),
      cells: cells,
    );
    cells.clear();
    expect(draft.stateAt(const GridCoordinate(0, 0)), DraftCellState.blank);
    expect(draft.stateAt(const GridCoordinate(0, 1)), DraftCellState.stitch);
    expect(draft.stateAt(const GridCoordinate(0, 2)), DraftCellState.unknown);
    expect(() => draft.stateAt(const GridCoordinate(1, 0)), throwsRangeError);
    expect(
      () => DraftCell(state: DraftCellState.unknown, symbolId: 's'),
      throwsArgumentError,
    );
  });

  test('cancellation is observable and idempotent', () async {
    // Multiple listeners can await the same cooperative cancellation request.
    final token = CancellationToken();
    expect(token.isCancelled, isFalse);
    final signal = token.whenCancelled;
    token.cancel();
    token.cancel();
    await signal;
    expect(token.isCancelled, isTrue);
  });

  test(
    'reports copy their mutable collections and reject invalid progress',
    () {
      // Mutating adapter-owned collections must not alter a completed report.
      final features = <String, CapabilitySupport>{
        'text': CapabilitySupport.supported,
      };
      final timings = <ParseStage, Duration>{
        ParseStage.inspection: Duration.zero,
      };
      final report = ParseReport(
        engineVersion: '1',
        capabilities: CapabilityReport(features),
        stageTimings: timings,
        pageCount: 1,
      );
      features.clear();
      timings.clear();
      expect(report.capabilities.features, {
        'text': CapabilitySupport.supported,
      });
      expect(report.stageTimings, {ParseStage.inspection: Duration.zero});
      expect(
        () => ParseProgress(stage: ParseStage.grid, fraction: double.nan),
        throwsArgumentError,
      );
    },
  );
}
