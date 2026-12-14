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
  PDF_EVAL_LIMIT = 4
} pdf_eval_status;

/* Opaque, exclusively owned document; calls must be serialized. */
typedef struct pdf_eval_document pdf_eval_document;

/* ABI version 1; bump when signatures or semantics change incompatibly. */
#define PDF_EVAL_ABI_VERSION 1u

/* Capabilities currently provided by this evaluation boundary. */
#define PDF_EVAL_CAP_INSPECTION (1u << 0)
#define PDF_EVAL_CAP_RAW_PAGE_BOUNDS (1u << 1)

/* Return the ABI version and available feature bits for this library. */
PDF_EVAL_EXPORT uint32_t pdf_eval_abi_version(void);
PDF_EVAL_EXPORT uint32_t pdf_eval_capabilities(void);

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
/* Close a handle returned by pdf_eval_open; null is permitted. */
PDF_EVAL_EXPORT void pdf_eval_close(pdf_eval_document *document);

#ifdef __cplusplus
}
#endif
#endif
