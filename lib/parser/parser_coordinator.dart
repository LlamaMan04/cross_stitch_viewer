import 'dart:typed_data';

import 'interfaces/pdf_engine.dart';
import 'models/parse_result.dart';
import 'models/parser_options.dart';
import 'models/parser_progress.dart';
import 'parser_facade.dart';

/// Builds review data from transient extracted pages.
typedef ReviewEvidenceBuilder = Future<ParseNeedsReview> Function(
  List<ExtractedPdfPage> pages,
  ParseReport report,
  ParseJobContext context,
);

/// Coordinates inspection and page extraction through a portable PDF engine.
class ParserCoordinator {
  /// Creates a coordinator with a review evidence builder.
  const ParserCoordinator({required this.engine, required this.buildReview});

  /// Engine used for source operations.
  final PdfEngine engine;

  /// Consumer of the extracted transient evidence.
  final ReviewEvidenceBuilder buildReview;

  /// Runs the supported stages with cooperative resource checks.
  Future<ParseNeedsReview> run(
    Uint8List bytes,
    ParserOptions options,
    ParseJobContext context,
  ) async {
    final job = Stopwatch()..start();
    final stage = Stopwatch()..start();
    final timings = <ParseStage, Duration>{};

    // Check elapsed budgets and cancellation at each operation boundary.
    void check() {
      if (context.cancellationToken.isCancelled) {
        throw const ParseOperationCancelled();
      }
      if (job.elapsed > options.limits.jobTime ||
          stage.elapsed > options.limits.stageTime) {
        throw const ParserInputException(ParserFailureKind.resourceLimit);
      }
    }

    check();
    if (bytes.length > options.limits.sourceBytes) {
      throw const ParserInputException(ParserFailureKind.resourceLimit);
    }
    final inspection = await engine.inspect(
      bytes,
      options.limits,
      context.cancellationToken,
    );
    check();
    if (inspection.isEncrypted == true) {
      throw const ParserInputException(ParserFailureKind.encryptedSource);
    }
    if (inspection.isEncrypted == null) {
      throw const ParserInputException(ParserFailureKind.unsupportedSource);
    }
    if (inspection.pageCount > options.limits.pages) {
      throw const ParserInputException(ParserFailureKind.resourceLimit);
    }
    timings[ParseStage.inspection] = stage.elapsed;
    context.completeStage(ParseStage.inspection);
    stage.reset();
    final pages = <ExtractedPdfPage>[];
    for (var index = 0; index < inspection.pageCount; index++) {
      check();
      final page = await engine.extractPage(
        bytes,
        index,
        options.limits,
        context.cancellationToken,
      );
      check();
      if (page.pageIndex != index) throw StateError('Invalid page index');
      pages.add(page);
      context.onProgress?.call(
        ParseProgress(
          stage: ParseStage.extraction,
          pageIndex: index,
          fraction: (index + 1) / inspection.pageCount,
        ),
      );
    }
    timings[ParseStage.extraction] = stage.elapsed;
    context.completeStage(ParseStage.extraction);
    stage.reset();
    check();
    final result = await buildReview(
      List.unmodifiable(pages),
      ParseReport(
        engineVersion: engine.version,
        capabilities: engine.capabilities,
        stageTimings: timings,
        pageCount: inspection.pageCount,
        sourceBytes: bytes.length,
      ),
      context,
    );
    check();
    return result;
  }
}
