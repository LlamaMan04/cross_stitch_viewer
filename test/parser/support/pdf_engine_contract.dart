import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/parser/interfaces/pdf_engine.dart';
import 'package:stitch_scope/parser/models/parser_options.dart';
import 'package:stitch_scope/parser/models/parser_progress.dart';

/// Supplies a fresh adapter and releases any resources after each test.
class PdfEngineContractAdapter {
  /// Creates an adapter registration with an optional asynchronous cleanup.
  const PdfEngineContractAdapter(this.engine, {this.dispose});

  /// Adapter being evaluated.
  final PdfEngine engine;

  /// Releases resources owned by the registration, if necessary.
  final Future<void> Function()? dispose;
}

/// Runs common checks against a factory backed by the shared blank-page PDF.
///
/// Register this suite from an adapter's own test entry point. The factory is
/// called once per test, and may capture fixture-specific setup information.
void pdfEngineContractTests({
  required String name,
  required Future<PdfEngineContractAdapter> Function() create,
  required Uint8List Function() source,
}) {
  group('PDF engine contract: $name', () {
    // Use generous, deterministic limits for the small synthetic fixture.
    final limits = ParserResourceLimits(
      sourceBytes: 1024 * 1024,
      pages: 10,
      decompressedBytes: 1024 * 1024,
      objects: 1000,
      nestingDepth: 100,
      imageDimension: 1024,
      imagePixels: 1024 * 1024,
      renderDpi: 144,
      crops: 10,
      stageTime: const Duration(seconds: 30),
      jobTime: const Duration(minutes: 1),
      stageMemoryBytes: 64 * 1024 * 1024,
      totalMemoryBytes: 128 * 1024 * 1024,
    );

    late PdfEngineContractAdapter adapter;
    setUp(() async => adapter = await create());
    tearDown(() async => await adapter.dispose?.call());

    test('reports engine identity and immutable capabilities', () {
      expect(adapter.engine.version.trim(), isNotEmpty);
      final features = adapter.engine.capabilities.features;
      expect(() => features.clear(), throwsUnsupportedError);
    });

    test('inspects the known unencrypted single-page source', () async {
      final result = await adapter.engine.inspect(
        source(),
        limits,
        CancellationToken(),
      );
      expect(result.pageCount, 1);
      expect(result.isEncrypted, isFalse);
    });

    test('extracts page zero in unrotated point coordinates', () async {
      final page = await adapter.engine.extractPage(
        source(),
        0,
        limits,
        CancellationToken(),
      );
      expect(page.pageIndex, 0);
      expect(page.rotationDegrees, 0);
      expect(page.bounds.left, closeTo(0, 0.01));
      expect(page.bounds.top, closeTo(0, 0.01));
      expect(page.bounds.right, closeTo(100, 0.01));
      expect(page.bounds.bottom, closeTo(100, 0.01));
      expect(page.textSpans, isEmpty);
    });

    test('renders a bounded white crop with its page transform', () async {
      final image = await adapter.engine.renderRegion(
        source(),
        0,
        PageRect(10, 20, 11, 21),
        72,
        limits,
        CancellationToken(),
      );
      expect(image.width, 1);
      expect(image.height, 1);
      expect(image.pixels, [255, 255, 255, 255]);
      final t = image.pageToImage;
      expect(t.a * 10 + t.c * 20 + t.e, closeTo(0, 0.01));
      expect(t.b * 10 + t.d * 20 + t.f, closeTo(0, 0.01));
      expect(t.a * 11 + t.c * 21 + t.e, closeTo(1, 0.01));
      expect(t.b * 11 + t.d * 21 + t.f, closeTo(1, 0.01));
      final pixels = image.pixels;
      pixels[0] = 0;
      expect(image.pixels[0], 255);
    });

    test('rejects malformed input with a typed error', () async {
      await expectLater(
        adapter.engine.inspect(
          Uint8List.fromList([0, 1, 2, 3]),
          limits,
          CancellationToken(),
        ),
        throwsA(
          isA<PdfEngineException>().having(
            (error) => error.kind,
            'kind',
            PdfEngineFailureKind.malformed,
          ),
        ),
      );
    });

    test('honors cancellation at each operation boundary', () async {
      final token = CancellationToken()..cancel();
      await expectLater(
        adapter.engine.inspect(source(), limits, token),
        throwsA(isA<ParseOperationCancelled>()),
      );
      await expectLater(
        adapter.engine.extractPage(source(), 0, limits, token),
        throwsA(isA<ParseOperationCancelled>()),
      );
      await expectLater(
        adapter.engine.renderRegion(
          source(),
          0,
          PageRect(10, 20, 11, 21),
          72,
          limits,
          token,
        ),
        throwsA(isA<ParseOperationCancelled>()),
      );
    });
  });
}
