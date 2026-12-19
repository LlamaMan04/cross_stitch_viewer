import '../../domain/pattern_document.dart';
import '../../domain/pattern_provenance.dart';
import '../../domain/value_objects.dart';
import 'parser_progress.dart';

/// Opaque identifier for transient evidence retained for review.
class EvidenceHandle {
  /// Creates a handle scoped to the parsing job.
  EvidenceHandle(this.id) {
    if (id.trim().isEmpty) throw ArgumentError.value(id, 'id');
  }

  /// Stable identifier within the job, never source content or a file path.
  final String id;
}

/// Whether an engine supports a feature of the source.
enum CapabilitySupport {
  /// The feature is supported.
  supported,

  /// The feature is intentionally omitted.
  omitted,

  /// Support could not be established.
  unknown,
}

/// Stable identifiers for independently enforced engine features and limits.
abstract final class PdfCapability {
  /// Source bytes checked before native allocation, per operation.
  static const sourceBytes = 'source-bytes';

  /// Page count checked after opening, before page traversal.
  static const pageCountLimit = 'page-count-limit';

  /// Protected documents detected during opening and inspection.
  static const encryptionDetection = 'encryption-detection';

  /// Adapter-level traversal object counts.
  static const traversalCounts = 'adapter-traversal-counts';

  /// Raster dimensions, pixel count, DPI and crop budgets.
  static const rasterBudgets = 'raster-budgets';

  /// Bytes expanded internally by the native engine.
  static const decompression = 'internal-decompression-limit';

  /// Native engine memory consumption.
  static const nativeMemory = 'native-memory-limit';

  /// Native parser nesting depth.
  static const nesting = 'native-nesting-limit';

  /// Hard interruption of a native operation.
  static const interruptibility = 'native-interruptibility';
}

/// Engine capability findings using feature identifiers rather than source data.
class CapabilityReport {
  /// Copies the feature findings into an immutable report.
  CapabilityReport(Map<String, CapabilitySupport> features)
    : features = Map.unmodifiable(features);

  /// Support status keyed by feature identifier.
  final Map<String, CapabilitySupport> features;
}

/// Redacted measurements and capabilities from a parsing job.
class ParseReport {
  /// Creates a report with immutable stage timings.
  ParseReport({
    required this.engineVersion,
    required this.capabilities,
    required Map<ParseStage, Duration> stageTimings,
    required this.pageCount,
    this.sourceBytes,
    this.aggregateConfidence,
  }) : stageTimings = Map.unmodifiable(stageTimings) {
    if (engineVersion.trim().isEmpty ||
        pageCount < 0 ||
        (sourceBytes != null && sourceBytes! < 0) ||
        stageTimings.values.any((time) => time.isNegative) ||
        (aggregateConfidence != null &&
            (!aggregateConfidence!.isFinite ||
                aggregateConfidence! < 0 ||
                aggregateConfidence! > 1))) {
      throw ArgumentError('Invalid parse report measurements.');
    }
  }

  /// Engine version, without source content or paths.
  final String engineVersion;

  /// Features supported or omitted by the engine.
  final CapabilityReport capabilities;

  /// Time spent in completed stages.
  final Map<ParseStage, Duration> stageTimings;

  /// Number of source pages detected.
  final int pageCount;

  /// Source size in bytes, when measured.
  final int? sourceBytes;

  /// Aggregate confidence from zero to one, when available.
  final double? aggregateConfidence;
}

/// Interpretation of a draft grid coordinate.
enum DraftCellState {
  /// No reliable interpretation is available.
  unknown,

  /// The coordinate is confirmed to have no stitch.
  blank,

  /// The coordinate contains a stitch.
  stitch,
}

/// Reviewable cell state, including unresolved cells.
class DraftCell {
  /// Creates a cell; only stitch cells carry a symbol ID.
  DraftCell({required this.state, this.symbolId}) {
    if ((state == DraftCellState.stitch &&
            (symbolId == null || symbolId!.trim().isEmpty)) ||
        (state != DraftCellState.stitch && symbolId != null)) {
      throw ArgumentError('Only stitch cells must have a nonempty symbol ID.');
    }
  }

  /// Current interpretation.
  final DraftCellState state;

  /// Provisional symbol reference for a stitch.
  final String? symbolId;
}

/// Incomplete pattern grid used during review; absent cells are unknown.
class NormalizedPatternDraft {
  /// Copies reviewable cells without requiring a valid document.
  NormalizedPatternDraft({
    required this.dimensions,
    required Map<GridCoordinate, DraftCell> cells,
  }) : cells = Map.unmodifiable(cells) {
    dimensions.validate();
    if (cells.keys.any((coordinate) => !dimensions.contains(coordinate))) {
      throw ArgumentError('Draft cells must lie within the grid.');
    }
  }

  /// Known grid extent.
  final PatternDimensions dimensions;

  /// Explicitly interpreted coordinates; unlisted coordinates are unknown.
  final Map<GridCoordinate, DraftCell> cells;

  /// Returns the interpretation at a coordinate, defaulting to unknown.
  DraftCellState stateAt(GridCoordinate coordinate) {
    if (!dimensions.contains(coordinate)) {
      throw RangeError('Coordinate outside draft.');
    }
    return cells[coordinate]?.state ?? DraftCellState.unknown;
  }
}

/// Outcome of automatic parsing or finalization after review.
sealed class ParseResult {
  /// Base constructor for the closed result variants.
  const ParseResult();
}

/// Automatic parsing produced a draft requiring user review.
final class ParseNeedsReview extends ParseResult {
  /// Creates a review result and copies diagnostics and evidence handles.
  ParseNeedsReview({
    required this.draft,
    required this.report,
    required Iterable<ParserDiagnostic> diagnostics,
    required Iterable<EvidenceHandle> evidence,
    this.provisionalDocument,
  }) : diagnostics = List.unmodifiable(diagnostics),
       evidence = List.unmodifiable(evidence);

  /// Draft that can represent incomplete work.
  final NormalizedPatternDraft draft;

  /// Redacted job report.
  final ParseReport report;

  /// Findings for the reviewer.
  final List<ParserDiagnostic> diagnostics;

  /// Available transient correction evidence.
  final List<EvidenceHandle> evidence;

  /// Optional provisional document, never a substitute for review.
  final PatternDocument? provisionalDocument;
}

/// Review was completed and produced a validated document.
final class ParseSucceeded extends ParseResult {
  /// Creates a successful finalization result.
  const ParseSucceeded({required this.document, required this.report});

  /// Final document for the library and viewer.
  final PatternDocument document;

  /// Redacted job report.
  final ParseReport report;
}

/// Parsing or finalization could not safely proceed.
final class ParseFailed extends ParseResult {
  /// Creates a failure with diagnostics and a capability/resource report.
  ParseFailed({
    required Iterable<ParserDiagnostic> diagnostics,
    required this.report,
  }) : diagnostics = List.unmodifiable(diagnostics);

  /// Reasons the job failed.
  final List<ParserDiagnostic> diagnostics;

  /// Redacted measurements and engine capabilities.
  final ParseReport report;
}

/// The job was cancelled before a document was saved.
final class ParseCancelled extends ParseResult {
  /// Creates a cancellation result; null means no stage completed.
  const ParseCancelled({required this.lastCompletedStage});

  /// Last fully completed stage, if any.
  final ParseStage? lastCompletedStage;
}
