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
check. This ABI currently exposes initialization, open, page count, raw
engine-reported page bounds, and close only. It does not yet implement page
extraction, rendering, cancellation, budgets, coordinate normalization, or a
complete capability report. It is not a production or parser adapter boundary.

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

## Build matrix

First build and exercise each shim on Windows x64, then repeat on Linux, macOS,
Android and iOS using their supported toolchains and architectures. Record the
exact compiler, SDK, dependency revisions, flags, binary size and capabilities
for every target. Disable PDFium V8 and XFA in its GN configuration; identify
equivalent safe configurations for the other engines. Verify this using active
content fixtures. Do not assume identical capabilities across builds.
