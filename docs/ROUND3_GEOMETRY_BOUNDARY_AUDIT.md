# LTA-011 P1 | Round 3 Geometry Transformation & Boundary Audit

## Scope and build status

- **Candidate**: `Lines_To_Arcs_3.0.0-beta.7_LTA011_P1_Round3_GeometryBoundary_TEST.rbz`.
- **Source baseline**: `/mnt/data/LTA011_VectorP1_Round2_GeometryFix_TEST` (read-only in this round); original beta.7 and P0 TEST kept separately.
- **Development and validation environment**: Python 3 / PyMuPDF 1.26.7 / ezdxf 1.4.4; Linux MRI Ruby 3.3.8; SketchUp API through Mock only. **No Windows SketchUp 2026 real-host acceptance and no independent second-agent review.**
- **Feature boundary**: geometry-only hardening. LTA-012 editable text (A), text outlines (B), SVG clipping computation, nonuniform ellipse affine transforms, generic DXF OCS and full SVG CSS intentionally **not** implemented in this candidate. They are explicit refusals or warnings, not silent conversions.

## Reproduced problems, root causes, fixes

| Issue | Minimal repro | Before | Change | After |
|---|---|---|---|---|
| SVG cubic collapse after affine | `<g transform="scale(0 1)"><path d="M1 10 C3 10 6 10 9 10" .../></g>` and `scale(1e-12 1)` | Cubic accepted with all controls virtually co-located | Check maximum pairwise transformed control distance against EPS; **do not reject real looping cubics solely because endpoints coincide** | Explicit `ValueError: SVG affine transform collapsed a visible cubic segment` |
| Incorrect group opacity | `<g opacity="0.2"><line opacity="1" .../></g>` | Child opacity=1 overwrote parent's opacity=0.2; line silently treated as opaque | Carry cumulative group opacity down tree; separately inherit SVG `stroke-opacity`; validate ranges | Translucent stroke requires review; no silent import |
| Invisible zero-width stroke | `<line stroke="black" stroke-width="0" ... />` | Invisible line accepted as geometric stroke | Validate declared stroke width; zero/negative and unsupported units rejected | Explicit refusal |
| Future PDF multipage analytic center mismatch | Two-page mock parse_drawing returns analytic ellipse | Endpoint x shifted for page two, center x not shifted | Shift **all analytic centers** with page-column offset | Center and endpoints agree for both pages |

Evidence: `audit_logs/ROUND3_BEFORE_FAIL.log`, `audit_logs/ROUND3_AFTER_EXTRA.log`, and `patches/ROUND3_EXTRACTOR.diff`.

## Edge cases explicitly verified

- Python 29 independent test methods (existing PDF/SVG/DXF and Round2, plus Round3), success. Round3 has nine methods with subcases (three transformed degenerate cubics, three nested opacity variants, two zero-width variants, mirrored arcs and other cases).
- Ruby P1 loader, source math, SVG/DXF/PDF command, preview/transaction and vector path regression: seven test scripts, 41 tests, 3190 assertions, zero failures or errors when run individually.
- 192 prior Round2 SVG ellipse mirror/rotation/large-arc/sweep combinations still pass with 7 interior sample positions, in source units.
- SVG non-uniform ellipse transforms remain **explicitly refused**, rather than falsely accepted.
- Unitless DXF suggests **no default physical scale**; non-WCS extrusion remains refused. These are correct conservative boundaries, not OCS support.
- SVG text, DXF text, and genuine PDF source physical accuracy are NOT certified in this round; separate LTA-012 requirement applies.

## Execution disclosure

An initial batch Ruby test run hit a command timeout while a test script was running. The log was **not** counted as a passing suite. Tests were then executed individually; see `audit_logs/round3/*_FINAL*.log`. A loader registration mismatch after renaming the independent test extension was discovered, patched, and rerun. Archive loading was additionally tested from extracted RBZ to ensure packaged code matches runtime.

## Third-round release constraints

The third-round package is an isolated TEST candidate. It does not overwrite the original beta.7 RBZ or P0 TEST, but still uses shared Ruby constant `LinesToArcs3`; **disable the other LTA variants and restart SketchUp** prior to installation testing. Always use a throwaway SKP.

The following must not be marked complete: SketchUp 2026 native ArcCurve output in real Windows host; Undo/Redo; save/reopen geometry; true DXF 3D/OCS transforms; SVG clipping; LTA-012 text; independent second-agent review. No Stable claim.
