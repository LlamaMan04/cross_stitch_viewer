import 'dart:convert';
import 'dart:typed_data';

/// Creates a small original PDF with a single stroked cubic curve.
Uint8List curvePdfFixture() {
  return _singlePathPdf('10 10 m 20 20 30 30 40 40 c S\n');
}

/// Creates a page containing a translated and scaled native line.
Uint8List transformedLinePdfFixture() {
  return _singlePathPdf('q 2 0 0 2 5 7 cm 10 10 m 20 10 l S Q\n');
}

/// Wraps a path content stream in a minimal PDF with exact byte offsets.
Uint8List _singlePathPdf(String content) {
  // Build object offsets from ASCII bytes so the cross-reference is exact.
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << >> /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n${content}endstream',
  ];
  final output = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(output.length);
    output.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  final xref = output.length;
  output.write('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    output.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  output.write(
    'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n',
  );
  return Uint8List.fromList(ascii.encode(output.toString()));
}
