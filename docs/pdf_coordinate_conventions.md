# PDF evidence coordinate conventions

`PageRect` and extracted page geometry use unrotated, top-down page evidence
coordinates in PDF points. The effective origin is the upper-left corner of the
effective CropBox; when a CropBox is unavailable, the MediaBox is used. Raw
native boxes use `PdfUserSpaceBox(left, bottom, right, top)`, with y increasing
up. Thus PDF user-space point `(cropLeft, cropTop)` maps to evidence point
`(0, 0)` and the lower-right corner maps to `(width, height)`. The public
`PageRect` boxes in extracted evidence are normalized into this evidence
coordinate system: the effective crop box is `(0, 0, width, height)`, while a
MediaBox extending beyond the CropBox can have negative left or top values.

PDF `/Rotate` is retained as clockwise page metadata. It is not folded into
text bounds, path coordinates, or image metadata. Display conversion applies
the rotation after converting to page evidence coordinates. A 90 degree
clockwise rotation maps `(x, y)` to `(pageHeight - y, x)`; 180 maps to
`(pageWidth - x, pageHeight - y)`; 270 maps to `(y, pageWidth - x)`.

PDF object matrices use `[a b c d e f]`, mapping `(x, y)` to
`(a*x + c*y + e, b*x + d*y + f)`. Nested transforms compose outer-after-inner.
The shared conversion code centralizes this composition, box-origin shift,
vertical-axis inversion, rotation, and display-to-pixel scaling. Native box
coordinates must be converted through `PdfUserSpaceBox` before being stored as
`PageRect`; the two rectangle types intentionally use different conventions.

Geometry is retained even when it extends beyond the effective box. Clipping
is separate evidence: an implementation reports `isClipped` only when it can
determine clipping reliably. An out-of-page object or a partially clipped
object is not silently trimmed or omitted. Unknown clipping remains unknown.
The coordinate helper does not itself inspect native clipping paths or render
pixels; adapters must apply it to values returned by their native calls and
report unsupported clipping evidence explicitly.
