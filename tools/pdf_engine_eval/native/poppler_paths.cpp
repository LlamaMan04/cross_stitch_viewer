#include "poppler_paths.h"
#include "Object.h"
#include "OutputDev.h"
#include "PDFDoc.h"
#include "Stream.h"
#include "GfxState.h"
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>

/* Convert Poppler drawing callbacks into bounded, owned path evidence. */
class PathDevice final : public OutputDev {
public:
  /* Share the page's result and allocation budget with the caller. */
  PathDevice(pdf_eval_page *result, size_t ceiling, size_t *used)
      : result_(result), ceiling_(ceiling), used_(used) { }
  /* Request top-down coordinates and do not interpret Type 3 glyphs as paths. */
  bool upsideDown() override { return true; }
  bool useDrawChar() override { return false; }
  bool interpretType3Chars() override { return false; }
  /* Ask for explicit pattern callbacks rather than treating generated shapes as source paths. */
  bool useTilingPatternFill() override { return true; }
  bool useShadedFills(int) override { return true; }
  bool tilingPatternFill(GfxState *, Gfx *, Catalog *, GfxTilingPattern *, const std::array<double, 6> &, int, int, int, int, double, double) override { status_ = PDF_EVAL_UNSUPPORTED; return true; }
  bool functionShadedFill(GfxState *, GfxFunctionShading *) override { status_ = PDF_EVAL_UNSUPPORTED; return true; }
  bool axialShadedFill(GfxState *, GfxAxialShading *, double, double) override { status_ = PDF_EVAL_UNSUPPORTED; return true; }
  bool radialShadedFill(GfxState *, GfxRadialShading *, double, double) override { status_ = PDF_EVAL_UNSUPPORTED; return true; }
  bool gouraudTriangleShadedFill(GfxState *, GfxGouraudTriangleShading *) override { status_ = PDF_EVAL_UNSUPPORTED; return true; }
  bool patchMeshShadedFill(GfxState *, GfxPatchMeshShading *) override { status_ = PDF_EVAL_UNSUPPORTED; return true; }
  /* Capture stroked and filled paths with an explicitly unknown clip. */
  void stroke(GfxState *state) override { if (state->getStrokeOpacity() > 0) capture(state, PDF_EVAL_PAINT_STROKE); }
  void fill(GfxState *state) override { if (state->getFillOpacity() > 0) capture(state, PDF_EVAL_PAINT_FILL); }
  void eoFill(GfxState *state) override { if (state->getFillOpacity() > 0) capture(state, PDF_EVAL_PAINT_FILL | PDF_EVAL_PAINT_EVEN_ODD); }
  /* Status remains available after Poppler finishes or aborts interpretation. */
  pdf_eval_status status() const { return status_; }

private:
  /* Reject an allocation before it can exceed the result byte budget. */
  bool reserve(size_t amount) {
    if (*used_ > ceiling_ || amount > ceiling_ - *used_) { status_ = PDF_EVAL_LIMIT; return false; }
    *used_ += amount;
    return true;
  }

  /* Copy simple paths; unsupported curves fail rather than losing evidence. */
  void capture(GfxState *state, uint32_t paint) {
    if (status_ != PDF_EVAL_OK) return;
    const GfxPath *source = state->getPath();
    if (!source) { status_ = PDF_EVAL_INVALID; return; }
    size_t commands = 0;
    for (int i = 0; i < source->getNumSubpaths(); ++i) {
      const GfxSubpath *subpath = source->getSubpath(i);
      const int points = subpath->getNumPoints();
      if (points < 0 || static_cast<size_t>(points) > (ceiling_ - *used_) / sizeof(pdf_eval_path_command)) { status_ = PDF_EVAL_LIMIT; return; }
      for (int j = 0; j < points; ++j) if (subpath->getCurve(j)) { status_ = PDF_EVAL_UNSUPPORTED; return; }
      if (static_cast<size_t>(points) > SIZE_MAX - commands - 1) { status_ = PDF_EVAL_LIMIT; return; }
      commands += static_cast<size_t>(points) + (subpath->isClosed() ? 1 : 0);
    }
    if (!commands) return;
    if (!reserve(sizeof(pdf_eval_path)) || commands > (ceiling_ - *used_) / sizeof(pdf_eval_path_command)) { status_ = PDF_EVAL_LIMIT; return; }
    if (!reserve(commands * sizeof(pdf_eval_path_command))) return;
    const size_t index = result_->path_count;
    auto *paths = static_cast<pdf_eval_path *>(std::realloc(result_->paths, (index + 1) * sizeof(pdf_eval_path)));
    if (!paths) { status_ = PDF_EVAL_INTERNAL; return; }
    result_->paths = paths;
    auto &path = paths[index];
    std::memset(&path, 0, sizeof(path));
    result_->path_count = index + 1;
    path.commands = static_cast<pdf_eval_path_command *>(std::calloc(commands, sizeof(pdf_eval_path_command)));
    if (!path.commands) { status_ = PDF_EVAL_INTERNAL; return; }
    path.paint_flags = paint;
    path.clipping_state = PDF_EVAL_CLIP_UNKNOWN;
    double left = INFINITY, top = INFINITY, right = -INFINITY, bottom = -INFINITY;
    for (int i = 0; i < source->getNumSubpaths(); ++i) {
      const GfxSubpath *subpath = source->getSubpath(i);
      for (int j = 0; j < subpath->getNumPoints(); ++j) {
        double x, y;
        state->transform(subpath->getX(j), subpath->getY(j), &x, &y);
        if (!std::isfinite(x) || !std::isfinite(y)) { status_ = PDF_EVAL_INVALID; return; }
        auto &command = path.commands[path.command_count++];
        command.operation = j == 0 ? PDF_EVAL_PATH_MOVE : PDF_EVAL_PATH_LINE;
        command.coordinate_count = 2; command.coordinates[0] = x; command.coordinates[1] = y;
        left = std::min(left, x); top = std::min(top, y); right = std::max(right, x); bottom = std::max(bottom, y);
      }
      if (subpath->isClosed()) path.commands[path.command_count++].operation = PDF_EVAL_PATH_CLOSE;
    }
    /* A straight stroke may have zero geometric extent along one axis. */
    if (right <= left || bottom <= top) {
      const double pad = state->getTransformedLineWidth() / 2;
      if (!(paint & PDF_EVAL_PAINT_STROKE) || !std::isfinite(pad) || pad <= 0) { status_ = PDF_EVAL_UNSUPPORTED; return; }
      if (right <= left) { left -= pad; right += pad; }
      if (bottom <= top) { top -= pad; bottom += pad; }
    }
    path.bounds = {left, top, right, bottom};
  }

  /* Mutable state is scoped to a single extraction operation. */
  pdf_eval_page *result_;
  size_t ceiling_;
  size_t *used_;
  pdf_eval_status status_ = PDF_EVAL_OK;
};

/* Stop interpretation cooperatively after a path conversion failure. */
static bool abortExtraction(void *data) { return static_cast<PathDevice *>(data)->status() != PDF_EVAL_OK; }

/* Exclude annotations from the source page-content evidence. */
static bool ignoreAnnotation(Annot *, void *) { return false; }

/* Reopen the same copied source using Poppler's pinned internal graphics API. */
pdf_eval_status pdf_eval_poppler_paths(const char *bytes, size_t length, int32_t page_index, size_t ceiling, size_t *used, pdf_eval_page *result) {
  try {
    auto stream = std::make_unique<MemStream>(bytes, 0, static_cast<Goffset>(length), Object::null());
    PDFDoc document(std::move(stream));
    if (!document.isOk()) return PDF_EVAL_INVALID;
    PathDevice device(result, ceiling, used);
    document.displayPageSlice(&device, page_index + 1, 72, 72, 0, false, false, false,
                              -1, -1, -1, -1, abortExtraction, &device,
                              ignoreAnnotation, nullptr, true);
    return device.status();
  } catch (const std::bad_alloc &) { return PDF_EVAL_INTERNAL; }
    catch (...) { return PDF_EVAL_INVALID; }
}
