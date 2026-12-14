import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Checks that synthetic engine fixtures retain their intended PDF structure.
void main() {
  // Read the original files as Latin-1 so character indexes equal byte offsets.
  String readFixture(String name) => latin1.decode(
    File('test/parser/engine_fixtures/$name').readAsBytesSync(),
  );

  test(
    'valid fixtures have correct cross-reference offsets and stream sizes',
    () {
      for (final name in ['rotated_crop.pdf', 'vector_grid_text.pdf']) {
        final data = readFixture(name);
        final start = RegExp(r'startxref\n(\d+)\n%%EOF').firstMatch(data)!;
        final xrefOffset = int.parse(start.group(1)!);
        expect(
          data.substring(xrefOffset, xrefOffset + 5),
          'xref\n',
          reason: name,
        );
        final xref = data.substring(xrefOffset).split('\n');
        final count = int.parse(xref[1].split(' ')[1]);
        for (var object = 1; object < count; object++) {
          final offset = int.parse(xref[object + 2].substring(0, 10));
          expect(
            data.substring(offset).startsWith('$object 0 obj\n'),
            isTrue,
            reason: name,
          );
        }
        final stream = RegExp(r'/Length (\d+) >>\nstream\n').firstMatch(data)!;
        final streamEnd = data.indexOf('endstream', stream.end);
        expect(
          streamEnd - stream.end,
          int.parse(stream.group(1)!),
          reason: name,
        );
      }
    },
  );

  test('fixtures retain rotation, vector and truncation cases', () {
    final rotated = readFixture('rotated_crop.pdf');
    expect(rotated, contains('/MediaBox [0 0 200 120]'));
    expect(rotated, contains('/CropBox [10 20 190 110] /Rotate 90'));
    final grid = readFixture('vector_grid_text.pdf');
    expect(grid, contains('10 10 m 70 10 l S'));
    expect(grid, contains('(A) Tj'));
    final truncated = readFixture('truncated_page_tree.pdf');
    expect(truncated, endsWith('/Kids ['));
    expect(truncated, isNot(contains('%%EOF')));
  });
}
