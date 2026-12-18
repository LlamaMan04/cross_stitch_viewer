import 'dart:typed_data';

import '../domain/pattern_document.dart';
import '../domain/pattern_provenance.dart';
import 'interfaces/pdf_engine.dart';
import 'models/parse_result.dart';
import 'models/parser_options.dart';
import 'models/parser_progress.dart';

/// Expected failures that can be safely explained without exposing source data.
enum ParserFailureKind {
  /// The source is not a readable PDF.
  malformedSource,

  /// The source requires a password or unsupported encryption.
  encryptedSource,

  /// An approved resource limit was exceeded.
  resourceLimit,

  /// The source uses an unsupported feature.
  unsupportedSource,
}

/// A predictable input failure reported by a parser stage or adapter.
class ParserInputException implements Exception {
  /// Identifies the failure without retaining sensitive adapter messages.
  const ParserInputException(this.kind);

  /// Safe classification of the failure.
  final ParserFailureKind kind;
}

/// Maps expected failures to fixed, redacted user-facing diagnostics.
ParserDiagnostic diagnosticForParserFailure(ParserFailureKind kind) {
  // Fixed messages prevent adapter errors from leaking paths or document text.
  final message = switch (kind) {
    ParserFailureKind.malformedSource => 'The PDF is malformed or unreadable.',
    ParserFailureKind.encryptedSource =>
      'The PDF is encrypted or requires a password.',
    ParserFailureKind.resourceLimit =>
      'The PDF exceeds a parser resource limit.',
    ParserFailureKind.unsupportedSource => 'The PDF uses unsupported features.',
  };
  return ParserDiagnostic(
    severity: DiagnosticSeverity.error,
    stage: DiagnosticStage.input,
    message: message,
  );
}

/// Mutable job-local progress shared with an injected parsing pipeline.
class ParseJobContext {
  /// Creates a context for one cooperative job.
  ParseJobContext(this.cancellationToken, this.onProgress);

  /// Signal checked by the pipeline between expensive operations.
  final CancellationToken cancellationToken;

  /// Optional recipient of redacted progress events.
  final ParseProgressCallback? onProgress;

  /// Last completed stage, retained for cancellation results.
  ParseStage? lastCompletedStage;

  /// Stops cooperative pipeline work when cancellation has been requested.
  void checkCancellation() {
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
  }

  /// Records a completed stage and emits its progress event.
  void completeStage(ParseStage stage) {
    lastCompletedStage = stage;
    onProgress?.call(ParseProgress(stage: stage, fraction: 1));
  }
}

/// Automatic pipeline output; successful automatic work always enters review.
typedef AutomaticParseWork = Future<ParseNeedsReview> Function(
  Uint8List bytes,
  ParserOptions options,
  ParseJobContext context,
);

/// Boundary that contains adapter and programming errors without leaking them.
class ParserFacade {
  /// Supplies a pipeline and a safe report for failures before inspection.
  const ParserFacade({required this.work, required this.initialReport});

  /// Injected automatic parsing implementation.
  final AutomaticParseWork work;

  /// Redacted report used if the pipeline cannot produce one.
  final ParseReport initialReport;

  /// Runs automatic work and returns review, failure, or cancellation.
  Future<ParseResult> parsePatternPdf(
    Uint8List bytes,
    ParserOptions options, {
    ParseProgressCallback? onProgress,
    CancellationToken? cancellationToken,
  }) async {
    final token = cancellationToken ?? CancellationToken();
    final context = ParseJobContext(token, onProgress);
    if (token.isCancelled) {
      return const ParseCancelled(lastCompletedStage: null);
    }
    if (bytes.length > options.maxSourceBytes) {
      return ParseFailed(
        diagnostics: [
          diagnosticForParserFailure(ParserFailureKind.resourceLimit),
        ],
        report: initialReport,
      );
    }
    try {
      final result = await work(bytes, options, context);
      if (token.isCancelled) {
        return ParseCancelled(lastCompletedStage: context.lastCompletedStage);
      }
      return result;
    } on PdfEngineException catch (error) {
      if (token.isCancelled) {
        return ParseCancelled(lastCompletedStage: context.lastCompletedStage);
      }
      final kind = switch (error.kind) {
        PdfEngineFailureKind.malformed => ParserFailureKind.malformedSource,
        PdfEngineFailureKind.encrypted => ParserFailureKind.encryptedSource,
        PdfEngineFailureKind.resourceLimit => ParserFailureKind.resourceLimit,
        PdfEngineFailureKind.unsupported => ParserFailureKind.unsupportedSource,
        PdfEngineFailureKind.rendering ||
        PdfEngineFailureKind.workerFailure => null,
      };
      return ParseFailed(
        diagnostics: [
          kind == null
              ? const ParserDiagnostic(
                  severity: DiagnosticSeverity.error,
                  stage: DiagnosticStage.input,
                  message: 'The parser encountered an internal engine error.',
                )
              : diagnosticForParserFailure(kind),
        ],
        report: initialReport,
      );
    } on ParserInputException catch (error) {
      if (token.isCancelled) {
        return ParseCancelled(lastCompletedStage: context.lastCompletedStage);
      }
      return ParseFailed(
        diagnostics: [diagnosticForParserFailure(error.kind)],
        report: initialReport,
      );
    } catch (_) {
      if (token.isCancelled) {
        return ParseCancelled(lastCompletedStage: context.lastCompletedStage);
      }
      return ParseFailed(
        diagnostics: const [
          ParserDiagnostic(
            severity: DiagnosticSeverity.error,
            stage: DiagnosticStage.input,
            message: 'The parser encountered an internal engine error.',
          ),
        ],
        report: initialReport,
      );
    }
  }

  /// Validates an approved review result before handing a document to callers.
  ParseResult finalizeReview({
    required ParseNeedsReview review,
    required PatternDocument document,
    required bool approved,
  }) {
    if (!approved ||
        review.draft.cells.length !=
            review.draft.dimensions.rows * review.draft.dimensions.columns ||
        review.draft.cells.values.any(
          (cell) => cell.state == DraftCellState.unknown,
        ) ||
        review.diagnostics.any(
          (diagnostic) => diagnostic.severity != DiagnosticSeverity.info,
        ) ||
        document.grid.dimensions.rows != review.draft.dimensions.rows ||
        document.grid.dimensions.columns != review.draft.dimensions.columns ||
        document.grid.cells.any((cell) => cell.needsReview)) {
      return review;
    }
    // The finalized grid must represent the reviewed cells exactly.
    for (final entry in review.draft.cells.entries) {
      final cell = document.grid.cellAt(entry.key);
      if (entry.value.state == DraftCellState.blank
          ? cell != null
          : cell?.symbolId != entry.value.symbolId) {
        return review;
      }
    }
    try {
      document.validate();
      return ParseSucceeded(document: document, report: review.report);
    } catch (_) {
      return review;
    }
  }
}
