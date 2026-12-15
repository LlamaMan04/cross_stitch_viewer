import 'dart:typed_data';
import 'dart:ffi';
import 'dart:io';
import 'dart:convert';

import 'package:ffi/ffi.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';

import '../../../test/parser/support/blank_pdf_fixture.dart';
import 'curve_pdf_fixture.dart';
import 'native_inspection.dart';

/// Enables explicit dependency directories within this short-lived process.
void configureWindowsDllDirectories() {
  if (!Platform.isWindows) return;
  final kernel = DynamicLibrary.open('kernel32.dll');
  final setDefaults = kernel
      .lookupFunction<Int32 Function(Uint32), int Function(int)>(
        'SetDefaultDllDirectories',
      );
  final addDirectory = kernel
      .lookupFunction<
        Pointer<Void> Function(Pointer<Utf16>),
        Pointer<Void> Function(Pointer<Utf16>)
      >('AddDllDirectory');
  if (setDefaults(0x1000) == 0) {
    throw StateError('Unable to configure native DLL search paths.');
  }
  for (final path
      in (Platform.environment['PDF_EVAL_DLL_DIRS'] ?? '')
          .split(';')
          .where((path) => path.isNotEmpty)) {
    final nativePath = path.toNativeUtf16();
    try {
      if (addDirectory(nativePath) == nullptr) {
        throw StateError('Unable to add a native dependency directory.');
      }
    } finally {
      calloc.free(nativePath);
    }
  }
}

/// Exercises a single library without loading Flutter's native dependencies.
void main(List<String> args) {
  if (args.length != 1) throw ArgumentError('Expected a library path.');
  configureWindowsDllDirectories();
  final engine = NativeInspectionLibrary(args.single);
  try {
    final source = blankPdfFixture();
    final result = engine.inspect(source, maxSourceBytes: source.length);
    if (result.pageCount != 1 || result.bounds != (0.0, 0.0, 100.0, 100.0)) {
      throw StateError('Unexpected page inspection.');
    }
    // Verify typed failures and that a later valid open still succeeds.
    void expectStatus(int status, void Function() operation) {
      try {
        operation();
      } on NativeInspectionException catch (error) {
        if (error.status == status) return;
        rethrow;
      }
      throw StateError('Expected native status $status.');
    }

    expectStatus(
      1,
      () => engine.inspect(source, maxSourceBytes: source.length, pageIndex: 1),
    );
    expectStatus(
      1,
      () =>
          engine.inspect(Uint8List.fromList([0, 1, 2, 3]), maxSourceBytes: 100),
    );
    expectStatus(
      4,
      () => engine.inspect(source, maxSourceBytes: source.length - 1),
    );
    // An engine without text extraction must report it as unsupported.
    if ((engine.capabilities & 4) == 0) {
      expectStatus(
        5,
        () => engine.extract(
          source,
          maxSourceBytes: source.length,
          maxResultBytes: 4096,
        ),
      );
    } else {
      final page = engine.extract(
        source,
        maxSourceBytes: source.length,
        maxResultBytes: 4096,
      );
      if (page.pageIndex != 0 || page.textSpans.isNotEmpty) {
        throw StateError('Unexpected blank page evidence.');
      }
    }
    expectStatus(
      5,
      () => engine.render(
        source,
        maxSourceBytes: source.length,
        maxPixels: 100,
        maxDimension: 10,
        dpi: 72,
        bounds: PageRect(0, 0, 1, 1),
      ),
    );
    if (engine.inspect(source, maxSourceBytes: source.length).pageCount != 1) {
      throw StateError('Unable to reopen source after failure.');
    }
    // Check real fixture bytes rather than only the generated blank page.
    final vector = File('test/parser/engine_fixtures/vector_grid_text.pdf')
        .readAsBytesSync();
    final vectorResult = engine.inspect(vector, maxSourceBytes: vector.length);
    if (vectorResult.pageCount != 1 ||
        vectorResult.bounds != (0.0, 0.0, 100.0, 100.0)) {
      throw StateError('Unexpected vector fixture page bounds.');
    }
    if ((engine.capabilities & 4) != 0) {
      final page = engine.extract(
        vector,
        maxSourceBytes: vector.length,
        maxResultBytes: 4096,
      );
      if (page.textSpans.length != 1 || page.textSpans.single.text != 'A') {
        throw StateError('Unexpected vector fixture text.');
      }
      final symbol = page.textSpans.single.bounds;
      if (symbol.left < 19 ||
          symbol.right > 30 ||
          symbol.top < 70 ||
          symbol.bottom > 88) {
        throw StateError(
          'Unexpected vector fixture symbol geometry: ${symbol.left}, ${symbol.top}, ${symbol.right}, ${symbol.bottom}.',
        );
      }
      if ((engine.capabilities & 8) != 0) {
        if (page.paths.length != 6 ||
            page.paths.any(
              (path) =>
                  path.commands.length != 2 ||
                  path.commands.first.operation != 'move' ||
                  path.commands.last.operation != 'line',
            )) {
          throw StateError('Unexpected native grid line evidence.');
        }
        final first = page.paths.first.commands;
        if (first[0].coordinates[0] != 10 ||
            first[0].coordinates[1] != 90 ||
            first[1].coordinates[0] != 70 ||
            first[1].coordinates[1] != 90) {
          throw StateError('Unexpected native grid line coordinates.');
        }
      }
      expectStatus(
        4,
        () => engine.extract(
          vector,
          maxSourceBytes: vector.length,
          maxResultBytes: 1,
        ),
      );
      if ((engine.capabilities & 8) != 0) {
        final curve = curvePdfFixture();
        expectStatus(
          5,
          () => engine.extract(
            curve,
            maxSourceBytes: curve.length,
            maxResultBytes: 4096,
          ),
        );
        final shading = shadingPdfFixture();
        expectStatus(
          5,
          () => engine.extract(
            shading,
            maxSourceBytes: shading.length,
            maxResultBytes: 4096,
          ),
        );
        final transformed = transformedLinePdfFixture();
        final transformedPage = engine.extract(
          transformed,
          maxSourceBytes: transformed.length,
          maxResultBytes: 4096,
        );
        expectStatus(
          4,
          () => engine.extract(
            transformed,
            maxSourceBytes: transformed.length,
            maxResultBytes: 200,
          ),
        );
        if (transformedPage.paths.length != 1 ||
            transformedPage.paths.single.commands.length != 2) {
          throw StateError('Unexpected transformed path.');
        }
        final commands = transformedPage.paths.single.commands;
        if (commands.first.coordinates[0] != 25 ||
            commands.first.coordinates[1] != 73 ||
            commands.last.coordinates[0] != 45 ||
            commands.last.coordinates[1] != 73) {
          throw StateError('Native path transform was not preserved.');
        }
      }
    }
    final rotated = File('test/parser/engine_fixtures/rotated_crop.pdf')
        .readAsBytesSync();
    final rotatedResult = engine.inspect(
      rotated,
      maxSourceBytes: rotated.length,
    );
    if ((engine.capabilities & 4) != 0) {
      expectStatus(
        5,
        () => engine.extract(
          rotated,
          maxSourceBytes: rotated.length,
          maxResultBytes: 4096,
        ),
      );
    }
    final (left, top, right, bottom) = rotatedResult.bounds;
    stdout.writeln('rotated_crop raw page bounds: ${rotatedResult.bounds}');
    // Current bounds are raw engine output, not normalized page-box metadata.
    if (rotatedResult.pageCount != 1 ||
        ![left, top, right, bottom].every((v) => v.isFinite) ||
        right <= left ||
        bottom <= top) {
      throw StateError('Invalid rotated fixture page bounds.');
    }
    final width = right - left;
    final height = bottom - top;
    // Engines currently expose either the rotated extent or the crop box.
    bool near(double a, double b) => (a - b).abs() < 0.01;
    if (!((near(width, 90) && near(height, 180)) ||
        (near(width, 180) && near(height, 90)))) {
      throw StateError('Unexpected rotated crop extent: $width x $height.');
    }
    // A truncated page tree cannot yield a usable page in these fixtures.
    final truncated = File(
      'test/parser/engine_fixtures/truncated_page_tree.pdf',
    ).readAsBytesSync();
    expectStatus(
      1,
      () => engine.inspect(truncated, maxSourceBytes: truncated.length),
    );
    // Include the user's local-only derivatives when explicitly configured.
    final localManifest = Platform.environment['PDF_EVAL_PATTERN_MANIFEST'];
    if (localManifest != null && localManifest.isNotEmpty) {
      final manifestFile = File(localManifest);
      final manifest =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      for (final item in manifest['fixtures'] as List<dynamic>) {
        final fixture = item as Map<String, dynamic>;
        final input = File(
          '${manifestFile.parent.path}${Platform.pathSeparator}${fixture['path']}',
        ).readAsBytesSync();
        if (fixture['operation'] == 'encrypted') {
          expectStatus(
            2,
            () => engine.inspect(input, maxSourceBytes: input.length),
          );
        } else if (fixture['operation'] == 'truncate') {
          try {
            final recovered = engine.inspect(
              input,
              maxSourceBytes: input.length,
            );
            stdout.writeln(
              'Truncated source recovered with ${recovered.pageCount} pages.',
            );
          } on NativeInspectionException catch (error) {
            if (error.status != 1) rethrow;
            stdout.writeln('Truncated source rejected as malformed.');
          }
        } else {
          final result = engine.inspect(input, maxSourceBytes: input.length);
          if (result.pageCount !=
              (fixture['sourcePageIndexes'] as List<dynamic>).length) {
            throw StateError(
              'Unexpected derived fixture page count: ${fixture['id']}',
            );
          }
        }
      }
    }
  } finally {
    engine.dispose();
    engine.dispose();
  }
  try {
    engine.inspect(blankPdfFixture(), maxSourceBytes: 4096);
  } on StateError {
    return;
  }
  throw StateError('A disposed engine accepted a call.');
}
