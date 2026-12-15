#include "pdf_eval.h"
#include <stdlib.h>

/* Report a stable version for FFI signature negotiation. */
uint32_t pdf_eval_abi_version(void) { return PDF_EVAL_ABI_VERSION; }

/* This slice provides inspection and engine-native page bounds only. */
uint32_t pdf_eval_capabilities(void) {
#ifdef PDF_EVAL_PDFIUM_TEXT
  return PDF_EVAL_CAP_INSPECTION | PDF_EVAL_CAP_RAW_PAGE_BOUNDS | PDF_EVAL_CAP_TEXT | PDF_EVAL_CAP_PATHS;
#elif defined(PDF_EVAL_MUPDF_TEXT)
  return PDF_EVAL_CAP_INSPECTION | PDF_EVAL_CAP_RAW_PAGE_BOUNDS | PDF_EVAL_CAP_TEXT | PDF_EVAL_CAP_PATHS;
#elif defined(PDF_EVAL_POPPLER_TEXT)
  return PDF_EVAL_CAP_INSPECTION | PDF_EVAL_CAP_RAW_PAGE_BOUNDS | PDF_EVAL_CAP_TEXT | PDF_EVAL_CAP_PATHS;
#else
  return PDF_EVAL_CAP_INSPECTION | PDF_EVAL_CAP_RAW_PAGE_BOUNDS;
#endif
}

/* Report ABI structure sizes so Dart can reject incompatible native layouts. */
size_t pdf_eval_evidence_sizeof(uint32_t type_id) {
  switch (type_id) {
    case 1: return sizeof(pdf_eval_rect);
    case 2: return sizeof(pdf_eval_transform);
    case 3: return sizeof(pdf_eval_text_span);
    case 4: return sizeof(pdf_eval_path_command);
    case 5: return sizeof(pdf_eval_path);
    case 6: return sizeof(pdf_eval_image);
    case 7: return sizeof(pdf_eval_page);
    case 8: return sizeof(pdf_eval_raster);
    default: return 0;
  }
}

/* Check source size before delegating to the engine-specific open operation. */
pdf_eval_status pdf_eval_open_bounded(const uint8_t *bytes, size_t length, size_t max_source_bytes, pdf_eval_document **out) {
  if (!out) return PDF_EVAL_INVALID;
  *out = NULL;
  if (!max_source_bytes) return PDF_EVAL_INVALID;
  if (length > max_source_bytes) return PDF_EVAL_LIMIT;
  return pdf_eval_open(bytes, length, out);
}

/* Engine implementations must opt in before extraction can be used. */
#ifdef PDF_EVAL_PDFIUM_TEXT
pdf_eval_status pdf_eval_pdfium_extract(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out);
#elif defined(PDF_EVAL_MUPDF_TEXT)
pdf_eval_status pdf_eval_mupdf_extract(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out);
#elif defined(PDF_EVAL_POPPLER_TEXT)
pdf_eval_status pdf_eval_poppler_extract(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out);
#endif
pdf_eval_status pdf_eval_extract_page(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out) {
  if (!out) return PDF_EVAL_INVALID;
  *out = NULL;
  if (!document || page_index < 0 || !max_result_bytes) return PDF_EVAL_INVALID;
#ifdef PDF_EVAL_PDFIUM_TEXT
  return pdf_eval_pdfium_extract(document, page_index, max_result_bytes, out);
#elif defined(PDF_EVAL_MUPDF_TEXT)
  return pdf_eval_mupdf_extract(document, page_index, max_result_bytes, out);
#elif defined(PDF_EVAL_POPPLER_TEXT)
  return pdf_eval_poppler_extract(document, page_index, max_result_bytes, out);
#else
  return PDF_EVAL_UNSUPPORTED;
#endif
}

/* Rendering remains unavailable until engines implement bounded rendering. */
pdf_eval_status pdf_eval_render_region(pdf_eval_document *document, int32_t page_index, const pdf_eval_rect *bounds, uint32_t dpi, uint32_t max_dimension, size_t max_pixels, pdf_eval_raster **out) {
  if (!out) return PDF_EVAL_INVALID;
  *out = NULL;
  if (!document || page_index < 0 || !bounds || !dpi || !max_dimension || !max_pixels) return PDF_EVAL_INVALID;
  return PDF_EVAL_UNSUPPORTED;
}

/* Dispose of all allocations belonging to a page returned by this library. */
void pdf_eval_page_free(pdf_eval_page *page) {
  size_t index;
  if (!page) return;
  for (index = 0; index < page->text_count; ++index) {
    free(page->text_spans[index].utf8);
    free(page->text_spans[index].font_id_utf8);
    free(page->text_spans[index].glyph_codes);
  }
  for (index = 0; index < page->path_count; ++index) free(page->paths[index].commands);
  for (index = 0; index < page->image_count; ++index) free(page->images[index].color_space_utf8);
  free(page->text_spans);
  free(page->paths);
  free(page->images);
  free(page);
}

/* Dispose of an owned image buffer returned by this library. */
void pdf_eval_raster_free(pdf_eval_raster *raster) {
  if (!raster) return;
  free(raster->pixels);
  free(raster);
}
