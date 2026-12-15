#include "pdf_eval.h"
#include "fpdfview.h"
#include "fpdf_edit.h"
#include "fpdf_text.h"
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* PDFium retains the input buffer until the document is closed. */
struct pdf_eval_document {
  FPDF_DOCUMENT document;
  uint8_t *bytes;
};

/* Track serialized process-wide PDFium initialization. */
static int initialized = 0;

/* Initialize PDFium once before opening documents. */
pdf_eval_status pdf_eval_initialize(void) {
  if (!initialized) { FPDF_InitLibrary(); initialized = 1; }
  return PDF_EVAL_OK;
}

/* Shut PDFium down only after the caller closes all handles. */
void pdf_eval_shutdown(void) {
  if (initialized) { FPDF_DestroyLibrary(); initialized = 0; }
}

/* Release the document and its backing source bytes. */
void pdf_eval_close(pdf_eval_document *document) {
  if (!document) return;
  if (document->document) FPDF_CloseDocument(document->document);
  free(document->bytes);
  free(document);
}

/* Open a PDF from copied memory after process-wide initialization. */
pdf_eval_status pdf_eval_open(const uint8_t *bytes, size_t length, pdf_eval_document **out) {
  pdf_eval_document *handle;
  unsigned long error;
  if (!out) return PDF_EVAL_INVALID;
  *out = NULL;
  if (!initialized) return PDF_EVAL_INTERNAL;
  if (!bytes || length < 5 || length > INT_MAX || memcmp(bytes, "%PDF-", 5) != 0) return PDF_EVAL_INVALID;
  handle = (pdf_eval_document *)calloc(1, sizeof(*handle));
  if (!handle) return PDF_EVAL_INTERNAL;
  handle->bytes = (uint8_t *)malloc(length);
  if (!handle->bytes) { pdf_eval_close(handle); return PDF_EVAL_INTERNAL; }
  memcpy(handle->bytes, bytes, length);
  handle->document = FPDF_LoadMemDocument(handle->bytes, (int)length, NULL);
  if (!handle->document) {
    error = FPDF_GetLastError();
    pdf_eval_close(handle);
    return error == FPDF_ERR_PASSWORD || error == FPDF_ERR_SECURITY ? PDF_EVAL_ENCRYPTED : PDF_EVAL_INVALID;
  }
  *out = handle;
  return PDF_EVAL_OK;
}

/* Return the page count for an open source. */
pdf_eval_status pdf_eval_page_count(pdf_eval_document *document, int *out) {
  if (!document || !out) return PDF_EVAL_INVALID;
  *out = FPDF_GetPageCount(document->document);
  return PDF_EVAL_OK;
}

/* Return PDFium's page dimensions in points. */
pdf_eval_status pdf_eval_page_bounds(pdf_eval_document *document, int page_index, double *left, double *top, double *right, double *bottom) {
  double width, height;
  if (!document || page_index < 0 || !left || !top || !right || !bottom) return PDF_EVAL_INVALID;
  if (!FPDF_GetPageSizeByIndex(document->document, page_index, &width, &height)) return PDF_EVAL_INVALID;
  *left = 0; *top = 0; *right = width; *bottom = height;
  return PDF_EVAL_OK;
}

/* Encode a Unicode scalar without replacing unknown or invalid source symbols. */
static size_t encode_scalar(unsigned int code, uint8_t output[4]) {
  if (code == 0 || code == 0xfffd || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return 0;
  if (code < 0x80) { output[0] = (uint8_t)code; return 1; }
  if (code < 0x800) { output[0] = (uint8_t)(0xc0 | (code >> 6)); output[1] = (uint8_t)(0x80 | (code & 63)); return 2; }
  if (code < 0x10000) { output[0] = (uint8_t)(0xe0 | (code >> 12)); output[1] = (uint8_t)(0x80 | ((code >> 6) & 63)); output[2] = (uint8_t)(0x80 | (code & 63)); return 3; }
  output[0] = (uint8_t)(0xf0 | (code >> 18)); output[1] = (uint8_t)(0x80 | ((code >> 12) & 63)); output[2] = (uint8_t)(0x80 | ((code >> 6) & 63)); output[3] = (uint8_t)(0x80 | (code & 63)); return 4;
}

/* Copy simple native vector paths without approximating curves or nested forms. */
static pdf_eval_status extract_simple_paths(FPDF_PAGE page, const FS_RECTF *crop, size_t ceiling, size_t *used, pdf_eval_page *result) {
  int object_count = FPDFPage_CountObjects(page), object_index, path_count = 0;
  size_t output_index = 0;
  if (object_count < 0) return PDF_EVAL_INVALID;
  for (object_index = 0; object_index < object_count; ++object_index) {
    FPDF_PAGEOBJECT object = FPDFPage_GetObject(page, object_index);
    int type;
    if (!object) return PDF_EVAL_INVALID;
    type = FPDFPageObj_GetType(object);
    if (type == FPDF_PAGEOBJ_PATH) ++path_count;
    else if (type != FPDF_PAGEOBJ_TEXT && type != FPDF_PAGEOBJ_IMAGE) return PDF_EVAL_UNSUPPORTED;
  }
  if ((size_t)path_count > (ceiling - *used) / sizeof(pdf_eval_path)) return PDF_EVAL_LIMIT;
  *used += (size_t)path_count * sizeof(pdf_eval_path);
  if (path_count) {
    result->paths = (pdf_eval_path *)calloc((size_t)path_count, sizeof(pdf_eval_path));
    if (!result->paths) return PDF_EVAL_INTERNAL;
  }
  for (object_index = 0; object_index < object_count; ++object_index) {
    FPDF_PAGEOBJECT object = FPDFPage_GetObject(page, object_index);
    int segments, segment_index, fill_mode;
    FPDF_BOOL stroke;
    FS_MATRIX matrix;
    float left, bottom, right, top, stroke_width;
    size_t command_count = 0;
    pdf_eval_path *path;
    if (FPDFPageObj_GetType(object) != FPDF_PAGEOBJ_PATH) continue;
    path = &result->paths[output_index++];
    result->path_count = output_index;
    segments = FPDFPath_CountSegments(object);
    if (segments < 0 || !FPDFPageObj_GetMatrix(object, &matrix) || !FPDFPageObj_GetBounds(object, &left, &bottom, &right, &top) || !FPDFPath_GetDrawMode(object, &fill_mode, &stroke)) return PDF_EVAL_UNSUPPORTED;
    if (!isfinite(left) || !isfinite(right) || !isfinite(top) || !isfinite(bottom)) return PDF_EVAL_INVALID;
    if (stroke) {
      path->paint_flags |= PDF_EVAL_PAINT_STROKE;
      if (!FPDFPageObj_GetStrokeWidth(object, &stroke_width) || !isfinite(stroke_width) || stroke_width <= 0) return PDF_EVAL_UNSUPPORTED;
    } else stroke_width = 0;
    if (fill_mode != FPDF_FILLMODE_NONE) path->paint_flags |= PDF_EVAL_PAINT_FILL;
    if (fill_mode == FPDF_FILLMODE_ALTERNATE) path->paint_flags |= PDF_EVAL_PAINT_EVEN_ODD;
    /* A painted line can have zero geometric extent on one axis; retain a conservative painted bound. */
    if (right <= left || top <= bottom) {
      float pad = stroke_width * (float)(fabs(matrix.a) + fabs(matrix.b) + fabs(matrix.c) + fabs(matrix.d)) / 2;
      if (!(pad > 0) || !isfinite(pad)) return PDF_EVAL_UNSUPPORTED;
      if (right <= left) { left -= pad; right += pad; }
      if (top <= bottom) { bottom -= pad; top += pad; }
    }
    path->bounds.left = left - crop->left; path->bounds.right = right - crop->left;
    path->bounds.top = crop->top - top; path->bounds.bottom = crop->top - bottom;
    /* Reserve room for an additional close command on every segment. */
    if ((size_t)segments > (ceiling - *used) / (2 * sizeof(pdf_eval_path_command))) return PDF_EVAL_LIMIT;
    *used += (size_t)segments * 2 * sizeof(pdf_eval_path_command);
    if (segments) {
      path->commands = (pdf_eval_path_command *)calloc((size_t)segments * 2, sizeof(pdf_eval_path_command));
      if (!path->commands) return PDF_EVAL_INTERNAL;
    }
    for (segment_index = 0; segment_index < segments; ++segment_index) {
      FPDF_PATHSEGMENT segment = FPDFPath_GetPathSegment(object, segment_index);
      int type;
      float x, y;
      double px, py;
      pdf_eval_path_command *command;
      if (!segment || !FPDFPathSegment_GetPoint(segment, &x, &y)) return PDF_EVAL_INVALID;
      type = FPDFPathSegment_GetType(segment);
      if (type != FPDF_SEGMENT_MOVETO && type != FPDF_SEGMENT_LINETO) return PDF_EVAL_UNSUPPORTED;
      px = matrix.a * x + matrix.c * y + matrix.e;
      py = matrix.b * x + matrix.d * y + matrix.f;
      if (!isfinite(px) || !isfinite(py)) return PDF_EVAL_INVALID;
      command = &path->commands[command_count++];
      command->operation = type == FPDF_SEGMENT_MOVETO ? PDF_EVAL_PATH_MOVE : PDF_EVAL_PATH_LINE;
      command->coordinate_count = 2;
      command->coordinates[0] = px - crop->left;
      command->coordinates[1] = crop->top - py;
      if (FPDFPathSegment_GetClose(segment)) path->commands[command_count++].operation = PDF_EVAL_PATH_CLOSE;
    }
    path->command_count = command_count;
    /* PDFium's public API does not establish all effective clipping. */
    path->clipping_state = PDF_EVAL_CLIP_UNKNOWN;
  }
  return PDF_EVAL_OK;
}

/* Extract native character evidence for an unrotated, bounded PDF page. */
pdf_eval_status pdf_eval_pdfium_extract(pdf_eval_document *document, int32_t page_index, size_t max_result_bytes, pdf_eval_page **out) {
  FPDF_PAGE page = NULL;
  FPDF_TEXTPAGE text = NULL;
  pdf_eval_page *result = NULL;
  pdf_eval_status status = PDF_EVAL_INVALID;
  FS_RECTF crop;
  int count, index;
  size_t used;
  if (!document || !out || page_index < 0) return PDF_EVAL_INVALID;
  *out = NULL;
  if (max_result_bytes < sizeof(*result)) return PDF_EVAL_LIMIT;
  page = FPDF_LoadPage(document->document, page_index);
  if (!page) goto cleanup;
  if (FPDFPage_GetRotation(page) != 0) { status = PDF_EVAL_UNSUPPORTED; goto cleanup; }
  if (!FPDF_GetPageBoundingBox(page, &crop) || !isfinite(crop.left) || !isfinite(crop.right) || !isfinite(crop.top) || !isfinite(crop.bottom) || crop.right <= crop.left || crop.top <= crop.bottom) goto cleanup;
  text = FPDFText_LoadPage(page);
  if (!text) goto cleanup;
  count = FPDFText_CountChars(text);
  if (count < 0) goto cleanup;
  used = sizeof(*result);
  if ((size_t)count > (max_result_bytes - used) / sizeof(pdf_eval_text_span)) { status = PDF_EVAL_LIMIT; goto cleanup; }
  used += (size_t)count * sizeof(pdf_eval_text_span);
  result = (pdf_eval_page *)calloc(1, sizeof(*result));
  if (!result) { status = PDF_EVAL_INTERNAL; goto cleanup; }
  result->page_index = page_index;
  result->bounds.right = crop.right - crop.left;
  result->bounds.bottom = crop.top - crop.bottom;
  if (count) {
    result->text_spans = (pdf_eval_text_span *)calloc((size_t)count, sizeof(pdf_eval_text_span));
    if (!result->text_spans) { status = PDF_EVAL_INTERNAL; goto cleanup; }
  }
  for (index = 0; index < count; ++index) {
    double left, right, bottom, top;
    uint8_t encoded[4];
    size_t length;
    pdf_eval_text_span *span = &result->text_spans[index];
    unsigned int scalar = FPDFText_GetUnicode(text, index);
    length = encode_scalar(scalar, encoded);
    if (!length || !FPDFText_GetCharBox(text, index, &left, &right, &bottom, &top) || !isfinite(left) || !isfinite(right) || !isfinite(top) || !isfinite(bottom) || right <= left || top <= bottom) { status = PDF_EVAL_UNSUPPORTED; goto cleanup; }
    if (length > max_result_bytes - used) { status = PDF_EVAL_LIMIT; goto cleanup; }
    span->utf8 = (uint8_t *)malloc(length);
    if (!span->utf8) { status = PDF_EVAL_INTERNAL; goto cleanup; }
    memcpy(span->utf8, encoded, length);
    span->utf8_length = length;
    span->bounds.left = left - crop.left;
    span->bounds.top = crop.top - top;
    span->bounds.right = right - crop.left;
    span->bounds.bottom = crop.top - bottom;
    result->text_count = (size_t)index + 1;
    used += length;
  }
  status = extract_simple_paths(page, &crop, max_result_bytes, &used, result);
  if (status != PDF_EVAL_OK) goto cleanup;
  status = PDF_EVAL_OK;
  *out = result;
  result = NULL;
cleanup:
  pdf_eval_page_free(result);
  if (text) FPDFText_ClosePage(text);
  if (page) FPDF_ClosePage(page);
  return status;
}
