import 'dart:typed_data';

import '../../parser/interfaces/pdf_engine.dart';
import '../../parser/models/parse_result.dart';
import '../../parser/models/parser_options.dart';
import '../../parser/models/parser_progress.dart';
import 'pdfium_runtime.dart';

/// PDFium inspection adapter; extraction and rendering are not yet available.
class PdfiumEngine implements PdfEngine {
  /// Creates an adapter using an application-owned runtime.
  PdfiumEngine(this.runtime);

  /// Runtime that owns the worker and must be closed by its owner.
  final PdfiumRuntime runtime;

  @override
  String get version =>
      'pdfium-adapter-1; pdfium_flutter-0.4.4; native build unknown';

  @override
  CapabilityReport get capabilities => CapabilityReport({
    PdfCapability.sourceBytes: CapabilitySupport.supported,
    PdfCapability.pageCountLimit: CapabilitySupport.supported,
    PdfCapability.encryptionDetection: CapabilitySupport.supported,
    PdfCapability.traversalCounts: CapabilitySupport.omitted,
    PdfCapability.rasterBudgets: CapabilitySupport.omitted,
    PdfCapability.decompression: CapabilitySupport.unknown,
    PdfCapability.nativeMemory: CapabilitySupport.unknown,
    PdfCapability.nesting: CapabilitySupport.unknown,
    PdfCapability.interruptibility: CapabilitySupport.unknown,
    'text': CapabilitySupport.omitted,
    'paths': CapabilitySupport.omitted,
    'images': CapabilitySupport.omitted,
    'rendering': CapabilitySupport.omitted,
    'resource-limits': CapabilitySupport.omitted,
  });

  @override
  Future<PdfSourceInspection> inspect(
    Uint8List bytes,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
    if (bytes.length > limits.sourceBytes) {
      throw const PdfEngineException(PdfEngineFailureKind.resourceLimit);
    }
    final count = await runtime.pageCount(
      bytes,
      cancellationToken,
      operationTimeout: limits.stageTime,
      jobTimeout: limits.jobTime,
    );
    if (count > limits.pages) {
      throw const PdfEngineException(PdfEngineFailureKind.resourceLimit);
    }
    // The runtime rejects protected documents, including those opened without a password.
    return PdfSourceInspection(pageCount: count, isEncrypted: false);
  }

  @override
  Future<ExtractedPdfPage> extractPage(
    Uint8List bytes,
    int pageIndex,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
    throw const PdfEngineException(PdfEngineFailureKind.unsupported);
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
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
    throw const PdfEngineException(PdfEngineFailureKind.unsupported);
  }
}
