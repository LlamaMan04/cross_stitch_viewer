#include "pdf_eval.h"

/* Report a stable version for FFI signature negotiation. */
uint32_t pdf_eval_abi_version(void) { return PDF_EVAL_ABI_VERSION; }

/* This slice provides inspection and engine-native page bounds only. */
uint32_t pdf_eval_capabilities(void) {
  return PDF_EVAL_CAP_INSPECTION | PDF_EVAL_CAP_RAW_PAGE_BOUNDS;
}

/* Check source size before delegating to the engine-specific open operation. */
pdf_eval_status pdf_eval_open_bounded(const uint8_t *bytes, size_t length, size_t max_source_bytes, pdf_eval_document **out) {
  if (!out) return PDF_EVAL_INVALID;
  *out = NULL;
  if (!max_source_bytes) return PDF_EVAL_INVALID;
  if (length > max_source_bytes) return PDF_EVAL_LIMIT;
  return pdf_eval_open(bytes, length, out);
}
