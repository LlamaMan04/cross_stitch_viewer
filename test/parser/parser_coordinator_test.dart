import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parse_result.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';
import 'package:stitch_scope/parser/parser_coordinator.dart';
import 'package:stitch_scope/parser/parser_facade.dart';

import 'support/fake_pdf_engine.dart';
import 'support/parser_evidence_builder.dart';
import 'support/pdf_evidence_builder.dart';

/// Exercises orchestration through the fake engine and facade.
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
    reviewConfidenceThreshold: .8,
    featureProfileVersion: '1',
    parserVersion: '1',
  );

  /// Creates a facade that converts extracted evidence into a review draft.
  ParserFacade facade(FakePdfEngine engine) {
    final coordinator = ParserCoordinator(
      engine: engine,
      buildReview: (pages, report, context) async => ParseNeedsReview(
        draft: ParserEvidenceBuilder.draft(),
        report: report,
        diagnostics: [],
        evidence: [],
      ),
    );
    return ParserFacade(
      work: coordinator.run,
      initialReport: ParserEvidenceBuilder.report(),
    );
  }

  test('extracts pages and returns a review report', () async {
    final engine = FakePdfEngine(
      inspection: PdfEvidenceBuilder.inspection(),
      pages: [PdfEvidenceBuilder.page()],
    );
    final result = await facade(engine).parsePatternPdf(
      ParserEvidenceBuilder.sourceBytes(),
      options,
    ) as ParseNeedsReview;
    expect(engine.calls, ['inspect', 'extract:0']);
    expect(result.report.pageCount, 1);
    expect(
      result.report.capabilities.features['resource-limits'],
      CapabilitySupport.omitted,
    );
  });

  test('rejects excess pages before extraction', () async {
    final engine = FakePdfEngine(
      inspection: PdfEvidenceBuilder.inspection(pageCount: 3),
      pages: [],
    );
    expect(
      await facade(engine)
          .parsePatternPdf(ParserEvidenceBuilder.sourceBytes(), options),
      isA<ParseFailed>(),
    );
    expect(engine.calls, ['inspect']);
  });

  for (final (encrypted, expectedMessage) in [
    (true, 'The PDF is encrypted or requires a password.'),
    (null, 'The PDF uses unsupported features.'),
  ]) {
    test('rejects encryption state $encrypted before extraction', () async {
      final engine = FakePdfEngine(
        inspection: PdfSourceInspection(pageCount: 1, isEncrypted: encrypted),
        pages: [],
      );
      final result = await facade(engine).parsePatternPdf(
        ParserEvidenceBuilder.sourceBytes(),
        options,
      ) as ParseFailed;
      expect(result.diagnostics.single.message, expectedMessage);
      expect(engine.calls, ['inspect']);
    });
  }

  test('cancels between inspection and extraction', () async {
    final engine = FakePdfEngine(
      inspection: PdfEvidenceBuilder.inspection(),
      pages: [PdfEvidenceBuilder.page()],
    );
    final token = CancellationToken();
    final result = await facade(engine).parsePatternPdf(
      ParserEvidenceBuilder.sourceBytes(),
      options,
      cancellationToken: token,
      onProgress: (progress) {
        if (progress.stage == ParseStage.inspection) token.cancel();
      },
    );
    expect(
      (result as ParseCancelled).lastCompletedStage,
      ParseStage.inspection,
    );
    expect(engine.calls, ['inspect']);
  });
}
