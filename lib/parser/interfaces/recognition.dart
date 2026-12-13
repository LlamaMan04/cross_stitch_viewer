import '../models/parser_options.dart';
import '../models/parser_progress.dart';
import 'pdf_engine.dart';

/// Text recognized within a transient rendered region.
class OcrTextCandidate {
  /// Creates a candidate with a bounded confidence score.
  OcrTextCandidate({required this.text, required this.confidence}) {
    if (!confidence.isFinite || confidence < 0 || confidence > 1) {
      throw ArgumentError.value(confidence, 'confidence');
    }
  }

  /// Recognized source text, retained only as transient evidence.
  final String text;

  /// Recognition confidence between zero and one.
  final double confidence;
}

/// A visual symbol match against a caller-supplied vocabulary.
class VisualSymbolCandidate {
  /// Creates a candidate referring to a vocabulary identifier.
  VisualSymbolCandidate({required this.symbolId, required this.confidence}) {
    if (symbolId.trim().isEmpty ||
        !confidence.isFinite ||
        confidence < 0 ||
        confidence > 1) {
      throw ArgumentError('Invalid visual symbol candidate.');
    }
  }

  /// Identifier from the supplied vocabulary.
  final String symbolId;

  /// Match confidence between zero and one.
  final double confidence;
}

/// OCR adapter operating only on a bounded rendered region.
abstract interface class OcrEngine {
  /// Whether recognition is available in this implementation.
  bool get isAvailable;

  /// Recognizes text, respecting the job limits and cancellation signal.
  Future<List<OcrTextCandidate>> recognize(
    RenderedPdfRegion region,
    Set<String> locales,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  );
}

/// Visual classifier operating against a pattern-specific vocabulary.
abstract interface class VisualSymbolClassifier {
  /// Whether classification is available in this implementation.
  bool get isAvailable;

  /// Ranks symbol identifiers, respecting job limits and cancellation.
  Future<List<VisualSymbolCandidate>> classify(
    RenderedPdfRegion region,
    Set<String> symbolIds,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  );
}

/// OCR placeholder that explicitly reports an unavailable capability.
class DisabledOcrEngine implements OcrEngine {
  /// Creates the disabled adapter.
  const DisabledOcrEngine();
  @override
  bool get isAvailable => false;

  @override
  Future<List<OcrTextCandidate>> recognize(
    RenderedPdfRegion region,
    Set<String> locales,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
    throw UnsupportedError('OCR is unavailable.');
  }
}

/// Symbol-classification placeholder that reports an unavailable capability.
class DisabledVisualSymbolClassifier implements VisualSymbolClassifier {
  /// Creates the disabled classifier.
  const DisabledVisualSymbolClassifier();
  @override
  bool get isAvailable => false;

  @override
  Future<List<VisualSymbolCandidate>> classify(
    RenderedPdfRegion region,
    Set<String> symbolIds,
    ParserResourceLimits limits,
    CancellationToken cancellationToken,
  ) async {
    if (cancellationToken.isCancelled) throw const ParseOperationCancelled();
    throw UnsupportedError('Visual symbol classification is unavailable.');
  }
}
