/// Application-owned upper bounds for configurable parser resource limits.
///
/// These defaults are policy placeholders, not guarantees that an engine can
/// measure or interrupt every resource. Applications may supply stricter bounds.
class ParserResourceCeilings {
  /// Creates an immutable ceiling policy.
  const ParserResourceCeilings({
    this.sourceBytes = 100 * 1024 * 1024,
    this.pages = 1000,
    this.decompressedBytes = 1024 * 1024 * 1024,
    this.objects = 1000000,
    this.nestingDepth = 1000,
    this.imageDimension = 32768,
    this.imagePixels = 100000000,
    this.renderDpi = 1200,
    this.crops = 100000,
    this.stageTime = const Duration(minutes: 30),
    this.jobTime = const Duration(hours: 2),
    this.stageMemoryBytes = 2 * 1024 * 1024 * 1024,
    this.totalMemoryBytes = 4 * 1024 * 1024 * 1024,
  });

  /// Maximum source bytes.
  final int sourceBytes;

  /// Maximum pages.
  final int pages;

  /// Maximum cumulative decompressed stream bytes.
  final int decompressedBytes;

  /// Maximum PDF objects.
  final int objects;

  /// Maximum PDF object nesting depth.
  final int nestingDepth;

  /// Maximum width or height of an image in pixels.
  final int imageDimension;

  /// Maximum pixels per image.
  final int imagePixels;

  /// Maximum raster resolution.
  final int renderDpi;

  /// Maximum number of crops per job.
  final int crops;

  /// Maximum time per stage.
  final Duration stageTime;

  /// Maximum elapsed job time.
  final Duration jobTime;

  /// Maximum memory budget per stage.
  final int stageMemoryBytes;

  /// Maximum memory budget for the job.
  final int totalMemoryBytes;
}

/// Validated resource budgets passed to each engine operation.
///
/// No engine has been selected, so object, decoded-stream, nesting, image and
/// memory enforcement remains adapter-dependent and must be reported honestly.
/// The coordinator must check source size, pages and crop count, and check time
/// cooperatively. A Dart isolate cannot interrupt a blocking native call or
/// contain a native crash. Hard limits require a suitable engine or boundary.
class ParserResourceLimits {
  /// Creates limits bounded by the application-owned ceiling policy.
  ParserResourceLimits({
    required this.sourceBytes,
    required this.pages,
    required this.decompressedBytes,
    required this.objects,
    required this.nestingDepth,
    required this.imageDimension,
    required this.imagePixels,
    required this.renderDpi,
    required this.crops,
    required this.stageTime,
    required this.jobTime,
    required this.stageMemoryBytes,
    required this.totalMemoryBytes,
    ParserResourceCeilings ceilings = const ParserResourceCeilings(),
  }) {
    // Check every budget at the policy boundary, including invalid ceilings.
    final values = <(int, int)>[
      (sourceBytes, ceilings.sourceBytes),
      (pages, ceilings.pages),
      (decompressedBytes, ceilings.decompressedBytes),
      (objects, ceilings.objects),
      (nestingDepth, ceilings.nestingDepth),
      (imageDimension, ceilings.imageDimension),
      (imagePixels, ceilings.imagePixels),
      (renderDpi, ceilings.renderDpi),
      (crops, ceilings.crops),
      (stageMemoryBytes, ceilings.stageMemoryBytes),
      (totalMemoryBytes, ceilings.totalMemoryBytes),
    ];
    if (values.any((value) => value.$1 <= 0 || value.$1 > value.$2) ||
        stageTime <= Duration.zero ||
        stageTime > ceilings.stageTime ||
        jobTime <= Duration.zero ||
        jobTime > ceilings.jobTime ||
        stageTime > jobTime ||
        stageMemoryBytes > totalMemoryBytes) {
      throw ArgumentError(
        'Parser limits must be positive and within application ceilings.',
      );
    }
  }

  /// Maximum input bytes.
  final int sourceBytes;

  /// Maximum page count.
  final int pages;

  /// Maximum cumulative decompressed stream bytes.
  final int decompressedBytes;

  /// Maximum object count.
  final int objects;

  /// Maximum object nesting depth.
  final int nestingDepth;

  /// Maximum image width or height in pixels.
  final int imageDimension;

  /// Maximum pixels in one image.
  final int imagePixels;

  /// Maximum raster DPI.
  final int renderDpi;

  /// Maximum number of crops per job.
  final int crops;

  /// Maximum elapsed time for a stage.
  final Duration stageTime;

  /// Maximum elapsed time for the job.
  final Duration jobTime;

  /// Maximum stage memory budget.
  final int stageMemoryBytes;

  /// Maximum total job memory budget.
  final int totalMemoryBytes;
}

/// Caller-controlled limits and policy for one parsing job.
class ParserOptions {
  /// Creates validated options within the application ceiling policy.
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
    int maxDecompressedBytes = 1024 * 1024 * 1024,
    int maxObjects = 1000000,
    int maxNestingDepth = 1000,
    int maxImageDimension = 32768,
    int maxCrops = 100000,
    Duration? stageTimeout,
    int totalMemoryBytes = 4 * 1024 * 1024 * 1024,
    ParserResourceCeilings ceilings = const ParserResourceCeilings(),
  }) : ocrLocales = Set.unmodifiable(ocrLocales) {
    limits = ParserResourceLimits(
      sourceBytes: maxSourceBytes,
      pages: maxPages,
      decompressedBytes: maxDecompressedBytes,
      objects: maxObjects,
      nestingDepth: maxNestingDepth,
      imageDimension: maxImageDimension,
      imagePixels: maxImagePixels,
      renderDpi: maxRenderDpi,
      crops: maxCrops,
      stageTime: stageTimeout ?? timeout,
      jobTime: timeout,
      stageMemoryBytes: stageMemoryBytes,
      totalMemoryBytes: totalMemoryBytes,
      ceilings: ceilings,
    );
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

  /// Complete validated resource limits for adapter operations.
  late final ParserResourceLimits limits;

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
