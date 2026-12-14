import 'dart:convert';
import 'dart:typed_data';

/// Creates an original, unencrypted PDF containing one blank 100-point page.
///
/// Byte offsets are calculated from ASCII source so the fixture does not depend
/// on an engine or on an external file or license.
Uint8List blankPdfFixture() {
  // Write the document objects in a deterministic order.
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << >> /Contents 4 0 R >>',
    '<< /Length 0 >>\nstream\n\nendstream',
  ];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(buffer.length);
    buffer.write('${index + 1} 0 obj\n${objects[index]}\nendobj\n');
  }
  // Point the cross-reference table at the exact byte offsets above.
  final xref = buffer.length;
  buffer.write('xref\n0 ${offsets.length}\n0000000000 65535 f \n');
  for (final offset in offsets.skip(1)) {
    buffer.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n',
  );
  return Uint8List.fromList(ascii.encode(buffer.toString()));
}
