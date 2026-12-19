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
engine and review builder. The production adapter supports inspection and
bounded text, path, nested-form and image-metadata extraction on Windows and
Linux through the disposable worker. Region rendering remains unavailable.
Other platforms retain inspection through the isolate fallback and report page
extraction as omitted. `pdfium_flutter` 0.4.4 is pinned and its native library
has passed a Windows x64 loading smoke test. Fake engines support the parser
tests.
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

## Phase 1: pin and validate the dependency — completed for current scope

Status and available evidence are recorded in this section. A separate phase 1
validation record is not currently checked into the repository; the evidence
below is the status summary available here.
Dependency resolution, a Windows x64 native loading smoke test, a Windows x64
release build and an Android release APK build passed on the recorded host.
This completes phase 1 for the current project plan. Broader platform, security,
licensing and reproducibility validation is deferred and is not a blocker for
starting phase 2.

Completed in the current scope:

- Pin `pdfium_flutter` 0.4.4 and resolve `pdfium_dart` 0.4.4 with Dart 3.14 /
  Flutter 3.50 in the lockfile.
- Verify native loading on Windows x64 and complete Windows x64 and Android
  release builds on the recorded host.
- Record the available dependency and artifact evidence, including known gaps,
  in the validation document.

Deferred outside the current project plan:

- Complete clean-host builds and native loading checks for every intended
  platform and architecture; validate toolchains, OS minimums, Apple packaging,
  network requirements and CI caching; maintain a checked-in support matrix and
  binary-size measurements.
- Verify native artifact versions, origins, hashes, build flags, transitive
  dependencies and licenses for every target.
- Inspect active-content behavior and entry points, and establish update,
  vulnerability response, license-notice, artifact-pinning and reproducible or
  offline-build procedures.

These deferred checks remain documented follow-up work, not phase 1 exit
criteria for the current plan. Phases 2 and 3 are implemented for Windows and
Linux inspection and extraction; their remaining host validation and
other-platform process boundaries are deferred below.
Web is out of scope.

## Phase 2: runtime, sessions and failure boundary

PDFium initialization is process-owned: participating consumers use the package
gate and keep the library initialized until process termination. Disposing a
worker closes its request resources and isolate without calling
`FPDF_DestroyLibrary`; the package's initialization claim cannot be reset.
Explicit library destruction requires a shared native lifecycle coordinator.

Completed work in the current implementation:

- `PdfiumRuntime` owns a dedicated worker isolate and serializes requests with
  one bounded in-flight slot. Requests carry monotonically increasing IDs and
  copied source bytes; native pointers remain inside the worker.
- The worker participates in `PdfiumProcessGate`, initializes PDFium once per
  process claim, and closes each loaded document and native input buffer before
  replying. Runtime disposal waits for active work and stops the isolate without
  destroying the process-owned library.
- Shared-gate coordination is verified for the pinned `pdfium_dart` 0.4.4:
  its gate uses native process-wide state, and its package test confirms that
  an initialization claim is shared across isolates. The production runtime is
  the only production PDFium consumer currently found in this repository. Any
  future PDFium consumer, including another engine or isolate, must enable and
  acquire this same gate around native calls and initialization; direct native
  calls outside the gate are not coordinated. The standalone dependency smoke
  test currently initializes and destroys PDFium directly and is only safe when
  run without concurrent PDFium consumers.
- `PdfiumEngine.inspect` enforces source-byte and page-count limits. PDFium's
  security handler revision identifies protected sources, including those that
  open with an empty password. Stable redacted failure categories cover malformed,
  encrypted, resource-limit and worker failures.
- Runtime tests cover repeated worker lifecycles, failed opens, subsequent
  successful opens, and calls after disposal. Native inspection tests cover
  source limits, malformed input and encryption.

Phase 2 status: complete for the current inspection implementation on Windows
and Linux, with the limitations and follow-up work below explicitly deferred.
The current app must report process crash containment and hard interruption as
unavailable on platforms that use the isolate fallback. The process boundary
is implemented for Windows and Linux inspection, but the evidence is not yet
complete enough to claim release-ready containment on every target.

The following requirements are implemented for the current scope:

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
   blocking call. Implement the worker process described below; report crash
   containment and hard timeouts as unavailable on each target until verified.
5. Translate PDFium errors immediately into stable `PdfEngineFailureKind`
   values; never include file paths, source bytes, extracted text, passwords or
   native messages in reports. Distinguish load failure from worker failure.

Current-scope exit: deterministic disposal and typed failures on success,
cancellation and failure paths for implemented inspection paths; no unverified
claim of crash containment or hard timeouts.

### Worker process implementation

The existing isolate remains the fallback where a process worker is not
implemented. A native crash in it can terminate the application. Windows and
Linux inspection use a separate process per request; other platform process
implementations are future work. A worker crash fails the active request and a
subsequent request starts a fresh worker on the implemented process targets.

```text
Flutter app -> PdfEngine adapter -> worker client -- IPC --> worker process
                                                            -> PDFium
```

Current Windows status: inspection starts a fresh `pdfium_worker.exe` for each
request. CMake installs it next to the application and the pinned native asset
`pdfium.dll`; the helper loads that DLL by its own absolute executable path,
using only its directory and Windows system directories for dependencies. The
helper is the sole PDFium consumer in its process and closes its document and
library before normal exit. Linux also starts a fresh `pdfium_worker` for each
inspection; CMake installs it beside the app and it loads the pinned
`lib/libpdfium.so` relative to its own executable. Other platforms retain the
existing isolate and its process gate, with the weaker failure boundary
described above. An Ubuntu smoke test compiled the helper and exercised valid,
malformed and oversized requests against the hash-verified pinned x64 library
from a different working directory. Linux Flutter packaging and clean-host
behavior still require release-build verification, including the library's
transitive dependencies.

The Windows and Linux helpers use protocol version 3 for inspection and page
extraction. Version 3 requires the encryption check, so older helpers fail the
handshake. Frames use 32-bit little-endian lengths. The worker announces its
version and source ceiling; requests carry an ID, operation, source limit and
bytes, with page index and traversal/result limits for extraction. Responses
carry the ID, typed result, and a bounded payload. Both ends validate sizes and
values and cap input at 256 MiB and extraction evidence at 16 MiB. Larger
evidence returns a typed resource-limit failure. On Windows and Linux the
parent can terminate the worker during an active native call. A local
Windows release build and fixture tests exercise the packaged files; verification
on a clean host remains outstanding. Windows and Linux fixture tests require a
release build first (`flutter build windows` or `flutter build linux`).

The parent monitors process exit and validates responses, maps process and pipe
failures to redacted worker failures, and closes and reaps each worker before
completing the request. Failed jobs are not retried; a later request starts a
fresh worker. Startup, operation and per-worker job timers and cancellation stop
the worker after a bounded grace period. The inspection adapter passes its stage
and job budgets to the worker. Its job clock covers this inspection process;
it does not measure time spent in other stages of a larger import. The isolate
fallback retains cooperative cancellation and cannot interrupt native calls.

The controllable helper is compiled separately by the focused process test.
It exercises abnormal startup, a native abort, blocked startup and operation,
cancellation, partial and invalid replies, oversized output, cleanup and a
subsequent successful request. On Windows, the focused process and real PDFium
fixture tests passed against a locally rebuilt release bundle. This is local
evidence, not clean-host validation. In Ubuntu WSL the Linux helper was compiled
with the previously downloaded PDFium library and passed valid and malformed
fixture protocol checks from a different working directory. Linux release
packaging, Linux execution of the Dart failure harness and clean-host checks
remain outstanding; this Ubuntu installation has no Linux Dart SDK.

Deferred Phase 2 follow-up work:

- Verify the Windows packaged helper and dependencies on a clean host.
- Build and verify Linux Flutter release packaging, run the Linux Dart process
  failure harness and real PDFium fixture tests, and check clean-host behavior
  including transitive library dependencies.
- Implement and verify a macOS worker, including signing and sandbox behavior.
- Investigate a separate-process Android service and establish a supported
  process boundary and distribution path for iOS. Until then, these platforms
  use the isolate fallback and must report its weaker failure boundary.
- Measure repeated source transfer/open costs in the import workflow. Keep the
  per-operation open/close ownership model unless measurements justify a
  job-scoped session design.

These items are follow-up work and do not block starting Phase 3. Do not claim
release-ready worker containment on a target until its packaged worker passes
the crash, blocked-operation, cancellation, cleanup and recovery checks there.

On the local Windows release build, five runs of
`python tools/pdf_engine_eval/benchmark_windows_worker.py` gave median startup,
transfer and total times of 9.32, 0.05 and 14.91 ms for the 697-byte fixture,
with 7.63 MiB sampled peak worker working set. Padding that fixture to 10 MiB
gave 8.32, 3.81 and 42.30 ms, with 18.24 MiB sampled peak worker working set.
Transfer time measures the parent writing the request; total includes startup
and PDFium inspection. Memory is sampled at 1 ms and excludes the parent, so
short-lived peaks and total application memory may be higher. These figures are
local observations, not performance guarantees or a basis for worker reuse.

1. Introduce a worker client behind `PdfiumEngine`, preserving the `PdfEngine`
   contract. Inspection and bounded evidence extraction use the versioned
   protocol; region rendering remains future work. The worker owns all PDFium
   initialization, documents, buffers and pointers.
   Keep the existing process gate rules for any PDFium consumers within each
   process. Close normal job resources before worker exit.
2. Build a small Windows helper executable and include it in the release
   package. Establish how it loads the pinned PDFium binary and its dependencies
   independently of the Flutter plugin; verify the packaged artifact on a
   clean host. The helper must not depend on the current working directory or
   an untrusted executable search path.
3. Define a versioned, length-prefixed protocol over standard input and output,
   with a startup handshake, request IDs, operation names, resource limits and
   typed responses. Reserve stdout for protocol messages. Send PDF bytes through
   IPC, not command-line arguments; validate lengths and values on both ends
   before allocation, and bound requests and responses. Design explicit limits
   or a separate transfer mechanism for large extracted evidence and images.
   Never send native pointers or include source content in logs or diagnostics.
4. Have the parent monitor responses and process exit. Translate startup
   failures, unexpected exit, broken pipes, malformed messages and protocol
   mismatches into redacted worker failures. Complete the active request once,
   close pipes and reap the process on every path. Do not repeatedly retry the
   same source after a crash; permit a fresh worker for a subsequent import.
5. Enforce startup, operation and job deadlines in the parent. On cancellation
   or timeout, request graceful shutdown when feasible, then terminate the
   worker after a bounded grace period and wait for exit. Account for races
   among response, cancellation and exit, and clean up any temporary resources.
   Operating system scheduling and termination behavior remain platform limits.
6. Use a controllable test helper to simulate crashes, hangs, partial or invalid
   messages, oversized responses and startup failures. Verify failure reporting,
   cleanup, responsiveness and a successful subsequent job. Exercise real
   PDFium and packaged release builds with normal and malformed fixtures, and
   measure worker startup, transfer costs and peak memory before considering a
   longer-lived worker. Run deliberate native crash tests in a separate harness.
7. Extend the same contract to Linux and macOS after validating helper
   packaging, signing and sandbox requirements. On Android, investigate a bound
   service in a separate process, platform IPC, service death and lifecycle
   handling. On iOS, establish a supported process boundary and distribution
   path before claiming containment. Record the implementation and verification
   status per platform; do not imply the desktop helper works on mobile.

The process boundary is intended to contain worker crashes and permit termination
of stuck work. It is not by itself a security sandbox or a guarantee against
system-wide memory exhaustion. Process isolation does not complete extraction
or the import pipeline.

Worker process exit criteria: a packaged worker passes the failure and recovery
tests on each target that claims containment, including a native crash and a
blocked operation; unverified targets explicitly report those capabilities as
unavailable.

## Phase 3: inspection and policy

Status: complete for inspection and extraction policy. The Windows fixture
tests exercise a locally built release worker; other-platform packaging and
clean-host validation remain subject to the Phase 2 follow-up work.

1. Check source-byte ceiling before native allocation, then open from bytes.
   Obtain page count and reject excessive counts before page traversal. Validate
   page indexes. Test malformed, empty, truncated and oversized input.
2. Reject encrypted sources, including files that can be opened without a
   password. The runtime checks `FPDF_GetSecurityHandlerRevision` after opening
   and rejects a protected source; a password error is also rejected. Unknown
   findings remain representable and the coordinator rejects them.
3. Define stable capability keys and document their meanings and granularity.
   Mark source bytes, pages, adapter traversal counts and raster budgets as
   supported only where enforced; report internal decompression, native memory,
   nesting and interruptibility as omitted or unknown unless independently
   enforced. Identify adapter version and actual pinned engine build in reports;
   do not invent an engine version when it cannot be determined.

Exit: inspection and policy tests cover all encryption states and resource
failure categories, without exposing sensitive source data.

The source and page ceilings are enforced before adapter page traversal, and
the worker rejects password-protected and empty-password encrypted fixtures.
Tests cover encrypted, unencrypted and unknown coordinator findings, source and
page limits, empty, malformed and truncated sources, and worker deadlines and
failures. Extraction validates page indexes and applies bounded traversal and
evidence budgets in Phase 4. Region raster budgets are implemented with Phase
5 rendering. Native resource consumption is not bounded by these checks.
The stable capability keys, their scope and current findings are documented in
[`pdfium_capabilities.md`](pdfium_capabilities.md). Reports identify the
adapter and pinned Dart package and explicitly leave the native build unknown.

## Phase 4: extraction and coordinates

Status: implemented for bounded Windows/Linux page evidence extraction. The
coordinate contract, extraction mappers, worker protocol and synthetic fixture
tests below are in place. Generated CC0 fixtures verify text, vectors, cubic
curves, nested forms, image metadata, crop/media offsets and rotations. Seven
user-supplied local patterns pass repeatability checks on their first two pages;
their hashes, rights limitations and coverage are in
[`parser_fixture_corpus.md`](parser_fixture_corpus.md). Linux
release packaging and Dart integration execution also remain unverified under
the Phase 2 host-validation follow-up. Rendering is Phase 5 and is not yet
implemented; non-desktop platforms report extraction as omitted.

1. Specify unrotated page coordinates, media/crop box origins, rotation, and
   handling of clipped or out-of-page evidence. Implement one tested conversion
   layer for PDF user space, object matrices, nested forms and rendered pixels.
   Verify non-zero box origins and all four rotations with known landmarks.
2. Extract text and character bounds with Unicode, descriptive font face and
   flags, and transforms where the binding exposes them. Original glyph codes
   and stable font identity are not exposed by the pinned binding, so they
   remain absent and are reported as omissions. Do not equate Unicode code
   points with original glyph codes. Preserve unknown mappings and record
   incomplete evidence rather than inventing symbols.
3. Walk page objects and nested forms with explicit depth, object-count and
   result-size budgets. Map move, line, curve and close commands and paint
   operations where available. Apply composed transforms, account for clipping
   where reliably available, and report unsupported constructs rather than
   silently presenting incomplete paths as complete. Clipping state is not
   exposed by the current binding and is explicitly omitted. Protect against
   cycles.
4. Inventory image bounds, pixel dimensions, color space and transform where
   available, without decoding full images merely for metadata. Enforce image
   and evidence limits where measurable; declare gaps in capabilities.
5. Copy native values into immutable `ExtractedPdfPage` records before freeing
   native buffers. Define page-level omission reporting if a global capability
   cannot describe mixed support accurately; extend contracts and tests as
   needed. Never equate omitted evidence with confirmed absence.

Exit: synthetic text, path, curve, form and image fixtures have independently
known expected geometry and pass. The local real-pattern corpus yields repeatable
evidence on the sampled pages; broader coverage and redistribution rights remain
open.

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
5. Update `docs/parser_plan.md` and this plan's phase 1 status summary with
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
- Exact binary flags, broader encryption fixture coverage,
  page-level omissions, mobile process isolation and all-target CI are explicit
  implementation gates, not assumed solved by choosing the plugin.
