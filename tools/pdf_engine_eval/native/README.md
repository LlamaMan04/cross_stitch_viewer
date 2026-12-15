# Evaluation inspection ABI

This experimental boundary supports initialization, source open, page count,
engine-reported page bounds, close, and restricted text and straight-path
extraction on all three engines. It does not implement rendering, native resource budgets,
cancellation, complete encryption detection, or fully normalized coordinates.
It must not be used for imports.
Calls and process-wide initialization must be serialized; close every document
before shutdown. Run untrusted inputs in an appropriately contained process.

Consumers must verify `pdf_eval_abi_version()` before binding functions and
inspect `pdf_eval_capabilities()` before assuming an operation is available.
Use `pdf_eval_open_bounded` to reject sources above a caller-supplied byte limit
before copying. This limit does not constrain native decompression or memory
use. Returned document handles are owned by the caller and require
`pdf_eval_close`; returned scalar values are caller-owned. No exception or
engine error text crosses the ABI.

ABI version 2 defines owned page evidence, text, glyph codes, vector commands,
image metadata and RGBA raster records. `pdf_eval_evidence_sizeof` allows the
Dart binding to check structure sizes before reading them. Evidence returned
successfully must be released with `pdf_eval_page_free` or
`pdf_eval_raster_free` from the producing DLL after Dart copies it. Page-space
rectangles are top-down and unrotated; optional fields use presence flags. Text
and color-space strings are length-delimited UTF-8. Producers must separately
allocate the result and each non-null nested pointer with the DLL's C
allocator. Callers must serialize initialization, operations and shutdown.

The PDFium boundary advertises text and path evidence for an initial restricted
profile: unrotated pages with mapped Unicode, nonempty character bounds, and
only straight native path segments. Rotated pages, invalid or unmapped character
geometry, curves, and nested forms return `PDF_EVAL_UNSUPPORTED`. PDFium
reports effective path clipping as unknown, and image metadata is omitted.
MuPDF and Poppler expose text and straight-path evidence only for unrotated
pages; Poppler also requires a crop box starting at the PDF origin. MuPDF
returns character boxes with inferred spaces disabled; Poppler returns word
boxes, so its segmentation and bounding boxes differ. All three reject curves
in this slice and report effective path clipping as unknown. MuPDF and Poppler
also reject shading and tiled patterns rather than presenting generated drawing
operations as source grid lines. Poppler's path
extraction uses its unstable internal drawing API and reparses the copied source;
it is tied to the pinned build and may need changes on upgrade. Image metadata
is omitted, and all three return unsupported for rendering. Empty data from an
unavailable capability must not be treated as confirmed absence. This transient
evidence does not detect grids or classify symbols into stitches.
Native calls cannot be interrupted during a blocking engine operation and the
source byte ceiling does not enforce decompression or memory ceilings.

The MuPDF and Poppler DLLs were built on Windows x64 using the checkout and
build paths passed to CMake. Reconfigure with `MUPDF_ROOT`, `POPPLER_ROOT`, and
`POPPLER_BUILD`; build the `mupdf_eval` and `poppler_eval` targets in Release.
For PDFium, provide `PDFIUM_ROOT` and `PDFIUM_LIBRARY` pointing to its built
import library, then build the `pdfium_eval` target. The engine DLLs and their
dependencies must be on the DLL search path when loading a boundary.

Run `smoke_inspection.py <boundary.dll> <single-page.pdf> [dll-directory ...]`
to check initialization, opening a known PDF, page count and bounds, closing,
and typed rejection of a non-PDF input. This does not establish correct
behavior on malformed, encrypted, rotated, or resource-intensive documents.

The Dart FFI inspection evaluation is opt-in. Set `PDF_EVAL_MUPDF_DLL`,
`PDF_EVAL_POPPLER_DLL`, and/or `PDF_EVAL_PDFIUM_DLL` to absolute paths of the
corresponding built DLLs, then run
`flutter test tools/pdf_engine_eval/native/native_engine_inspection_test.dart`.
The shim's Dart memory-copy tests can be run with
`flutter test tools/pdf_engine_eval/native/native_evidence_test.dart`. These
evaluation tests exercise the experimental ABI, not the future plugin adapter.
Unset variables
are reported as skipped tests. On Windows, set `PDF_EVAL_DLL_DIRS` to a
semicolon-separated list of absolute dependency directories; include the
PDFium output directory, Poppler core and C++ output directories, and the
vcpkg `x64-windows/bin` directory as needed. Each configured engine runs in a
fresh Dart subprocess, which contains DLL search changes and records a native
crash as a test failure. The `dart` command must be on PATH.
On Windows the runner locates Flutter's `dart.bat` on PATH and uses its cached
`dart.exe`; set `PDF_EVAL_DART_EXECUTABLE` to an absolute `dart.exe` path for a
different SDK layout.

These Dart checks exercise inspection and the restricted extraction
case. They do not implement the `PdfEngine` interface or validate rendering,
general extraction fidelity, encryption coverage, native resource ceilings,
or cross-platform builds.
Set `PDF_EVAL_PATTERN_MANIFEST` to the local derived corpus manifest to include
the user's pattern-derived cases; see `docs/parser_fixture_corpus.md`.
They also open the synthetic vector, rotated-crop and truncated fixtures. The
rotated test accepts either orientation of the crop extent because the
inspection ABI reports engine-specific coordinates. With the pinned Windows
builds, MuPDF and PDFium reported `(0, 0, 90, 180)`, while Poppler reported
`(10, 20, 190, 110)`. These observations are not normalized page geometry.
