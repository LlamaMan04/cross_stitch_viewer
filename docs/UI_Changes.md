# UI Backlog

- [ ] Add a presentation mode that renders a full-scale pattern with no symbols, no grid, and full-opacity cell colors. Keep it separate from the interactive, scrollable viewport; it need not use the viewport's tile-cache optimizations.
- [ ] Add distinct renderer treatment for stitch types. The domain, JSON codec, persistence, and fixtures already preserve full, fractional, and other `StitchType` values, but the renderer currently draws the symbol glyph without a stitch-type-specific visual.
- [ ] When a backstitch is already selected, do not use its expanded hit-test buffer; allow a tap to select the populated cell beneath it instead.
