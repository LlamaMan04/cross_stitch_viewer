import 'dart:typed_data';

import 'package:stitch_scope/domain/value_objects.dart';
import 'package:stitch_scope/parser/models/parse_result.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Builds deterministic source and review evidence without native dependencies.
class ParserEvidenceBuilder {
  /// Creates minimal synthetic bytes to identify a fake PDF source.
  static Uint8List sourceBytes() => Uint8List.fromList([37, 80, 68, 70, 45]);

  /// Creates a small draft containing one stitch, one blank and one unknown.
  static NormalizedPatternDraft draft() => NormalizedPatternDraft(
    dimensions: const PatternDimensions(1, 3),
    cells: {
      const GridCoordinate(0, 0): DraftCell(
        state: DraftCellState.stitch,
        symbolId: 'symbol-1',
      ),
      const GridCoordinate(0, 1): DraftCell(state: DraftCellState.blank),
    },
  );

  /// Creates a reproducible redacted report for fake-engine tests.
  static ParseReport report({int pageCount = 1}) => ParseReport(
    engineVersion: 'fake-1',
    capabilities: CapabilityReport({'text': CapabilitySupport.supported}),
    stageTimings: const <ParseStage, Duration>{},
    pageCount: pageCount,
  );

  /// Creates an opaque review evidence handle.
  static EvidenceHandle handle([String id = 'evidence-1']) =>
      EvidenceHandle(id);
}
