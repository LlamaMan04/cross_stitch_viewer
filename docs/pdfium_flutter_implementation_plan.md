# PDFium Flutter engine implementation plan

## Decision and scope

Use `pdfium_flutter` as the selected native PDF engine integration, behind the
existing `PdfEngine` boundary. The package supplies PDFium bindings and native
deployment; the application remains responsible for translating PDF evidence,
resource policy, lifecycle, diagnostics, and parser orchestration. This plan
delivers an engine adapter, not stitch recognition, OCR, review UI, or a
complete import pipeline. Keep `PatternDocument` and user progress independent.

Current state: `lib/parser/interfaces/pdf_engine.dart` defines inspection,
page extraction and region rendering; `ParserCoordinator` uses an injected
engine and review builder. `pdfium_flutter` 0.4.4 is pinned and its native
library has passed a Windows x64 loading smoke test, but no production PDFium
adapter is implemented. Fake engines support the parser tests.
The ABI shims in `tools/pdf_engine_eval/native` and their Dart test support are
evaluation code, not a production adapter. Existing Windows evaluation results
describe a separately built PDFium, not the plugin's bundled binary.

## Architecture

```text
Parser facade -> coordinator -> PdfEngine interface
                                  |
                           PDFium adapter
                                  |
                    serialized background worker
                                  |
                  pdfium_flutter / native PDFium
```

Place adapter implementation under `lib/infrastructure/pdf/`, with focused
files for runtime ownership, document operations, geometry, evidence and
rendering. Keep plugin imports out of `lib/domain/` and parser contracts. Inject
the adapter through application composition only when the parser use case is
ready; retain fake engines for ordinary unit tests. Native resources and PDF
content never enter persisted pattern/progress data or redacted reports.

## Phase 1: pin and validate the dependency

Status and evidence: [phase 1 validation](pdfium_phase1_validation.md).
Dependency resolution, a Windows x64 native loading smoke test, a Windows x64
release build and an Android release APK build have passed on the recorded
host. Cross-platform loading, clean builds, and security, licensing and
reproducibility exit gates remain open.

1. The project now requires Dart 3.14 / Flutter 3.50 and resolves the exact
   `pdfium_flutter` 0.4.4 release with `pdfium_dart` 0.4.4 in the lockfile.
   Complete the per-platform inventory of native binary versions, architectures,
   download origins, hashes, build flags and licenses, including transitive
   native dependencies; the validation record distinguishes known details from
   unverified ones.
2. Verify Flutter native-assets support, C toolchain, network access during
   builds, iOS/macOS minimum versions, CocoaPods/SwiftPM, and CI caching. Prove
   clean Android, iOS, Windows, macOS and Linux builds on appropriate hosts;
   include supported architectures in a checked-in matrix. Record binary size.
3. Inspect the actual PDFium build and loading path for V8, XFA, JavaScript,
   actions, forms and external resource access. Configure entry points to avoid
   executing active content. Treat unknown build flags as unverified, not safe.
   Document update, vulnerability response, license notices, artifact pinning
   and reproducible/offline build procedures.

Exit: pinned dependency resolves, each target loads its intended library, and
the matrix distinguishes verified behavior from assumptions. Web is out of scope.

## Phase 2: runtime, sessions and failure boundary

PDFium initialization is process-owned: participating consumers use the package
gate and keep the library initialized until process termination. Disposing a
worker closes its request resources and isolate without calling
`FPDF_DestroyLibrary`; the package's initialization claim cannot be reset.
Explicit library destruction requires a shared native lifecycle coordinator.

1. Define one owner for PDFium initialization, serialization and shutdown.
   Follow the selected package version's process-wide gate requirements and
   avoid simultaneous unsynchronized access from other PDFium consumers. Close
   all pages and documents before shutdown; test repeated lifecycle and errors.
2. Run native operations on a dedicated background isolate. Its protocol uses
   request IDs, bounded messages, typed redacted errors and Dart-owned copies;
   never transfer native pointers across isolates. Cancellation is cooperative
   between operations. Avoid concurrent calls to a single PDFium instance.
3. Resolve the current API's repeated `Uint8List` argument: initially keep the
   public contract and open/close a document per operation for correctness and
   simple ownership. Measure its cost. If material, introduce an explicit
   job-scoped session interface and coordinator lifecycle with `try/finally`;
   do not cache by mutable byte identity or retain sources beyond the job.
   Give the worker ownership of its native input buffer until document close.
4. Check cancellation before and after native calls and inside bounded Dart
   traversal loops. An isolate does not contain a native crash or interrupt a
   blocking call. Evaluate a desktop worker process separately, with explicit
   IPC, timeout, termination and cleanup tests; report those capabilities as
   unavailable until implemented. Investigate mobile lifecycle constraints.
5. Translate PDFium errors immediately into stable `PdfEngineFailureKind`
   values; never include file paths, source bytes, extracted text, passwords or
   native messages in reports. Distinguish load failure from worker failure.

Exit: deterministic disposal and typed failures on success, cancellation and
failure paths; no unverified claim of crash containment or hard timeouts.

## Phase 3: inspection and policy

1. Check source-byte ceiling before native allocation, then open from bytes.
   Obtain page count and reject excessive counts before page traversal. Validate
   page indexes. Test malformed, empty, truncated and oversized input.
2. Resolve encryption explicitly. The release policy rejects encrypted sources,
   including files that can be opened without a password. The current boolean
   `PdfSourceInspection.isEncrypted` cannot represent unknown: establish a
   reliable PDFium detection method for both password-protected and empty-password
   encryption. If unavailable, extend the contract to a tri-state finding and
   fail closed on unknown; update the coordinator, fakes and tests. Do not infer
   unencrypted merely from a successful open or a missing password error.
3. Define stable capability keys and document their meanings and granularity.
   Mark source bytes, pages, adapter traversal counts and raster budgets as
   supported only where enforced; report internal decompression, native memory,
   nesting and interruptibility as omitted or unknown unless independently
   enforced. Identify adapter version and actual pinned engine build in reports;
   do not invent an engine version when it cannot be determined.

Exit: inspection and policy tests cover all encryption states and resource
failure categories, without exposing sensitive source data.

## Phase 4: extraction and coordinates

1. Specify unrotated page coordinates, media/crop box origins, rotation, and
   handling of clipped or out-of-page evidence. Implement one tested conversion
   layer for PDF user space, object matrices, nested forms and rendered pixels.
   Verify non-zero box origins and all four rotations with known landmarks.
2. Extract text and character bounds with Unicode, font identity, original
   glyph codes and transforms only where the binding and engine provide them.
   Do not equate Unicode code points with original glyph codes. Preserve unknown
   mappings and record incomplete evidence rather than inventing symbols.
3. Walk page objects and nested forms with explicit depth, object-count and
   result-size budgets. Map move, line, curve and close commands and paint
   operations where available. Apply composed transforms, account for clipping
   where reliably available, and report unsupported constructs rather than
   silently presenting incomplete paths as complete. Protect against cycles.
4. Inventory image bounds, pixel dimensions, color space and transform where
   available, without decoding full images merely for metadata. Enforce image
   and evidence limits where measurable; declare gaps in capabilities.
5. Copy native values into immutable `ExtractedPdfPage` records before freeing
   native buffers. Define page-level omission reporting if a global capability
   cannot describe mixed support accurately; extend contracts and tests as
   needed. Never equate omitted evidence with confirmed absence.

Exit: synthetic text, path, curve, form and image fixtures have independently
known expected geometry; supported real corpus files yield repeatable evidence.

## Phase 5: region rendering

1. Validate page, finite bounds, DPI and crop policy; specify behavior for
   regions outside the page. Calculate pixel dimensions and allocation sizes
   with overflow-safe arithmetic, rejecting dimension, pixel and memory limits
   before allocating. Include intermediate buffers and defensive copies in the
   budget; preserve the white-background policy used by shared contract tests.
2. Render only the requested region with explicit scale, rotation and clipping.
   Convert PDFium's actual bitmap layout, stride, alpha and channel ordering to
   tightly packed top-down RGBA8. Verify color-management assumptions before
   claiming sRGB. Release bitmap/page/document on every exit path.
3. Return an exact page-to-image affine transform, including crop translation
   and pixel rounding. Validate image corners and landmarks at multiple DPIs,
   non-integral bounds, rotations and non-zero crop-box origins.

Exit: shared blank-page contract passes plus colored, transparent, cropped and
rotated golden fixtures; a crop cannot allocate beyond the enforced budget.

## Phase 6: integration and verification

1. Register the existing `pdfEngineContractTests` for the real adapter, with
   deterministic setup and cleanup. Keep fake-only tests runnable independently
   of native libraries. Add tests for capability honesty, cancellation boundaries,
   repeated opens, concurrent requests, failure cleanup and leak detection.
2. Exercise the existing synthetic and licensed pattern corpus, including the
   encrypted, rotated, cropped, truncated and transformed derivatives. Add
   scanned/image and nested-form fixtures with known expected results. Record
   fixture provenance and avoid logging their contents. PDFium may recover some
   truncated files: assert the policy and observed behavior rather than assuming
   every damaged input fails to open.
3. Run native integration tests and build/package smoke tests on all five
   platforms and intended architectures. Record gaps, native version, hashes,
   flags, rendering fidelity, performance, peak memory and binary size. Test
   untrusted-input crash behavior only within an appropriate isolated harness.
4. Wire the adapter through application composition behind the existing parser
   facade. Do not enable a user-facing import success flow until recognition,
   review and validation are implemented. Preserve the fake engine injection
   and existing domain/persistence separation.
5. Update `docs/parser_plan.md` and `docs/pdfium_phase1_validation.md` with
   integration results; retain earlier comparison results as historical data.
   Remove or retire the experimental PDFium shim only after the plugin adapter
   provides equivalent coverage and its remaining evaluation value is assessed.

Run `flutter pub get`, `dart format .`, `flutter analyze`, focused parser tests,
the full `flutter test` suite, and target builds as relevant. Repository policy
requires elevated permissions for every Flutter and Dart CLI invocation.

## Acceptance criteria and unresolved gates

- The real adapter passes the shared engine contract and the extraction,
  rendering, resource, lifecycle and privacy tests above on every release target.
- Supported and omitted capabilities, build configuration, native versions,
  licensing, worker isolation and unenforceable limits are documented accurately.
- Unsupported or uncertain content produces a typed failure or explicit
  omission; it never silently produces a trusted empty result or invented stitch.
- Engine integration does not by itself imply end-to-end PDF import is complete.
- Exact binary flags, empty-password encryption detection,
  page-level omissions, mobile process isolation and all-target CI are explicit
  implementation gates, not assumed solved by choosing the plugin.
