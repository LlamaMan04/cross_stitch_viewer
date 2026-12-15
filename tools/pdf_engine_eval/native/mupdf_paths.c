#include "mupdf_paths.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* A drawing device retains page ownership and a shared result budget. */
typedef struct path_device {
  fz_device base;
  pdf_eval_page *result;
  size_t ceiling;
  size_t *used;
  fz_rect page_bounds;
} path_device;

/* Walker state associates each path with its source transform. */
typedef struct path_walk {
  path_device *device;
  pdf_eval_path *path;
  fz_matrix matrix;
} path_walk;

/* Reserve a command before appending it to a separately owned path. */
static void add_command(fz_context *ctx, path_walk *walk, uint32_t kind, float x, float y) {
  pdf_eval_path_command *commands;
  pdf_eval_path_command *command;
  fz_point point;
  size_t count = walk->path->command_count;
  if (*walk->device->used > walk->device->ceiling ||
      walk->device->ceiling - *walk->device->used < sizeof(*command))
    fz_throw(ctx, FZ_ERROR_LIMIT, "path evidence limit");
  commands = (pdf_eval_path_command *)realloc(walk->path->commands, (count + 1) * sizeof(*command));
  if (!commands) fz_throw(ctx, FZ_ERROR_SYSTEM, "allocation failed");
  walk->path->commands = commands;
  command = &commands[count];
  memset(command, 0, sizeof(*command));
  command->operation = kind;
  if (kind != PDF_EVAL_PATH_CLOSE) {
    point = fz_transform_point(fz_make_point(x, y), walk->matrix);
    if (!isfinite(point.x) || !isfinite(point.y)) fz_throw(ctx, FZ_ERROR_FORMAT, "invalid path geometry");
    command->coordinate_count = 2;
    command->coordinates[0] = point.x - walk->device->page_bounds.x0;
    command->coordinates[1] = point.y - walk->device->page_bounds.y0;
  }
  walk->path->command_count = count + 1;
  *walk->device->used += sizeof(*command);
}

/* Preserve move and line segments in the page coordinate system. */
static void path_move(fz_context *ctx, void *arg, float x, float y) { add_command(ctx, (path_walk *)arg, PDF_EVAL_PATH_MOVE, x, y); }
/* Preserve line endpoints without inferring stitches. */
static void path_line(fz_context *ctx, void *arg, float x, float y) { add_command(ctx, (path_walk *)arg, PDF_EVAL_PATH_LINE, x, y); }
/* Report curves as unsupported until the shared path profile handles them. */
static void path_curve(fz_context *ctx, void *arg, float x1, float y1, float x2, float y2, float x3, float y3) {
  (void)arg; (void)x1; (void)y1; (void)x2; (void)y2; (void)x3; (void)y3;
  fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "curved path");
}
/* Retain an explicit path closure command. */
static void path_close(fz_context *ctx, void *arg) { add_command(ctx, (path_walk *)arg, PDF_EVAL_PATH_CLOSE, 0, 0); }

/* Append one painted path and its commands using the supplied device transform. */
static void capture_path(fz_context *ctx, path_device *device, const fz_path *source,
                         const fz_stroke_state *stroke, fz_matrix matrix, uint32_t paint) {
  static const fz_path_walker walker = { path_move, path_line, path_curve, path_close, NULL, NULL, NULL, NULL };
  pdf_eval_path *paths;
  pdf_eval_path *path;
  path_walk walk;
  fz_rect bounds = fz_bound_path(ctx, source, stroke, matrix);
  size_t count = device->result->path_count;
  if (!isfinite(bounds.x0) || !isfinite(bounds.y0) || !isfinite(bounds.x1) || !isfinite(bounds.y1) || bounds.x1 <= bounds.x0 || bounds.y1 <= bounds.y0)
    fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "degenerate path bounds");
  if (*device->used > device->ceiling || device->ceiling - *device->used < sizeof(*path))
    fz_throw(ctx, FZ_ERROR_LIMIT, "path evidence limit");
  paths = (pdf_eval_path *)realloc(device->result->paths, (count + 1) * sizeof(*path));
  if (!paths) fz_throw(ctx, FZ_ERROR_SYSTEM, "allocation failed");
  device->result->paths = paths;
  path = &paths[count];
  memset(path, 0, sizeof(*path));
  device->result->path_count = count + 1;
  *device->used += sizeof(*path);
  path->bounds.left = bounds.x0 - device->page_bounds.x0;
  path->bounds.top = bounds.y0 - device->page_bounds.y0;
  path->bounds.right = bounds.x1 - device->page_bounds.x0;
  path->bounds.bottom = bounds.y1 - device->page_bounds.y0;
  path->paint_flags = paint;
  path->clipping_state = PDF_EVAL_CLIP_UNKNOWN;
  walk.device = device; walk.path = path; walk.matrix = matrix;
  fz_walk_path(ctx, source, &walker, &walk);
}

/* Record filled paths; the effective clip remains explicitly unknown. */
static void capture_fill(fz_context *ctx, fz_device *base, const fz_path *path, int even_odd, fz_matrix matrix, fz_colorspace *colorspace, const float *color, float alpha, fz_color_params params) {
  (void)colorspace; (void)color; (void)params;
  if (alpha > 0) capture_path(ctx, (path_device *)base, path, NULL, matrix, PDF_EVAL_PAINT_FILL | (even_odd ? PDF_EVAL_PAINT_EVEN_ODD : 0));
}

/* Record stroked paths using their actual stroke geometry for bounds. */
static void capture_stroke(fz_context *ctx, fz_device *base, const fz_path *path, const fz_stroke_state *stroke, fz_matrix matrix, fz_colorspace *colorspace, const float *color, float alpha, fz_color_params params) {
  (void)colorspace; (void)color; (void)params;
  if (alpha > 0) capture_path(ctx, (path_device *)base, path, stroke, matrix, PDF_EVAL_PAINT_STROKE);
}

/* Shadings are not vector-line evidence and must not disappear silently. */
static void reject_shade(fz_context *ctx, fz_device *base, fz_shade *shade, fz_matrix matrix, float alpha, fz_color_params params) {
  (void)base; (void)shade; (void)matrix; (void)alpha; (void)params;
  fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "shading");
}

/* Tiled content is not yet represented reliably by this boundary. */
static int reject_tile(fz_context *ctx, fz_device *base, fz_rect area, fz_rect view, float xstep, float ystep, fz_matrix matrix, int id, int doc_id) {
  (void)base; (void)area; (void)view; (void)xstep; (void)ystep; (void)matrix; (void)id; (void)doc_id;
  fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "tiling pattern");
  return 0;
}

/* Run only page content through the evidence device and release it on failure. */
void pdf_eval_mupdf_paths(fz_context *ctx, fz_page *page, fz_rect bounds,
                          size_t ceiling, size_t *used, pdf_eval_page *result) {
  path_device *device = NULL;
  fz_var(device);
  fz_try(ctx) {
    device = fz_new_derived_device(ctx, path_device);
    device->result = result; device->ceiling = ceiling; device->used = used; device->page_bounds = bounds;
    device->base.fill_path = capture_fill;
    device->base.stroke_path = capture_stroke;
    device->base.fill_shade = reject_shade;
    device->base.begin_tile = reject_tile;
    fz_run_page_contents(ctx, page, &device->base, fz_identity, NULL);
    fz_close_device(ctx, &device->base);
  }
  fz_always(ctx) { fz_drop_device(ctx, device ? &device->base : NULL); }
  fz_catch(ctx) { fz_rethrow(ctx); }
}
