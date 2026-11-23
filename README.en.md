# Lines To Arcs 3.0 — SketchUp Curve Reconstruction

**TEST / LTA-011 P1 Round3. NOT validated in Windows SketchUp 2026. Not Stable.**

Convert segmented SketchUp Edges, raster line art, and vector PDF/SVG/DXF paths into editable curves, native arcs/circles when certified, with conservative topology checks and rollback protections.

See [中文说明](README.md), [Windows Installation](docs/INSTALL_WINDOWS_ZH.md), [Quality Gates](docs/QUALITY_GATES_ZH.md), and [Round3 Audit](docs/ROUND3_GEOMETRY_BOUNDARY_AUDIT.md).

The PDF vector adapter uses an external Python 3 environment with dependencies such as PyMuPDF (license review required). Do not run multiple TEST variants in one SketchUp process because they share the `LinesToArcs3` namespace. Try only in disposable SKP copies. Source/Mock tests do not prove native ArcCurve correctness, undo/redo, or model integrity on the real host.

No editable text import is implemented. LTA-012 editable text (Mode A) remains a future scope item; unsupported annotations must not be silently lost.
