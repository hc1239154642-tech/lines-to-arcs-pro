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

The current 256px-tile implementation scans source pixels at native resolution. R4 uses validated `Sketchup::ImageRep#data` (Windows BGR(A) / macOS RGB(A)), checks row padding and orientation against `color_at_uv`, and falls back to the existing reader when ambiguous. **Important**: input beyond 64M pixels or 450k foreground pixels is still refused rather than downsampled. The size preflight runs before allocation of the additional raw buffer. No benchmark or SketchUp 2026 Windows host acceptance has yet certified performance or physical precision.

## LTA-012 text loss blocker (R4 guard, A mode not implemented)

- Previously, P1 DXF silently skipped visible TEXT/MTEXT/DIMENSION; P0/P1 PDFs did not check page text at all.
- Now, visible DXF TEXT/MTEXT/DIMENSION and **digitally extractable** PDF text on selected pages cause **explicit extraction refusal** before preview or model mutation.
- PDF guard counts characters from the raw text structure, including invisible searchable OCR text. It saves only a count in the refusal message, never the extracted text.
- SVG drawable `<text>` was already refused by P1. Text converted to outlines and text inside images cannot be recovered as editable text from this guard; they require later A/B-mode handling and source review.
- This is a fail-closed interim safeguard, **not** editable text import. Next phase prioritizes SketchUp editable annotations (A) with separate outline geometry (B), explicit fallback and typographic fidelity evidence.

### Required tests

- A0–A5 portrait/landscape, custom sizes, aspect boundary around 0.5%, malformed dimensions, missing scale, zero/negative/NaN/infinite values.
- Two-point horizontal, vertical, diagonal, reversed endpoints, near-coincident points, outside-image points, reference uncertainty.
- Source-unit factors/aliases; unknown/missing units; distinction between coordinate-unit conversion and plotted drawing scale.
- Full-resolution raw-buffer equivalence, Windows BGR(A)/macOS RGB(A), 24/32-bit data, row padding, top-down/bottom-up orientation, tile seams, alpha/polarity, cancellation and memory ceilings.
- Pure Ruby, Python extraction, SketchUp API Mock, and real Windows SketchUp 2026 remain separate gates.


## R4 CI package

After both Ruby and Python test jobs pass, GitHub Actions builds an isolated TEST RBZ with tools/build_r4_test_rbz.py and uploads the artifact lta-r4-geometry-calibration-test-rbz. It is a test candidate, not a Stable release, and does not replace the Round3 RBZ in releases/.
