import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

/// Creates repeatable native page evidence without a real PDF engine.
class PdfEvidenceBuilder {
  /// Builds inspection evidence for the specified page count.
  static PdfSourceInspection inspection({
    int pageCount = 1,
    bool isEncrypted = false,
  }) => PdfSourceInspection(pageCount: pageCount, isEncrypted: isEncrypted);

  /// Builds one page containing a single synthetic native text span.
  static ExtractedPdfPage page({int pageIndex = 0}) => ExtractedPdfPage(
    pageIndex: pageIndex,
    bounds: PageRect(0, 0, 100, 100),
    textSpans: [PdfTextSpan(text: 'A', bounds: PageRect(10, 10, 20, 20))],
  );
}
