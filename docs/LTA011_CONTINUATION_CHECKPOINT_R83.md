# LTA-011 R83｜Continuation Checkpoint

- Checkpoint date: 2026-12-03
- State: R1_SOURCE_IMPLEMENTED / FULL_REPO_TESTS_NOT_RUN / HOST_NOT_VERIFIED
- Product baseline: `Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- Integration starting commit: `c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`
- Working branch: `feature/lta011-dxf-recovery-r83`
- Current branch HEAD at checkpoint creation: `be046da1854d2c1ae852451fdcc4d95ebffc20f9`
- Draft PR: #8, base `fix/r83-baseline-source-recovery`

## Implemented in R1

### DXF analytic circle semantics
- R83 nested `tools/vector_p1_extract.py` now emits typed `circular_arc` for DXF ARC/CIRCLE/LWPOLYLINE Bulge segments.
- Source handle, entity type, generated segment index and original `source_geometry` are preserved before coordinate normalization.
- LWPOLYLINE Bulge sign and source vertex index are retained.
- `VectorPaths.analytic_circular_fit` validates one same-center/same-radius/continuous/same-direction circular path and constructs the R83 :arc or :closed_circle fit directly.
- The point chain remains for preview/topology review only; it is no longer sent through Hybrid re-fit for eligible analytic DXF circular paths.
- The preview chord bound is kept separate from native analytic geometry error; if the user forces sampled-Edge fallback, that chord bound is charged back to the 0.10 mm total budget.
- General ellipse/Bezier and mixed line+arc strokes still use the existing sampled/Hybrid path.

### Multi-junction graph
- Added `R83NativeTopology.prepare_batch` / `write_batch!`.
- Existing one-junction path remains unchanged; 2..64 explicitly approved junctions can be planned into one graph.
- Limits: 64 connected strokes, 10,000 output edges, 300 segments per source stroke.
- Supports a source stroke participating in different stroke-pair junctions.
- Refuses same-pair multiple contacts, coincident distinct junctions, unapproved/KEEP SEPARATE contacts among included strokes, non-planar connections and nonlinear source candidates.
- Creates one isolated group in the parent import transaction; verifies every junction's shared Vertex/degree, every planned Edge and endpoint-to-Vertex mapping.
- The integration no longer rejects multiple CONNECT requests solely because request count >1.

### Tests and workflow changes
- Added `tests/test_r83_dxf_analytic.py` for actual DXF fixture files and original geometry provenance.
- Added `tests/r83/test_r83_vector_paths_analytic.rb` for analytic arc/circle path logic.
- Extended `tests/r83/test_r83_regressions.rb` for multiple junctions, coincident junction refusal, same-pair multiple contact refusal and unapproved contact refusal.
- Updated `.github/workflows/ci.yml` and `.github/workflows/r83-regression.yml` to execute the new tests; R83 workflow now triggers on the feature branch and PR base branch.

## Local checks performed
- Python DXF fixture logic copied from the current parser: PASS for ARC, CIRCLE, positive/negative Bulge, source handles, raw source geometry and orientation.
- Ruby analytic circle logic fixture copied from the current implementation: PASS for CCW arc, clockwise arc, full circle, endpoint and normal.
- Ruby batch graph logic fixture copied from the current implementation: PASS for two crossings on one source stroke and refusal of unapproved included-stroke contact.
- Ruby syntax check of the new analytic test file: PASS.
- These are isolated logic/syntax checks, not execution of the complete repository test files.

## CI evidence and limits
GitHub Actions were triggered for both push and pull_request on the R1 commit. All affected jobs returned:
- `runner_id=0`
- empty `runner_name`
- `steps=[]`
- completed failure before any step began

Classification: RUNNER_NOT_STARTED / NOT_RUN. This is not a code test failure and is not a PASS. Complete Python/Ruby suites remain NOT_RUN until a runner actually executes the steps.

## Not executed / not claimed
- No full repository Python unittest or R83 Ruby Minitest run.
- No real SketchUp 2026 Windows host run.
- No ArcCurve/Vertex/Face readback in SketchUp.
- No Undo/Redo, save/reopen or transaction fault injection in host.
- No TEST RBZ built in this checkpoint.
- No independent Agent review invoked.
- No third-party imported Group recovery integration yet.

## Next safe tasks
1. Continue R1/BATCH 02: add third-party imported Group/Component/Edge recovery entry/session, reuse topology candidate review without modifying source definitions.
2. Add exact source-handle ↔ SketchUp persistent_id provenance.
3. Expand analytic preservation to mixed line+arc composite strokes without losing segment boundaries; retain old schema and Hybrid fallback.
4. Run full Ruby/Python regression when runner service is available; if CI remains unavailable, use a controlled local checkout/runtime and retain command output.
5. SketchUp 2026 host verification remains a hard release gate.

## Recovery / resume
1. Fetch branch `feature/lta011-dxf-recovery-r83`.
2. Verify current HEAD/tree; do not resume from a stale commit.
3. Re-read `docs/LTA011_DXF_RECOVERY_R83_CONCENTRATED_PLAN_ZH.md` and `docs/LTA011_R83_EXISTING_PIPELINE_AUDIT_ZH.md`.
4. Inspect current parser, VectorPaths, R83NativeTopology, vector_p1_command and tests before modifying.
5. Keep one integration branch, one writer per shared file, and preserve all source/host evidence boundaries.
