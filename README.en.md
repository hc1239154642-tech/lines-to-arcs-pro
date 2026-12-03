# Lines To Arcs 3.0 — SketchUp Curve Reconstruction

**Current baseline: beta.12 R83 · LTA-011 R3 · TEST ONLY.** Windows SketchUp 2026 host acceptance is still required; this repository does not claim a Stable release.

The active source snapshot is under `r83_baseline_source/`. R83 regression tests, vector extraction tests and the SketchUp 2026 host acceptance script are under `tests/`. The authoritative build workflow is `.github/workflows/r83-regression.yml`.

The immutable beta.12 R83 baseline RBZ and historical beta.7 rollback packages are stored under `immutable_baselines/`. They are reference materials, not substitutes for the R3 package. Download the current R3 TEST RBZ from the GitHub Actions artifact only after its automated jobs actually run and the package identity is verified.

See [Chinese project guide](README.md), [Windows installation](docs/INSTALL_WINDOWS_ZH.md), [quality gates](docs/QUALITY_GATES_ZH.md), and [R83 current checkpoint](docs/LTA011_CONTINUATION_CHECKPOINT_R83.md).

The vector adapter uses an external Python 3 environment (PyMuPDF, ezdxf; ReportLab is used by some test fixtures). Review dependency licensing separately. Do not run multiple Lines To Arcs TEST variants in one SketchUp process because they share the `LinesToArcs3` namespace. Use disposable SKP copies.

Source and CI checks do not prove native ArcCurve correctness, Undo/Redo, save/reopen, or model integrity on the real SketchUp 2026 Windows host. Unsupported geometry and annotations must be reported or rejected, never silently omitted.
