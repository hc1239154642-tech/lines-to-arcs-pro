# R4 — Geometry closure and scale calibration

Status: **development branch / TEST work in progress**. No Stable claim.

## Scope

R4 starts from immutable beta.7 and current P1 Round3 source. It does not overwrite beta.7, P0, Round2 or Round3 history.

### Scale modes

1. **Known dimension / two points** — user selects two source-image or vector coordinates and enters the known real distance. Both points must lie inside the source extent; coincident points and missing/non-positive distances are rejected.
2. **Paper size** — raster A0–A5 portrait/landscape presets or custom width and height. One isotropic scale is used; independent X/Y scale estimates must agree within 0.5%. Cropped, stretched, or wrong-orientation scans are rejected instead of anisotropically stretched.
3. **Explicit source unit** — vector input can explicitly declare mm, cm, m, inch, foot, PDF point or CSS pixel. This converts source coordinates to mm but does **not** infer a plotted drawing scale. For non-1:1 plots, use known dimensions or page-width calibration.
4. **Uncalibrated display only** — pixel/source units may be previewed but never presented as millimetres or physically certified.

Legacy raster image-width calibration remains supported. Physical width/distance defaults are blank so pressing Enter cannot silently accept a guessed 200 mm.

### Precision rules

- Reference uncertainty remains UNKNOWN when blank; it is never converted to zero.
- Paper-size calibration rejects aspect mismatch above 0.5%; it never stretches X and Y independently.
- Mathematical fit error (0.10 mm target) remains separate from raster localization, scan distortion, calibration uncertainty, and SketchUp native readback.
- Source-unit declaration is explicit but does not prove that a plotted drawing is 1:1.

### Large raster policy (still an R4 blocker)

Current implementation scans every native source pixel in 256px tiles, stores sparse foreground coordinates, and refuses images above 64,000,000 pixels or 450,000 foreground pixels. R4 adds a validated ImageRep#data raw-buffer fast path for Windows BGR(A) and macOS RGB(A), including row-padding and row-orientation checks against color_at_uv; unsupported or ambiguous buffers fall back to color_at_uv. This reduces per-pixel API/object overhead but does not yet remove the 64M-pixel ceiling. R4 adds a validated `ImageRep#data` raw-buffer fast path for Windows BGR(A) and macOS RGB(A), including row-padding and row-orientation checks against `color_at_uv`; any unsupported or ambiguous buffer falls back to `color_at_uv`. This reduces per-pixel API/object overhead but does not yet remove the 64M-pixel ceiling. This avoids silent line loss but does **not** yet satisfy a scalable huge-image workflow. R4 must benchmark and implement a topology-certified memory-bounded route or keep the refusal explicit. No blind point stride, bilinear resize, or success counter that hides discarded strokes is acceptable.

### Required tests

- A0–A5 portrait/landscape, custom sizes, aspect boundary around 0.5%, malformed dimensions, missing scale, zero/negative/NaN/infinite values.
- Two-point horizontal, vertical, diagonal, reversed endpoints, near-coincident points, outside-image points, reference uncertainty.
- Source-unit factors/aliases; unknown/missing units; distinction between coordinate-unit conversion and plotted drawing scale.
- Full-resolution raw-buffer equivalence, Windows BGR(A)/macOS RGB(A), 24/32-bit data, row padding, top-down/bottom-up orientation, tile seams, alpha/polarity, cancellation and memory ceilings.
- Pure Ruby, Python extraction, SketchUp API Mock, and real Windows SketchUp 2026 remain separate gates.


## R4 CI package

After both Ruby and Python test jobs pass, GitHub Actions builds an isolated TEST RBZ with tools/build_r4_test_rbz.py and uploads the artifact lta-r4-geometry-calibration-test-rbz. It is a test candidate, not a Stable release, and does not replace the Round3 RBZ in releases/.
