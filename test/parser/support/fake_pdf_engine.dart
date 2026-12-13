import 'dart:typed_data';

import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parse_result.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Predictable in-memory PDF adapter for parser contract tests.
class FakePdfEngine implements PdfEngine {
  /// Creates an adapter with explicit inspection and page evidence.
  FakePdfEngine({
    required this.inspection,
    required List<ExtractedPdfPage> pages,
    this.failure,
  }) : pages = List.unmodifiable(pages);

  /// Inspection result returned by this adapter.
  final PdfSourceInspection inspection;

  /// Page evidence indexed by source page index.
  final List<ExtractedPdfPage> pages;

  /// Optional error injected at every operation boundary.
  final Object? failure;

  /// Operations attempted, in their original order.
  final List<String> calls = [];

  @override
  String get version => 'fake-1';

  @override
  CapabilityReport get capabilities => CapabilityReport({
    'text': CapabilitySupport.supported,
    'resource-limits': CapabilitySupport.omitted,
  });

  /// Records an operation and applies cooperative cancellation and failure.
  void _begin(String operation, CancellationToken token) {
    calls.add(operation);
    if (token.isCancelled) throw const ParseOperationCancelled();
    if (failure case final error?) throw error;
  }

  @override
  Future<PdfSourceInspection> inspect(
    Uint8List bytes,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    _begin('inspect', cancellationToken);
    return inspection;
  }

  @override
  Future<ExtractedPdfPage> extractPage(
    Uint8List bytes,
    int pageIndex,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    _begin('extract:$pageIndex', cancellationToken);
    return pages.singleWhere((page) => page.pageIndex == pageIndex);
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
    _begin('render:$pageIndex', cancellationToken);
    return RenderedPdfRegion(
      width: 1,
      height: 1,
      pageToImage: PageTransform(1, 0, 0, 1, 0, 0),
      pixels: Uint8List.fromList([255, 255, 255, 255]),
    );
  }
}
