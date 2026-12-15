import 'package:flutter_test/flutter_test.dart';
import 'package:pdfium_flutter/pdfium_flutter.dart';

/// Checks that the selected package can load and initialize its native library.
void main() {
  test('PDFium native library initializes and shuts down', () {
    // Resolve the packaged library before calling its lifecycle functions.
    final pdfium = getPdfium();
    pdfium.FPDF_InitLibrary();
    pdfium.FPDF_DestroyLibrary();
  });
}
