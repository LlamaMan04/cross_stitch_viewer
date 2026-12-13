/// Caller-controlled limits and policy for one parsing job.
class ParserOptions {
  /// Creates validated options without choosing application-wide ceilings.
  ParserOptions({
    required this.maxSourceBytes,
    required this.maxPages,
    required this.maxRenderDpi,
    required this.maxImagePixels,
    required this.timeout,
    required this.stageMemoryBytes,
    required this.enableOcr,
    required Set<String> ocrLocales,
    required this.reviewConfidenceThreshold,
    required this.featureProfileVersion,
    required this.parserVersion,
    this.testEngineId,
  }) : ocrLocales = Set.unmodifiable(ocrLocales) {
    if (maxSourceBytes <= 0 ||
        maxPages <= 0 ||
        maxRenderDpi <= 0 ||
        maxImagePixels <= 0 ||
        stageMemoryBytes <= 0 ||
        timeout <= Duration.zero) {
      throw ArgumentError('Parser limits and timeout must be positive.');
    }
    if (!reviewConfidenceThreshold.isFinite ||
        reviewConfidenceThreshold < 0 ||
        reviewConfidenceThreshold > 1) {
      throw ArgumentError.value(
        reviewConfidenceThreshold,
        'reviewConfidenceThreshold',
      );
    }
    if (featureProfileVersion.trim().isEmpty ||
        parserVersion.trim().isEmpty ||
        (testEngineId != null && testEngineId!.trim().isEmpty) ||
        ocrLocales.any((locale) => locale.trim().isEmpty) ||
        (enableOcr && ocrLocales.isEmpty)) {
      throw ArgumentError(
        'Versions, engine ID and OCR locales must be nonempty.',
      );
    }
  }

  /// Maximum accepted source size in bytes.
  final int maxSourceBytes;

  /// Maximum accepted page count.
  final int maxPages;

  /// Maximum rendering resolution in dots per inch.
  final int maxRenderDpi;

  /// Maximum pixels in a rendered image.
  final int maxImagePixels;

  /// Maximum duration of the job.
  final Duration timeout;

  /// Memory budget for a processing stage in bytes.
  final int stageMemoryBytes;

  /// Whether OCR may be used.
  final bool enableOcr;

  /// Supported OCR locale identifiers.
  final Set<String> ocrLocales;

  /// Scores below this value require review.
  final double reviewConfidenceThreshold;

  /// Version of the supported PDF feature profile.
  final String featureProfileVersion;

  /// Version of the parser producing results.
  final String parserVersion;

  /// Optional engine selection for tests; production callers must omit it.
  final String? testEngineId;
}
