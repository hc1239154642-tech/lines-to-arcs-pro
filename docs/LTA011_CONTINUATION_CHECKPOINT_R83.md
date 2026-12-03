# LTA-011 R83｜Continuation Checkpoint

- Checkpoint date: 2026-12-03
- State: R1_SOURCE_IMPLEMENTED / FULL_REPO_TESTS_NOT_RUN / HOST_NOT_VERIFIED
- Product baseline: `Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- Integration starting commit: `c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`
- Working branch: `feature/lta011-dxf-recovery-r83`
- Current branch HEAD at prior checkpoint creation: `310b259539300a7a8370da109d8457177ae92b65`
- Current source checkpoint: `6769a653a1755e53be8e16470b6db64d843618e6`
- Draft PR: #8, base `fix/r83-baseline-source-recovery`

## Implemented in R1

### A. DXF analytic circle semantics
- R83 nested `tools/vector_p1_extract.py` emits typed `circular_arc` for DXF ARC/CIRCLE/LWPOLYLINE Bulge segments.
- Source handle, entity type, generated segment index and original `source_geometry` are preserved before coordinate normalization.
- LWPOLYLINE Bulge sign and source vertex index are retained.
- `VectorPaths.analytic_circular_fit` validates one same-center/same-radius/continuous/same-direction circular path and constructs the R83 :arc or :closed_circle fit directly.
- Eligible analytic DXF circular paths no longer pass their preview point chain through Hybrid re-fit.
- Preview chord bound is separate from native analytic geometry error; if user forces sampled-Edge fallback, that chord bound is charged back to the 0.10 mm total budget.
- General ellipse/Bezier and mixed line+arc strokes still use the existing sampled/Hybrid path.

### B. Multi-junction graph
- Added `R83NativeTopology.prepare_batch` / `write_batch!` and connected them to the vector import transaction.
- Existing one-junction path remains; 2..64 explicitly approved junctions can be planned into one graph.
- Limits: 64 connected strokes, 10,000 output edges, 300 segments per source stroke.
- A source stroke may participate in multiple different stroke-pair junctions.
- Refuses same-pair multiple contacts, coincident distinct junctions, unapproved/KEEP SEPARATE contacts among included strokes, non-planar connections and nonlinear source candidates.
- Creates one isolated group in the parent import transaction; verifies every junction's shared Vertex/degree, every planned Edge and endpoint-to-Vertex mapping.
- Host Vertex/Face/transaction behavior remains NOT_HOST_VERIFIED.

### C. Mixed analytic LINE + ARC composite preservation
- Added `analytic_line_fit` and `analytic_composite_fit` to R83 VectorPaths.
- A DXF LWPOLYLINE containing line and circular Bulge segments now becomes a native composite result with ordered `:line` / `:arc` children; it does not flatten the circular segments and ask HybridEngine to rediscover them.
- Consecutive arc segments on the same circle/direction are coalesced; distinct circles or direction changes become separate native arc children.
- Every segment is checked for continuity, circle parameters, endpoint radii and closure; malformed/disconnected paths fail closed.
- The existing Builder composite path creates native line and ArcCurve children under the same parent transaction; the existing 0.10 mm per-child error gate remains in force.
- If the user explicitly chooses sampled-Edge fallback, the preview chord bound is charged back to the total 0.10 mm budget for both single analytic circles and mixed composites.
- Added Ruby tests for line+arc, multiple analytic arc runs and disconnected mixed paths; added an actual ezdxf-generated mixed LWPOLYLINE fixture asserting segment order, Bulge and source handle.
- Fixed the downstream `VectorPDFPreviewTool#assert_native_result!` gate, which previously rejected `:composite` after the Builder had created it. The final gate now verifies all output Edges are valid, the number of native ArcCurves equals the analytic arc child count, and every analytic line child has exactly one matching output Edge.
- Updated the import confirmation summary to count ARC/CIRCLE and LINE children inside composites rather than misreporting composite paths as fallback.

### D. Selected imported Group/Component curve recovery
- Added Loader menu/toolbar entry `恢复已导入群组曲线`, reusing the existing convert icon.
- Added `Commands.preview_imported_groups`; ordinary Edge conversion and Group/Component recovery are separate explicit actions.
- Both paths reuse `preview_collected`, `PreviewTool`, the collector and `replace_batch_transactionally`.
- The selected Group/Component remains intact; geometry is transformed to world coordinates for fitting and inverse-transformed back into its original Entities context for construction.
- Builder snapshots each source Edge `persistent_id` before deletion and writes `lta-r83-sketchup-provenance-v1` metadata to every output Edge: full source Edge ID set, selected Group/Component path IDs, transform matrix, coordinate frame, geometry kind, and a clearly labelled nearest-midpoint source hint (not claimed as exact one-to-one mapping).
- Host acceptance now asserts the source Edge ID set and source Group ID are preserved in output provenance.
- Added a SketchUp 2026 host case that creates a real mixed LINE+ARC composite through VectorPaths → SketchUpBuilder and calls the final VectorPDFPreviewTool native-result gate; not run yet.
- Extracted `write_stroke_provenance!` as the common VectorPDFPreviewTool writer; ordinary vector paths now store source entity handles/types/segment indices on the stroke Group and each output Edge, plus output Edge persistent IDs on the stroke Group.
- `R83NativeTopology.prepare` / `prepare_batch` now carry source provenance. Both single and batch native graph writers annotate every generated Edge with source stroke/handle metadata and persist source-handle → output Edge persistent_id maps on the native output Group.
- Group Recovery now preserves the upstream vector provenance schema and DXF entity handle fields while appending source Edge persistent_id set, selected Group/Component path IDs and transform matrix. Upstream schema is retained separately.
- Host acceptance now covers source-handle mapping for single junctions, multi-junction graph output, mixed analytic import output IDs, and upstream handle survival through Group Recovery.
- The provenance contract is deliberately source-stroke scoped: it records all source entity handles against the generated output Edge persistent_id set, but does not claim one-to-one source DXF segment ↔ output Edge mapping. Group Recovery's nearest-midpoint mapping remains a hint, not an exact segment identity.
- Preview tracks the original container identity; successful commit reselects the original Group/Component instead of trying to select nested Edges from model root.
- Mutation guard now checks full active_path + nested Group/Component path, protecting shared/live/procedural ComponentDefinitions even when the immediate Entities parent is a nested Group.
- Added SketchUp 2026 host acceptance cases for Group-contained 64-Edge arc recovery, ArcCurve readback, Group transform/attribute preservation and nested shared ComponentDefinition refusal.
- Group Recovery currently restores eligible Edge chains; it does not yet share the vector-import JunctionDecisions/multi-junction review session.

## Tests and local checks performed
- Added `tests/test_r83_dxf_analytic.py` for actual DXF fixture files and original geometry provenance.
- Added `tests/r83/test_r83_vector_paths_analytic.rb` for analytic arc/circle path logic.
- Extended `tests/r83/test_r83_regressions.rb` for multiple junctions, coincident junction refusal, same-pair multiple contact refusal and unapproved contact refusal.
- Extended `tests/r83/R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb` with Group recovery and shared nested ComponentDefinition host cases.
- Updated `.github/workflows/ci.yml` and `.github/workflows/r83-regression.yml` to execute new tests; R83 workflow triggers on the feature branch and PR base branch.
- Local isolated Python DXF parser logic fixture: PASS for ARC, CIRCLE, positive/negative Bulge, source handles, raw geometry and orientation.
- Local isolated Ruby analytic arc/circle logic fixture: PASS for CCW arc, clockwise arc, full circle, endpoint and normal.
- Local isolated Ruby batch graph logic fixture: PASS for two crossings on one source stroke and refusal of unapproved included-stroke contact.
- Ruby syntax checks of analytic tests, Group Recovery preview snippet, path guard and host acceptance additions: PASS.
- Added mixed DXF composite and SketchUp persistent-ID provenance test cases; these have not been executed in the complete repository/SketchUp host.
- GitHub Actions on current source checkpoints `0d6c4e0a9ecf8f7dc399f543913bcac9cb38a10e` and `3881d3c71448d989be395b8dcaacd8244c2323cb` repeatedly completed in 1–3 seconds with `runner_id=0`, empty `runner_name`, and `steps=[]`; a retry also returned immediate runner allocation failure for the R83 job. Classification remains RUNNER_NOT_STARTED / NOT_RUN, not source test failure and not PASS.
- These are isolated copied-logic/syntax checks, not execution of the complete repository test files.

## CI evidence and limits
GitHub Actions were triggered for both push and pull_request on R1 commits. The latest run on this checkpoint returned:
- `runner_id=0`
- empty `runner_name`
- `steps=[]`
- completed failure before any step began

Classification: RUNNER_NOT_STARTED / NOT_RUN. This is not a code test failure and is not a PASS. Complete Python/Ruby suites remain NOT_RUN until a runner actually executes the steps.

## Not executed / not claimed
- No full repository Python unittest or R83 Ruby Minitest run. Latest push workflows at `3def827ca423ca8a432ce3442dac0f1695f39866` again completed with `runner_id=0`, `runner_name=""`, and `steps=[]`; status is RUNNER_NOT_STARTED / NOT_RUN.
- No real SketchUp 2026 Windows host run. The new multi-junction, mixed composite and end-to-end provenance host acceptance cases remain NOT_RUN.
- No real ArcCurve/Vertex/Face readback in SketchUp.
- No Undo/Redo, save/reopen or transaction fault injection in host for new Group Recovery.
- No TEST RBZ built in this checkpoint.
- No independent Agent review invoked.
- Group Recovery has not yet been unified with the vector import JunctionDecisions / multi-junction graph workflow.

## Next safe tasks
1. Unify Group Recovery and vector import around one topology review contract without changing the current user-facing entry or weakening the collector protections.
2. Complete provenance bridge from DXF entity handle → imported SketchUp Edge persistent_id → recovered output Edge persistent_id; current Group/Edge recovery records the SketchUp-side IDs, DXF-side mapping still needs an end-to-end fixture.
3. Unify Group Recovery and vector import around one topology review contract, without weakening shared-definition protection or silently connecting branch/crossing contacts.
4. Complete the DXF handle → imported SketchUp Edge persistent_id → recovered output Edge persistent_id bridge; current Group Recovery now records the SketchUp-side source IDs, but imported DXF stroke/edge ID mapping remains to be proven.
4. Run full Ruby/Python regression when runner service is available; if CI remains unavailable, use a controlled local checkout/runtime and retain command output.
5. Execute SketchUp 2026 host acceptance for selected Group/Component recovery, shared-definition refusal, ArcCurve readback, provenance, Undo/Redo and save/reopen.
6. SketchUp host verification remains a hard release gate.

## Recovery / resume
1. Fetch branch `feature/lta011-dxf-recovery-r83`.
2. Verify current HEAD/tree; do not resume from a stale commit.
3. Re-read `docs/LTA011_DXF_RECOVERY_R83_CONCENTRATED_PLAN_ZH.md` and `docs/LTA011_R83_EXISTING_PIPELINE_AUDIT_ZH.md`.
4. Inspect current parser, VectorPaths, R83NativeTopology, vector_p1_command, sketchup_tool, sketchup_builder and tests before modifying.
5. Keep one integration branch, one writer per shared file, and preserve all source/host evidence boundaries.


## R2：统一拓扑审核会话（源码接入，待自动/宿主验收）

- 新增 `TopologyReviewSession` 作为 Vector Import 与 SketchUp Group/Component Recovery 共用的只读审核契约。
- 统一输入规范：点坐标、闭合状态、source path/handle、源 SketchUp Edge persistent_id。
- 对水平共面输入调用现有 `TopologyReview.analyze`；为每条 issue 生成由输入 SHA-256 + 规范化 issue 内容确定的稳定 ID。
- 明确区分 `reviewed`、`not_applicable_3d`、`blocked`、`empty`，不把 3D 不适用、异常或空输入冒充 PASS。
- 支持按稳定 issue ID 记录人工批准意图；批准记录不直接修改几何，也不自动授权焊接。
- Vector PDF 与 Group/Component Preview 都显示统一审核摘要；提交前与二次确认后均复核输入指纹，源几何变化则取消提交。
- Vector Import 将共享审核报告并入原有 topology_review_json，保留既有字段。
- 新增纯 Ruby 测试：稳定 issue ID、输入变更失效、3D 不适用状态、显式批准记录、空/无效输入 fail closed。
- CI 已增加专门测试步骤；本次提交后的 Action 尚待 Runner 实际执行。


## R2.1：审核决策正式接入原生拓扑预构建

- `TopologyReviewSession.approved_issue!` 只接受当前审核会话中存在、且带有显式批准记录的 issue ID。
- `R83NativeTopology.prepare_reviewed` 成为推荐入口：先验证源输入 SHA-256，再检查 issue ID 与批准记录，最后调用原有几何预构建。
- 未批准 issue、未知 issue ID、审核后几何变化均在几何写入前拒绝。
- 旧 `prepare` 保留，避免破坏既有 R83 测试/调用兼容；新统一流程使用 `prepare_reviewed`。
- 新增纯 Ruby 与 SketchUp 2026 Host Acceptance 对应测试，覆盖批准门禁、稳定 ID 和 stale snapshot。
