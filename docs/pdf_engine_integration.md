# PDF engine evaluation integration

This is an evaluation design; no production engine has been selected. The
local checkouts and evaluation builds under `third_party/pdf_engines/` are
ignored by Git and are not linked into the application.

| Engine | Source | Evaluation pin |
| --- | --- | --- |
| PDFium | https://pdfium.googlesource.com/pdfium | chromium/8217, commit `5eeb6e4bd09f3bc1823edf9e27b3ef61bfb31025` |
| MuPDF | https://github.com/ArtifexSoftware/mupdf | 1.28.7, commit `7f219ad862f17bb33eb1f4f716a8c03c1b588d9e` |
| Poppler | https://gitlab.freedesktop.org/poppler/poppler | poppler-26.12.0, commit `68d8cab99a4445b8064c406fef16457b79f1e4ff` |

PDFium uses Chromium branch snapshots rather than a conventional stable release.
These source checkouts alone do not include all build dependencies: PDFium needs
its depot_tools/gclient dependency checkout, MuPDF needs its pinned submodules,
and Poppler requires its configured native dependencies and encoding data.
Pin those dependencies and the toolchain before claiming reproducible builds.
Review engine and dependency licenses before distributing binaries. MuPDF and
Poppler have copyleft licensing implications.

## Windows dependency preparation

The MuPDF checkout's Git submodules specify exact dependency commits. Restore
them with `git -C third_party/pdf_engines/mupdf submodule update --init
--recursive`; check `git submodule status --recursive` for missing or mismatched
commits. These dependencies include optional components and do not establish
which components a future safe build will enable.
For an initial Windows x64 build, the upstream `platform/win32/mupdf.sln`
contains the `libmupdf` target. Its projects default to toolset v142; the local
evaluation invokes MSBuild with `Configuration=Release`, `Platform=x64`, and
`PlatformToolset=v145`. This build is only a toolchain spike and has not yet
been assessed for active content or production packaging.
The target built successfully with MSBuild 18.12.2 and produced
`platform/win32/x64/Release/libmupdf.lib` on the initial machine.

The local depot_tools checkout is pinned at
`1e874b87c5d3955126b385edd27803d4215c3479`. PDFium uses a
gclient-managed dependency sync and its Chromium toolchain; its `DEPS` file
pins source dependencies.
Disable depot_tools auto-update (`DEPOT_TOOLS_UPDATE=0`) when using the pinned
checkout. In `third_party/pdf_engines`, initialize with `depot_tools/gclient
config --unmanaged https://pdfium.googlesource.com/pdfium.git`, then run
`depot_tools/gclient sync --nohooks --revision pdfium@5eeb6e4bd09f3bc1823edf9e27b3ef61bfb31025`.
The sync downloads many repositories. On Windows set Git's `core.longpaths`
for the sync to avoid incomplete checkouts. Run `gclient runhooks` afterwards
with `DEPOT_TOOLS_WIN_TOOLCHAIN=0` to use local Visual Studio. On this machine
the sync and hooks completed; GN generation requires Windows SDK
10.0.28000.0, which was installed for this evaluation. The source path also contains
spaces that the depot_tools GN batch wrapper cannot handle, so use a
space-free workspace mapping for this evaluation. GN generation succeeded with
`enable_rust=true`, `pdf_enable_v8=false`, `pdf_enable_xfa=false`, and
`is_component_build=true`; the Windows x64 `pdfium` target built successfully.

The local vcpkg checkout is pinned at
`912a0edc0f3735364dbb855ee0eb6b69418fdf5f`; the same baseline is recorded in
`tools/pdf_engine_eval/vcpkg.json`. Bootstrap it with
`third_party/pdf_engines/vcpkg/bootstrap-vcpkg.bat -disableMetrics`, then run
`third_party/pdf_engines/vcpkg/vcpkg.exe install --x-manifest-root=tools/pdf_engine_eval --x-install-root=third_party/pdf_engines/vcpkg_installed --triplet=x64-windows`.
This prepares candidate Poppler dependencies, not a validated Poppler build;
the eventual CMake configuration and its enabled features must be documented
and tested. vcpkg downloads additional versioned tools and uses its normal
binary cache unless configured otherwise.

On the initial Windows machine, CMake 3.29.2, Ninja 1.12.0 and Visual Studio
2026 with the x64 C++ tools were detected. vcpkg selected MSVC 14.52.37025 and
downloaded its own CMake 4.4.5. These observations are not a portable toolchain
lock; record the Windows SDK and full tool versions for each reproducible build.
Poppler and its C++ frontend built on Windows x64 with CMake 4.5.1 and Visual
Studio 2026 after installing `libiconv` through a space-free workspace mapping.
The pinned Poppler source required the local `poppler-msvc-compat.patch` to
move two constructors out of the header for MSVC. The evaluation configuration
omits Brotli, Cairo, curl, GPG, NSS, TIFF, Qt and GLib; its capability results
must reflect these omissions. The patch is an evaluation change requiring
independent review before production use.

## Boundary

The reusable `pdfEngineContractTests` suite in
`test/parser/support/pdf_engine_contract.dart` accepts an adapter factory and
optional asynchronous cleanup. Register it from an adapter test using
`blankPdfFixture` in `test/parser/support/blank_pdf_fixture.dart`; the fake
registration provides an example. The generated fixture is an original blank
100-point page. The suite checks inspection, page bounds, a white 72-DPI crop,
its transform, typed malformed-input errors, and cancellation. It currently
does not measure native leaks, hostile input handling, or extraction fidelity
on realistic patterns; those require additional native fixtures and tooling.

Implement one small C ABI shim per engine, exposing document open/close, page
inspection, extraction and bounded rendering. Dart FFI owns opaque handles;
each native allocation has a matching release function, and handles are closed
in `finally` blocks. Native buffers are copied into Dart-owned immutable evidence
before release. Disable JavaScript, XFA, actions and external resource access;
verify the actual build and entry points rather than relying on defaults.

`tools/pdf_engine_eval/native` contains an initial shared inspection ABI and
engine-specific shims. MuPDF, Poppler and PDFium DLLs have passed an inspection smoke
check. ABI version 2 defines owned page and raster transfer records with Dart
copying and release support. All three expose bounded text and straight path
evidence for a restricted unrotated-page profile. Poppler's path implementation
uses the pinned unstable internal API. All three return
`unsupported` for rendering. The ABI
does not yet implement cancellation, native processing budgets, coordinate
normalization, or a complete capability report. It is not a production or
parser adapter boundary.

Run orchestration in a background isolate. Evaluate a dedicated worker process
on desktop for crash containment and hard timeout termination. Mobile process
availability and lifecycle restrictions require platform-specific investigation;
until proven, report native crash containment and interruption as unavailable.
An isolate is not a native crash boundary. Check budgets before allocating
rasters and at operation boundaries; explicitly report limits that cannot be
enforced inside each engine.

Page evidence uses unrotated points with x increasing right and y down; adapter
normalization must account for source boxes and rotation. Rendered regions use
tightly packed top-to-bottom RGBA8 sRGB pixels and an explicit page-to-image
transform. Unsupported evidence must be reported in capabilities rather than
represented as a confirmed absence. Text and image evidence is transient and
must not be placed in redacted reports.

## FFI inspection results — 2026-12-14

These are observations from the pinned local Windows x64 builds, not an engine
selection or a measure of full pattern-parsing accuracy. Each DLL was exercised
in a separate Dart process with ABI version 2 using
`tools/pdf_engine_eval/native/native_inspection_runner.dart` and the local derived
pattern manifest. The runner checks the ABI and structure sizes, initializes
the engine, opens the input under a source-byte limit, reads the page count and
page 0 bounds, and closes the document. It also checks invalid input, an invalid
page index, reopening after failure, disposal, restricted text and path
extraction, and the unsupported rendering response. Each DLL reported
capability mask `15`: inspection, raw page bounds, text, and paths. See
`tools/pdf_engine_eval/native/README.md` for the DLL and dependency variables.
The complete `flutter test test/parser` run passed 33 tests with all three DLLs
and the local derived manifest configured; `flutter analyze lib/parser
test/parser` reported no issues.

| Check | MuPDF | Poppler | PDFium |
| --- | --- | --- | --- |
| ABI version and structure sizes | Pass | Pass | Pass |
| Blank and vector fixtures: page count and 100-by-100 bounds | Pass | Pass | Pass |
| Rotated crop fixture: raw page bounds | `(0, 0, 90, 180)` | `(10, 20, 190, 110)` | `(0, 0, 90, 180)` |
| Invalid signature and page index | Rejected | Rejected | Rejected |
| Synthetic truncated page tree | Rejected | Rejected | Rejected |
| Encrypted pattern derivative | Rejected as encrypted | Rejected as encrypted | Rejected as encrypted |
| Five valid pattern derivatives: expected page counts | Pass | Pass | Pass |
| Truncated pattern derivative | Recovered, 4 pages | Recovered, 4 pages | Recovered, 4 pages |
| Synthetic `A` symbol and expected placement | Pass | Pass | Pass |
| Six straight paths and sampled line coordinates | Pass | Pass | Pass |
| Transformed straight line coordinates | Pass | Pass | Pass |
| Curved path and shading fixtures | Unsupported | Unsupported | Unsupported |
| Rotated page extraction | Unsupported | Unsupported | Unsupported |
| Result-byte ceiling on page and path evidence | Pass | Pass | Pass |
| Bounded rendering | Unsupported | Unsupported | Unsupported |

The rotated fixture has a raw PDF crop box of `[10, 20, 190, 110]` and a
90-degree rotation. Its results demonstrate different raw coordinate
conventions; the runner accepts either orientation of the crop extent and does
not verify normalized coordinates or render alignment. The five valid pattern
derivatives cover rotation, reverse page order, cropping, a duplicated page,
and a missing page. The inspection checks compare only total page counts and
page 0 bounds where used; they do not verify page order, joins, all page bounds,
or pattern content. The damaged pattern's four-page recovery does not prove its
content is intact or safe to import. The source byte ceiling is checked before
the native open call and does not demonstrate native decompression or memory
limits.

**MuPDF:** the Windows library and shim build and pass these narrow checks. Its
displayed rotated extent agrees with PDFium on this fixture. It returns
character boxes for the synthetic symbol; broader text, vector and raster
quality remain unmeasured. Optional components and final packaging remain to be
assessed.

**Poppler:** the Windows library and C++ inspection shim build with the local
MSVC compatibility patch and pass this narrow check. Its crop-box result
preserves source offsets and differs from the two rotated extents above. The
evaluation build omits several optional features listed earlier. It returns
word boxes for the synthetic symbol; broader text, vector and raster quality
remain unmeasured.

**PDFium:** the Windows library and inspection shim build with JavaScript and
XFA disabled and pass this narrow check. Its displayed rotated extent agrees
with MuPDF on this fixture. It returns character boxes for the synthetic symbol;
broader text, vector and raster quality remain unmeasured.

The symbol assertion checks one `A` within a broad location range, rather than
requiring identical glyph boxes. The grid assertion checks six move-and-line
paths and the first line's coordinates, plus a separate transformed line. The
result-byte checks do not establish an engine-wide memory ceiling. Rotated,
curved and shaded cases are expected unsupported outcomes, not successful
extractions. PDFium also rejects nested forms in this slice; Poppler uses its
pinned internal graphics API. Pattern derivatives were inspected only, not
extracted. Effective path clipping and image metadata remain unestablished.

No timing, peak memory, binary-size comparison, encryption coverage beyond this
one case, native leak measurements, crash containment, or target-platform
comparison was collected. The `PdfEngine` shared contract still runs only on a
fake engine. Do not use these inspection results to rank the candidates or
infer stitch, legend, or splice accuracy.

## Build matrix

First build and exercise each shim on Windows x64, then repeat on Linux, macOS,
Android and iOS using their supported toolchains and architectures. Record the
exact compiler, SDK, dependency revisions, flags, binary size and capabilities
for every target. Disable PDFium V8 and XFA in its GN configuration; identify
equivalent safe configurations for the other engines. Verify this using active
content fixtures. Do not assume identical capabilities across builds.
