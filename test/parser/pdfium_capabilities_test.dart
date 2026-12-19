import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_engine.dart';
import 'package:stitch_scope/infrastructure/pdf/pdfium_runtime.dart';
import 'package:stitch_scope/parser/models/parse_result.dart';

/// Checks the adapter's redacted, conservative policy declaration.
void main() {
  test('reports independently enforced limits and unknown native controls', () {
    final engine = PdfiumEngine(PdfiumRuntime(maxSourceBytes: 1024));
    final features = engine.capabilities.features;
    final desktopWorker = Platform.isWindows || Platform.isLinux;
    expect(features[PdfCapability.sourceBytes], CapabilitySupport.supported);
    expect(features[PdfCapability.pageCountLimit], CapabilitySupport.supported);
    expect(
      features[PdfCapability.encryptionDetection],
      CapabilitySupport.supported,
    );
    expect(
      features[PdfCapability.traversalCounts],
      desktopWorker ? CapabilitySupport.supported : CapabilitySupport.omitted,
    );
    expect(features[PdfCapability.rasterBudgets], CapabilitySupport.omitted);
    for (final key in [
      PdfCapability.decompression,
      PdfCapability.nativeMemory,
      PdfCapability.nesting,
    ]) {
      expect(features[key], CapabilitySupport.unknown);
    }
    expect(
      features[PdfCapability.interruptibility],
      desktopWorker ? CapabilitySupport.supported : CapabilitySupport.unknown,
    );
    expect(features['glyph-code-mapping'], CapabilitySupport.omitted);
    expect(features['font-identity'], CapabilitySupport.omitted);
    expect(features['clipping-state'], CapabilitySupport.omitted);
    expect(
      features['text'],
      desktopWorker ? CapabilitySupport.supported : CapabilitySupport.omitted,
    );
    expect(
      features['paths'],
      desktopWorker ? CapabilitySupport.supported : CapabilitySupport.omitted,
    );
    expect(
      features['images'],
      desktopWorker ? CapabilitySupport.supported : CapabilitySupport.omitted,
    );
    expect(engine.version, contains('pdfium-adapter-2'));
    expect(engine.version, contains('pdfium_flutter-0.4.4'));
    expect(engine.version, contains('native build unknown'));
    expect(() => features.clear(), throwsUnsupportedError);
  });
}
