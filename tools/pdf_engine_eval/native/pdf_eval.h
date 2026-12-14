#ifndef STITCH_PDF_EVAL_H
#define STITCH_PDF_EVAL_H

#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#define PDF_EVAL_EXPORT __declspec(dllexport)
#else
#define PDF_EVAL_EXPORT __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Stable status codes for the initial inspection boundary. */
typedef enum pdf_eval_status {
  PDF_EVAL_OK = 0,
  PDF_EVAL_INVALID = 1,
  PDF_EVAL_ENCRYPTED = 2,
  PDF_EVAL_INTERNAL = 3,
  /* A configured limit was exceeded before opening the source. */
  PDF_EVAL_LIMIT = 4,
  /* The current engine boundary does not provide this operation. */
  PDF_EVAL_UNSUPPORTED = 5
} pdf_eval_status;

/* Opaque, exclusively owned document; calls must be serialized. */
typedef struct pdf_eval_document pdf_eval_document;

/* ABI version 2 includes page and raster evidence transfer operations. */
#define PDF_EVAL_ABI_VERSION 2u

/* Capabilities currently provided by this evaluation boundary. */
#define PDF_EVAL_CAP_INSPECTION (1u << 0)
#define PDF_EVAL_CAP_RAW_PAGE_BOUNDS (1u << 1)
#define PDF_EVAL_CAP_TEXT (1u << 2)
#define PDF_EVAL_CAP_PATHS (1u << 3)
#define PDF_EVAL_CAP_IMAGE_METADATA (1u << 4)
#define PDF_EVAL_CAP_BOUNDED_RENDER (1u << 5)

/* An unrotated, top-down page-space rectangle in points. */
typedef struct pdf_eval_rect {
  double left, top, right, bottom;
} pdf_eval_rect;

/* A page-to-image affine transform, x'=a*x+c*y+e, y'=b*x+d*y+f. */
typedef struct pdf_eval_transform {
  double a, b, c, d, e, f;
} pdf_eval_transform;

/* UTF-8 span bytes and glyph codes are owned by the containing page. */
typedef struct pdf_eval_text_span {
  pdf_eval_rect bounds;
  uint8_t *utf8;
  size_t utf8_length;
  uint8_t *font_id_utf8;
  size_t font_id_length;
  uint32_t *glyph_codes;
  size_t glyph_count;
  pdf_eval_transform transform;
  uint32_t has_transform;
} pdf_eval_text_span;

/* Numeric path, paint, and clipping values shared by all engines. */
#define PDF_EVAL_PATH_MOVE 1u
#define PDF_EVAL_PATH_LINE 2u
#define PDF_EVAL_PATH_CUBIC 3u
#define PDF_EVAL_PATH_CLOSE 4u
#define PDF_EVAL_PAINT_FILL (1u << 0)
#define PDF_EVAL_PAINT_STROKE (1u << 1)
#define PDF_EVAL_PAINT_EVEN_ODD (1u << 2)
#define PDF_EVAL_CLIP_UNKNOWN 0u
#define PDF_EVAL_CLIP_NONE 1u
#define PDF_EVAL_CLIP_PRESENT 2u

/* Numeric path command: 1 move, 2 line, 3 cubic, 4 close. */
typedef struct pdf_eval_path_command {
  uint32_t operation;
  uint32_t coordinate_count;
  double coordinates[6];
} pdf_eval_path_command;

/* Vector path commands and flags are owned by the containing page. */
typedef struct pdf_eval_path {
  pdf_eval_rect bounds;
  pdf_eval_path_command *commands;
  size_t command_count;
  uint32_t paint_flags;
  uint32_t clipping_state;
} pdf_eval_path;

/* Embedded-image metadata; no decoded source pixels are retained here. */
typedef struct pdf_eval_image {
  pdf_eval_rect bounds;
  uint32_t width, height;
  uint8_t *color_space_utf8;
  size_t color_space_length;
  pdf_eval_transform transform;
  uint32_t has_transform;
} pdf_eval_image;

/* Owned page evidence; optional boxes are indicated by their flags.
   Every non-null pointer and its containing record must be separately allocated
   with this library's C allocator. Counts must match the allocated arrays. */
typedef struct pdf_eval_page {
  int32_t page_index;
  int32_t rotation_degrees;
  pdf_eval_rect bounds, media_box, crop_box;
  uint32_t has_media_box, has_crop_box;
  pdf_eval_text_span *text_spans;
  size_t text_count;
  pdf_eval_path *paths;
  size_t path_count;
  pdf_eval_image *images;
  size_t image_count;
} pdf_eval_page;

/* Owned tightly packed RGBA8 sRGB pixels and their page-to-image transform.
   Pixels and record are separately allocated with this library's C allocator. */
typedef struct pdf_eval_raster {
  uint32_t width, height;
  pdf_eval_transform page_to_image;
  uint8_t *pixels;
  size_t pixels_length;
} pdf_eval_raster;

/* Return the ABI version and available feature bits for this library. */
PDF_EVAL_EXPORT uint32_t pdf_eval_abi_version(void);
PDF_EVAL_EXPORT uint32_t pdf_eval_capabilities(void);
/* Return structure size for IDs 1 rect, 2 transform, 3 text, 4 command,
   5 path, 6 image, 7 page, and 8 raster; unknown IDs return zero. */
PDF_EVAL_EXPORT size_t pdf_eval_evidence_sizeof(uint32_t type_id);

/* Initialize once before opening documents; calls must be serialized. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_initialize(void);
/* Release process-wide engine state after closing every document. */
PDF_EVAL_EXPORT void pdf_eval_shutdown(void);
/* Open a copied PDF byte buffer; caller closes a successful handle. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_open(const uint8_t *bytes, size_t length, pdf_eval_document **out);
/* Reject sources exceeding max_source_bytes before copying or parsing. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_open_bounded(const uint8_t *bytes, size_t length, size_t max_source_bytes, pdf_eval_document **out);
/* Return the source page count for an open handle. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_page_count(pdf_eval_document *document, int *out);
/* Return engine-reported page bounds in points; coordinate normalization is pending. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_page_bounds(pdf_eval_document *document, int page_index, double *left, double *top, double *right, double *bottom);
/* Extract evidence under a caller-selected memory ceiling; null output on failure. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_extract_page(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out);
/* Render a bounded crop under caller-selected limits; null output on failure. */
PDF_EVAL_EXPORT pdf_eval_status pdf_eval_render_region(pdf_eval_document *document, int32_t page_index, const pdf_eval_rect *bounds, uint32_t dpi, uint32_t max_dimension, size_t max_pixels, pdf_eval_raster **out);
/* Release returned evidence with the same library that allocated it; null is permitted. */
PDF_EVAL_EXPORT void pdf_eval_page_free(pdf_eval_page *page);
PDF_EVAL_EXPORT void pdf_eval_raster_free(pdf_eval_raster *raster);
/* Close a handle returned by pdf_eval_open; null is permitted. */
PDF_EVAL_EXPORT void pdf_eval_close(pdf_eval_document *document);

#ifdef __cplusplus
}
#endif
#endif
