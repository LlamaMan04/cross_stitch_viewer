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
| `adapter-traversal-counts` | Adapter object traversal limits: omitted; extraction is unavailable. |
| `raster-budgets` | Adapter image dimensions, pixels, DPI and crop budgets: omitted; rendering is unavailable. |
| `internal-decompression-limit` | Native decompression budget: unknown. |
| `native-memory-limit` | Native memory budget: unknown. |
| `native-nesting-limit` | Native parser nesting budget: unknown. |
| `native-interruptibility` | Hard interruption of a native call: unknown as a portable adapter guarantee. Desktop process workers can terminate calls; other targets use an isolate. |

The existing `text`, `paths`, `images`, `rendering`, and `resource-limits`
keys remain for compatibility; their omitted status does not override the
individually supported source and page checks.
