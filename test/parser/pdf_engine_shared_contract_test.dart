import 'dart:typed_data';

import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

import 'support/blank_pdf_fixture.dart';
import 'support/fake_pdf_engine.dart';
import 'support/pdf_engine_contract.dart';

/// Adapts deterministic fake evidence to the shared blank-page fixture.
class _ContractFakeEngine extends FakePdfEngine {
  /// Creates a fake for the common one-page source.
  _ContractFakeEngine()
    : super(
        inspection: PdfSourceInspection(pageCount: 1, isEncrypted: false),
        pages: [
          ExtractedPdfPage(pageIndex: 0, bounds: PageRect(0, 0, 100, 100)),
        ],
      );

  @override
  Future<PdfSourceInspection> inspect(
    Uint8List bytes,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    // The fake recognizes only the exact fixture and honors cancellation first.
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
    final expected = blankPdfFixture();
    if (bytes.length != expected.length ||
        !List.generate(
          bytes.length,
          (index) => bytes[index] == expected[index],
        ).every((same) => same)) {
      throw const PdfEngineException(PdfEngineFailureKind.malformed);
    }
    return super.inspect(bytes, limits, cancellationToken);
  }

  @override
  Future<RenderedPdfRegion> renderRegion(
    Uint8List bytes,
    int pageIndex,
    PageRect bounds,
    int dpi,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    // Delegate boundary handling to the fake and supply the fixture transform.
    await super.renderRegion(
      bytes,
      pageIndex,
      bounds,
      dpi,
      limits,
      cancellationToken,
    );
    return RenderedPdfRegion(
      width: 1,
      height: 1,
      pageToImage: PageTransform(1, 0, 0, 1, -10, -20),
      pixels: Uint8List.fromList([255, 255, 255, 255]),
    );
  }
}

/// Registers the reusable suite with the in-memory adapter.
void main() {
  pdfEngineContractTests(
    name: 'fake',
    create: () async => PdfEngineContractAdapter(_ContractFakeEngine()),
    source: blankPdfFixture,
  );
}
