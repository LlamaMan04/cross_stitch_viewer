# PDFium capability report

The adapter reports stable keys in `PdfCapability`. `supported` means the
specific check is enforced, not that all related native resource consumption
is bounded. `omitted` means the adapter does not implement that feature;
`unknown` means its enforcement has not been established. Reports never infer
the native PDFium build from the Dart package version. The identity names the
adapter and pinned `pdfium_flutter` package, and states that the native build
is unknown.

| Key | Scope and current status |
| --- | --- |
| `source-bytes` | Per-operation source size before native allocation: supported. |
| `page-count-limit` | Count checked after opening, before page traversal: supported. |
| `encryption-detection` | Protected sources rejected during opening and inspection: supported. |
| `adapter-traversal-counts` | Windows/Linux worker caps page-object visits, nested-form depth, command count, and response bytes: supported. Other platforms omit extraction. |
| `raster-budgets` | Adapter image dimensions, pixels, DPI and crop budgets: omitted; rendering is unavailable. |
| `internal-decompression-limit` | Native decompression budget: unknown. |
| `native-memory-limit` | Native memory budget: unknown. |
| `native-nesting-limit` | Native parser nesting budget: unknown. |
| `native-interruptibility` | Windows/Linux parent can terminate the per-request process during a native call: supported. Other targets use an isolate and report unknown. |

The compatibility keys `text`, `paths`, `images`, and `resource-limits` are
supported on Windows and Linux for the measurable adapter scope. Other targets
omit these operations. `rendering` remains omitted everywhere.

Additional stable feature keys describe evidence that PDFium cannot provide or
that the adapter cannot determine reliably:

| Key | Scope and current status |
| --- | --- |
| `adapter-traversal-depth` | Nested-form depth is bounded by the request, up to 1,024 levels: supported on Windows/Linux. |
| `glyph-code-mapping` | Original PDF character codes are not exposed by the pinned binding: omitted. Unicode values are never substituted. |
| `font-identity` | PDFium supplies a descriptive face name and flags when available, but no stable font identity: omitted. |
| `clipping-state` | Effective clipping is not exposed by this adapter; path `isClipped` remains null and the page records `clipping_state_unknown`: omitted. |

Text spans also carry per-character Unicode and character-bound completeness
states. A missing mapping or degenerate character box is represented as partial
or unavailable evidence and a redacted page omission. Image metadata preserves
the native color-space code when the code has no stable name. Unsupported page
objects, unavailable form children, and evidence-limit truncation are also
reported in `ExtractedPdfPage.omissions`.

Each extraction response is capped at 16 MiB and object traversal is bounded by
the configured object and nesting limits. These checks do not bound native
decompression, native memory, or total process memory.
