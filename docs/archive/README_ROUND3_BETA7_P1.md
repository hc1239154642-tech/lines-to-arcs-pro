# Lines To Arcs 3.0 beta.7 — LTA-011 P1 Round3 Geometry Boundary TEST

This is a standalone SketchUp extension **TEST package**, not a Windows-validated release. It retains the P1 PDF/SVG/DXF vector import, original image trace/Hybrid engine, log export button (also keyboard `L` in P1 preview), and adds geometry transformation safety repairs.

## How to test

1. Disable all other Lines To Arcs extension variants and restart SketchUp (shared LinesToArcs3 namespace).
2. Install the **Round3 Geometry Boundary TEST** RBZ via SketchUp Extension Manager into a test-only environment.
3. Use `Import Vector PDF / SVG / DXF [P1 TEST]` for files with stroked vector shapes; needs external Python 3, `pymupdf` and `ezdxf` installed on the user machine.
4. Test real SVG reflection / ellipse, DXF ARC / bulge and vector PDF. Unsupported clipping, non-WCS entity and unsupported/missing text are not silently converted; operation refuses or reports non-curve annotations.
5. Save/reopen a test SKP; confirm native arc centers, radii, curve class, editability, source model unchanged, Undo/Redo and file metadata using real SketchUp 2026. **These host operations have not been performed by this delivery environment.**
6. `Export Vector Diagnostic Log` writes diagnostics and can be invoked during preview with `L`.

**Source accuracy**: explicit model scale calibration is necessary. 0.10mm threshold for accepted mathematical fits is not proof of original PDF/SVG/DXF physical dimensions. Text mode A/B is deferred.

See `docs/ROUND3_GEOMETRY_BOUNDARY_AUDIT.md` for cases and test proof; the external helper is intentionally not bundled with licensed binary dependencies.
