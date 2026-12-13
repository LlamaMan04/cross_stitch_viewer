import 'dart:async';

/// Stages at which a parser can report progress or cancellation.
enum ParseStage {
  /// Source inspection and limits.
  inspection,

  /// Page content extraction.
  extraction,

  /// Page and region classification.
  classification,

  /// Legend interpretation.
  legend,

  /// Grid calibration.
  grid,

  /// Cell and symbol interpretation.
  symbols,

  /// Placement of source panels.
  splicing,

  /// Draft or document validation.
  validation,
}

/// Progress at a stage boundary or during page processing.
class ParseProgress {
  /// Creates a progress event with an optional zero-based page and fraction.
  ParseProgress({required this.stage, this.pageIndex, this.fraction}) {
    if ((pageIndex != null && pageIndex! < 0) ||
        (fraction != null &&
            (!fraction!.isFinite || fraction! < 0 || fraction! > 1))) {
      throw ArgumentError('Invalid page index or progress fraction.');
    }
  }

  /// Current stage.
  final ParseStage stage;

  /// Zero-based page being processed, when applicable.
  final int? pageIndex;

  /// Fraction of the current operation completed, when known.
  final double? fraction;
}

/// Receives parser progress without exposing source content.
typedef ParseProgressCallback = void Function(ParseProgress progress);

/// Cooperative cancellation signal for a single parser job.
class CancellationToken {
  /// Completion signal shared by all listeners.
  final Completer<void> _cancelled = Completer<void>();

  /// Whether cancellation has been requested.
  bool get isCancelled => _cancelled.isCompleted;

  /// Completes when cancellation is requested.
  Future<void> get whenCancelled => _cancelled.future;

  /// Requests cancellation; repeated requests have no effect.
  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }
}
