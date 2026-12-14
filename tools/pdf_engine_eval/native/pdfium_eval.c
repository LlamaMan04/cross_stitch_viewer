#include "pdf_eval.h"
#include "fpdfview.h"
#include <limits.h>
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
