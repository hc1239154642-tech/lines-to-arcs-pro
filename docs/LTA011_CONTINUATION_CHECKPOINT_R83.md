# LTA-011 R83｜Continuation Checkpoint

- Checkpoint date: 2026-12-03
- State: R3_SOURCE_INTEGRATED / CI_RUNNER_NOT_STARTED / HOST_NOT_VERIFIED / TEST_RBZ_NOT_BUILT
- Product baseline: `Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- Integration starting commit: `c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`
- Working branch: `feature/lta011-dxf-recovery-r83`
- Current branch HEAD at prior checkpoint creation: `310b259539300a7a8370da109d8457177ae92b65`
- Current source checkpoint: `38fab6170d89ac57c5c417a17a971fb892641e93`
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


## R3：多支线集中合并后的源码状态（2026-12-03）

### 分支收束
- R3 review bridge、spatial review、TEST package 三条开发支线已按共同 beta.12 R83 起点完成阶段性合并。
- 集成分支：`feature/lta011-dxf-recovery-r83`。
- 本轮集成提交：`a955f983a4416bdc0836db9ddcbbdedd2d876c97`。
- PR #8 保持 Draft / TEST-only；不合入 Stable。

### R3 源码增量
1. **3D 空间拓扑只读分类**：不投影到 XY、不自动焊接，区分空间交叉、T 字、顶点交叉、端点间隙、共线重叠、自相交；有 segment / pair / grid / issue 上限，超限 fail closed。
2. **2D/3D 相邻回折检查**：相邻线段的正常公共顶点仍忽略；正长度共线回折现在报告自相交。
3. **数值阈值修正**：3D 共线方向判断采用无量纲角度容差；最近线段平行判定采用 sin² 角度阈值，不再将长度容差直接用于角度判断。
4. **统一人工审核 UI**：P1 矢量导入与 Group/Component 恢复显示中文分类、稳定 Issue ID、当前问题位置；支持 N/P、T、K、B；3D 明确禁用 C 连接。
5. **审核审计持久化**：审核会话、决定记录写入输出 Edge 属性；Undo/Redo 与几何变更重新审核机制保留。
6. **多连接点门禁加强**：批量图中所有触及待重建 stroke 的其他接触必须已批准进入同一连接图，或明确 KEEP SEPARATE；不允许因另一端 stroke 未进入图而漏审。
7. **第一轮安装包构建**：构建脚本以仓库指定 beta.12 R83 RBZ 为不可变基线，核验版本、中文错误标签、图标、源码清单、基线 SHA-256、包内回读和 BUILD-IDENTITY。
8. **第一轮实机清单**：已包含安装身份核验、P0 兼容、DXF/PDF/SVG、拓扑、Group/Component、Undo/Redo、故障注入、保存重开及证据记录。

### 新增测试用例（SOURCE_PRESENT / NOT_RUN）
- 2D 相邻回折与正常连续线段。
- 3D 相邻回折与正常连续线段。
- 超大坐标下微小夹角不能误判共线重叠。
- 连接图外部的未审核接触必须阻止 batch prepare。
- 明确 KEEP SEPARATE 后允许安全的混合连接结果。
- 3D 连接请求拒绝、只读分类和人工保持分离。
- 中文分类与当前问题高亮已加入宿主测试清单。

### 当前自动化执行证据
- 最新集成提交的 R83 workflow：失败发生在 Runner 分配前。
- GitHub job 记录：`runner_id=0`、`runner_name=""`、`steps=[]`。
- 同一提交的通用 Python/Ruby workflow 也出现相同现象。
- 对先前失败任务执行过重试，仍未进入任何 step。
- 分类：`RUNNER_NOT_STARTED / NOT_RUN`，不能归类为源码测试失败，也不能归类为 PASS。
- 完整 Ruby/Python 回归、SketchUp 2026 Windows 宿主运行、真实 ArcCurve/Vertex 回读仍未执行。

### 第一轮实机包状态
- 构建脚本：SOURCE_PRESENT。
- 安装清单：SOURCE_PRESENT。
- GitHub Actions 构建步骤：SOURCE_PRESENT。
- 本轮 RBZ：NOT_BUILT。
- SHA-256 / manifest / build identity：NOT_GENERATED。
- 不允许拿 `releases/` 中的旧基线包冒充本轮 R3 包。

### 后续连续推进顺序
1. 收束 R3 源码，完成三轮静态审查和测试契约核对。
2. 恢复真实 Runner 执行；完整 Python/Ruby 测试通过后生成 RBZ。
3. 校验 RBZ、SHA-256、manifest、Build Identity 和安装清单一一对应。
4. 提供第一轮真实安装包，开始 SketchUp 2026 实机测试。
5. 按第一轮失败案例继续整改；不把实机测试中的 FAIL/NOT RUN 核销。


### R3 数值审查追加（2026-12-03）
- 2D 拓扑将无量纲参数容差 `PARAM_EPS` 与毫米距离容差 `EPS` 分离；线段相交分母、端点参数边界不再复用长度容差。
- 2D 近乎平行线段检查两端点到参考直线的距离，避免长线段起点共线、远端已偏离却被误判为共线重叠。
- 3D 最近线段分母改用 `|u×v|²` 直接计算，避免 `aa*cc-dot(u,v)^2` 对近乎平行长线段发生灾难性相消。
- 3D 共线重叠同样检查被测线段两个端点，且方向容差与距离容差分离。
- 新增大尺度近乎平行但实际相交的 2D/3D 样例，以及长距离偏离不能冒充共线重叠的样例。
- RBZ 构建器新增全部 2D/3D 拓扑分类中文标签门禁；实机清单同步增加数值和图外未审核接触测试。
- 本次对当前源码执行了 18 项静态接口/契约存在性核对，18 项均匹配。此结果仅为静态一致性检查，不是 Ruby/Python 执行通过。


### R3.1｜3D 顶点接触重复问题归并（源码已提交，测试待执行）
- 两条多段线在同一内部顶点相交时，旧实现可能按相邻线段组合报告 4 个问题，给人工审核造成重复操作。
- 同一内部顶点与另一条线段相交时，旧实现可能重复报告 2 次。
- 新增 3D 接触去重：按问题类型、来源笔画对和 3D 接触位置聚合，同时保留所有关联线段组合，避免丢失证据。
- 新增两项针对双内部顶点交叉和内部顶点 T 接触的最小回归案例。
- 本轮尚未执行 Ruby Runner；不核销为通过。


### R3.2｜3D 重复接触证据贯通到审核界面
- 统一审核会话此前只保留首个 segment_a/segment_b，虽然 3D 分析已聚合所有关联线段组合，界面与 JSON 审核报告仍会丢失其余证据。
- 现将 segment_a_indices、segment_b_indices、related_segment_pairs 纳入稳定审核记录与报告。
- SketchUp 已导入群组恢复、矢量 P1 审核详情均显示关联线段组合数量。
- 新增审核会话回读测试，确认四组来源线段组合能从 3D 分析一直保留到最终审核报告。


### R3.1 反向边界补充
- 增加同一笔画对在三个不同空间位置分别相交的案例，验证去重仅合并同一接触点的多线段组合，不会把不同交点合并为一个问题。


### R3.3｜3D 端点至线段近接间隙
- 补齐此前只检测“端点—端点”间隙的缺口：开放笔画端点距离另一笔画线段内部/内部顶点不超过端点搜索上限时，生成独立审核问题。
- 使用现有 3D segment spatial grid 查询候选，不退化为端点×全部线段的 O(N×M) 扫描；超限仍 fail closed。
- 内部顶点由相邻两个 segment 发现时执行位置去重，并保留两段来源。
- 外部端点间隙不重复生成第二种 issue；3D 仍只读分类，禁止自动连接。
- 新增三项边界测试，并把新问题类型加入中文标签与 RBZ 构建标签门禁。


## R3.1—R3.3 当前收束状态（2026-12-03）

- R3.1：3D 同一空间接触由多个相邻 segment pair 重复发现的问题已在分析层归并；全部关联 segment pair 保留。新增同一顶点交叉、内部顶点 T 接触、不同位置多交点回归。
- R3.2：统一审核 Session、Group Recovery 与 Vector P1 详情保留并显示相关 segment pair；报告回读新增测试。
- R3.3：新增 3D 开放端点到另一笔画线段内部/内部顶点的近接间隙分类，复用空间网格；端点—端点 gap 不重复报告；新增中文标签与构建门禁。
- 当前源码静态契约检查确认：新 issue 类型已被中文 LABELS 和 RBZ 构建器共同识别；3D 测试已列入 R83 workflow。
- 当前 HEAD Actions 仍是 Runner 未分配：runner_id=0、空 runner_name、steps=[]；日志不存在。状态仍 NOT_RUN，不把它归因于源码测试失败。
- 当前尚无本轮 RBZ Artifact；不得使用 immutable baseline RBZ 冒充本轮安装包。


### R3.4｜审核决定在选区重基后的丢失修复（源码补丁待回归）
- 发现 Vector P1 提交路径先把 KEEP SEPARATE 写入旧会话，随后重建选中笔画审核快照，导致 KEEP SEPARATE 决定丢失；有其他接触的单/多 junction 构建会被错误阻断。
- 新增共享 `TopologyReviewSession.apply_decisions`，在精确选区重基后按稳定 issue ID 重放 CONNECT / KEEP SEPARATE；冲突、未知 ID 和非法决定拒绝。
- Vector P1 提交改为先重建选区快照，再统一重放人工决定，避免审核记录与最终构建计划不一致。
- 新增单 junction、batch graph、冲突决定和未知 ID 回归案例。
- 本次提交后的 GitHub Runner / 完整 Ruby-Python 套件及 SketchUp 2026 宿主验收仍须独立确认；不得将源码写入视为测试通过。


### R3.4 统一决策回放补充
- Group/Component Recovery 与 Vector P1 现在共用 `TopologyReviewSession.apply_decisions` 重放稳定 issue ID 决定；Group Recovery 仍只允许 KEEP SEPARATE，不因此开放跨笔画焊接。
- 单 junction 与 batch graph 回归现已真实排除一个无关笔画，再用原 issue ID 重建选中集合，验证 CONNECT / KEEP SEPARATE 决定不会丢失。
- 新增 JunctionDecisions snapshot 输入兼容测试，以及 3D CONNECT 拒绝测试。


### R3.5｜三维端点—线段间隙审核门禁补齐（源码补丁待回归）
- 发现 `spatial_endpoint_to_segment_gap` 已由 3D 分析器生成并有中文标签，但遗漏在 `JunctionDecisions::REVIEW_REQUIRED`，可能绕过矢量导入的逐项人工审核。
- 将该类型加入强制审核集合；保持不在 CONNECTABLE 中，只允许 KEEP SEPARATE。
- 新增完整回归：三维端点到线段内部近接、未审核阻断、CONNECT 拒绝、KEEP SEPARATE 通过及共享审核会话回放。
- RBZ 构建器新增源码交叉门禁：自动提取 3D 分析器全部 spatial issue types，逐项核对 REVIEW_REQUIRED，并确认没有任何 3D 类型进入 CONNECTABLE。
- 完整 Ruby/Python Runner 与 SketchUp 2026 实机仍待实际执行；当前不得核销为 PASS。


### R3.6｜二维精确端点的默认分离例外确认（源码修正待回归）
- 复核确认 `aligned_endpoints_not_welded` 是有意的安全例外：默认保持两个端点分离，不执行几何修改；因此不要求用户必须按 K。
- 保留该类型在 CONNECTABLE 中；只有用户主动选择 CONNECT，才生成显式批准记录并进入 R83 原生连接计划。没有批准时 `prepare_reviewed` 必须拒绝。
- 恢复其不属于 REVIEW_REQUIRED 的设计，并新增回归验证：默认 undecided 仍保持分离、未批准不能构建、明确 CONNECT 后 degree=2 原生计划、KEEP SEPARATE 也可记录。
- RBZ 构建器现检查：其余二维歧义类型必须进入 REVIEW_REQUIRED；该精确端点例外必须保持“非强制审核 + 可显式 CONNECT”；全部 9 类三维问题必须强制审核且不得 CONNECT。
- GitHub Actions 当前仍未启动任何步骤；完整单测、RBZ 构建和宿主验收保持 NOT_RUN。


### R3.7｜实机清单、宿主脚本与构建身份统一
- SketchUp 2026 宿主脚本新增二维精确端点默认分离/显式 CONNECT 原生 Vertex 回读，以及三维端点—线段间隙强制 KEEP SEPARATE / 禁止 CONNECT 案例。
- 第一轮实机清单增加 R3.4 决策重基、R3.5 3D 间隙、R3.6 精确端点例外和构建证据完整性步骤。
- RBZ 构建身份增加完整 Ruby/Python 测试文件 SHA-256 清单、宿主验收脚本 SHA-256 和清单 SHA-256，便于核对安装包与验收证据属于同一提交。
- 这些是新增的验收覆盖，不代表已执行；GitHub Runner 仍未启动任何步骤，RBZ Artifact 与 SketchUp 2026 实机结果继续保持 NOT RUN。


### R3.8｜Group Recovery 宿主回读修正与 manifest 对齐
- 修复 SketchUp 2026 宿主脚本 Group Recovery 回读循环中的未定义 `output_edge` 变量，统一使用当前循环 Edge。
- 新增断言：输出 Edge 存储的 persistent_id 必须等于真实 `edge.persistent_id`；最近来源 Edge hint 必须属于完整来源 Edge ID 集合。
- 实机清单同步增加输出 ID 与来源 hint 的核验步骤；不把最近中点 hint 误称为严格一对一映射。
- 外部 manifest 补齐二维默认分离例外字段，与嵌入式 BUILD-IDENTITY 的审核门禁记录保持一致。
- 尚未执行宿主脚本；Runner 分配阻断仍在，不能将脚本修正记为实机 PASS。


### R3.9｜DXF 来源追溯链与跨文件句柄隔离（源码已收束，CI/宿主验收待执行）
- VectorPaths 将 DXF Entity Handle、实体类型、解析线段序号、原始 source_geometry 和源文件 SHA-256 贯穿到拟合子项。
- LINE 与全直线 LWPOLYLINE 的线段可精确对应单条输出 Edge；Bulge/ARC/CIRCLE 采用明确的 ArcCurve 组件级多对多映射，不伪称一对一。
- 导入父群组、导入 Edge、R8.3 native graph 和 Group Recovery 均保存来源 segment → SketchUp Edge persistent_id 映射。
- Group Recovery 同时保存 imported Edge ID 与 recovered output Edge ID；最近中点匹配只作为独立 hint，并记录真实输出 Edge persistent_id。
- 来源文件 SHA-256 纳入段身份键，避免不同 DXF 文件重复使用相同 Entity Handle 时发生串线；新增 document-scoped handle index。
- 构建脚本增加 provenance 契约检查；纯 Ruby 与 SketchUp 2026 宿主用例已补充，但 Runner 尚未启动，宿主尚未执行，均保持 NOT RUN。

- Group Recovery 的来源句柄索引改为随源 Edge 快照一次性聚合，避免按 handle × source Edge 重复解析 JSON 的 O(n²) 扫描；段映射仍按 source document SHA-256 + handle + type + segment index 去重。

### CI 执行状态补记
- 当前集成提交：74840bfe55e71332bfe1a4e8b6a810bf02d89497；PR #8 仍为 Draft。
- Actions push / PR 作业记录存在，但 job step 数为 0，日志 Blob 与 artifacts 均不存在；不能把该状态当成源码测试失败，也不能当成测试通过。
- 已对 PR workflow 进行一次失败作业重跑，重跑后仍无可读步骤/制品。CI 执行层恢复前，Ruby/Python 回归和 RBZ 构建保持 NOT RUN。

- 最新 push / PR 执行记录：47055530057、47055530125、47055537020、47055537023。四组 workflow job 均无 step 记录；最新 R83 run 47055537020 无 artifacts，日志 Blob 不存在。结论仍是 CI 执行层未进入测试步骤，不可据此核销源码测试。
