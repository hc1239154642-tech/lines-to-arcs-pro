# LTA-011｜R83 现有 DXF / 拓扑链路源码审计

- 日期：2026-12-03
- 唯一产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 初始审计源码起点：`c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`
- R1 实施检查点：`248a3af4175724f277e62de8acb5a30fc275a1bb`
- 审计性质：源码静态审计 + 本地独立几何逻辑夹具；未执行仓库完整单测或 Windows SketchUp 2026 实机操作
- 状态词：SOURCE_PRESENT / WIRED / PARTIAL / NOT_RUN

## 1. 真实用户入口已存在

R83 `loader.rb` 注册：
- `导入矢量 PDF／SVG／DXF`
- Handler：`VectorImportP1Commands.import_vectors`
- 加载：`integration/vector_p1_command.rb`

调用链：
`loader.rb → VectorImportP1Commands.import_vectors → extract → tools/vector_p1_extract.py → VectorPaths.validate_payload! → VectorPaths.calibration → VectorPaths.fit_strokes → TopologyReviewSession / JunctionDecisions → VectorImportP1PreviewTool → VectorPDFPreviewTool.commit → SketchUpBuilder / R83NativeTopology`

结论：DXF 导入不是从零开发；正式菜单/工具栏入口和解析调用链均 SOURCE_PRESENT / WIRED。实际运行状态仍 NOT_RUN。

## 2. DXF parser 已有能力

文件：`r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/tools/vector_p1_extract.py`

当前 R83 `dxf_extract`：
- LINE → line，并保留原始端点。
- ARC/CIRCLE → `circular_arc` 语义段；CIRCLE 当前拆成四个 90° 子段，但保留原始中心、半径、起止角/扫掠和源实体 handle。
- LWPOLYLINE → line 或 `circular_arc` Bulge；保留原始 Bulge 正负值、顶点索引、源 handle。
- 每个 stroke/segment 保留 `source_handle`、`source_entity_type`、`source_entity_segment_index`；新增 `source_geometry` 保存坐标变换前的原始几何参数。
- 读取 `$INSUNITS`；映射英寸、英尺、毫米、厘米、米等常见单位；单位为 0 时不推断毫米宽度。
- 排除关闭/冻结图层和不可见实体；读取图层、颜色、原始边界，输出 `lta-vector-paths-v1` JSON。
- 对非 WCS 法向 ARC/CIRCLE、非平面 LWPOLYLINE、Z 非零 LINE 采取拒绝策略。
- 可见 TEXT/MTEXT/DIMENSION 以 LTA-012 pending 错误拒绝；POINT 计数后忽略。传统 POLYLINE、INSERT/Block、ELLIPSE、SPLINE 尚无完整支持证据，必须明确拒绝，不得宣称全实体覆盖。

已有测试文件：
- `tests/test_vector_p1_extract.py`
- `tests/test_round3_geometry_boundaries.py`

已存在测试样本：DXF circle、arc、LWPOLYLINE bulge、line、非平面拒绝、未知实体拒绝、关闭/冻结图层、单位缺失、非 WCS 法向拒绝。测试脚本存在不等于当前 feature branch/本轮 CI 已实际执行通过。

## 3. DXF 圆弧语义损失：R1 已实现首轮修复

文件：`lib/lines_to_arcs3/vector_paths.rb`

- `lta-vector-paths-v1` 向后兼容；新增 `circular_arc` 分支，不更换公共 schema。
- `vector_points` 仍生成预览/拓扑分析用点链，但对原生 DXF 圆弧不再把这条点链送入 Hybrid 重新拟合。
- `analytic_circular_fit` 只在整条 stroke 全部为同一圆心/半径、连续、同向的 `circular_arc` 段时成立；直接输出 R83 `:arc` / `:closed_circle` fit 结果，保留圆心、半径、法向、扫掠和端点锁定。
- CIRCLE 的四个四分之一段可合并为一个原生整圆候选；Bulge 正负方向会映射到相反法向。
- 预览点链的离散误差与原生几何误差分开记录；原生 ArcCurve 输出时不把预览弦误差计入源几何误差。用户强制退回采样 Edge 时，必须将预览弦误差重新计入 0.10 mm 总预算。
- 解析参数有浮点安全余量，但未使用形式区间算术；宿主回读仍是必须的独立门禁。

仍未解决：混合 LINE+ARC 的复合 stroke、一般椭圆/Bezier、非平面 OCS、INSERT 变换不能宣称已保留为精确原生圆弧；不满足 analytic 条件的路径仍走原 Hybrid/有证书采样流程。

## 4. 现有拓扑审核与连接限制

### 4.1 TopologyReview
文件：`lib/lines_to_arcs3/topology_review.rb`
- 2D 平面分析；要求所有点 Z 一致。
- 识别 crossing、T-junction、vertex crossing、vertex T-junction、self-intersection、collinear overlap、endpoint gap 等。
- 有空间网格/配对上限，超限拒绝完整分析，不静默跳过。
- 交叉点不等于已焊接；现有分析本身不创建共享 SketchUp Vertex。

### 4.2 TopologyReviewSession
文件：`lib/lines_to_arcs3/topology_review_session.rb`
- 只支持开放 stroke 的端点对端点手动对齐。
- 当前单次 snap 最大 0.10 mm；累计源点位移也不得超过 0.10 mm。
- 修改后调用 HybridEngine 重新拟合并重新核算预算。
- 不支持跨独立 SketchUp Group 的原生顶点焊接。

### 4.3 JunctionDecisions
文件：`lib/lines_to_arcs3/junction_decisions.rb`
- 已支持多个 issue 逐项选择 KEEP SEPARATE / CONNECT。
- CONNECT 仅允许指定的交叉/T/顶点接触类型；端点间隙必须先显式 snap 再重分析。
- 这是决策记录，不代表最终模型已创建共享顶点。

### 4.4 R83NativeTopology
文件：`lib/lines_to_arcs3/r83_native_topology.rb`
- 保留单 junction 的既有 `prepare/write!` 路径。
- 新增 `prepare_batch` / `write_batch!`，允许一次提交多个显式批准的 CONNECT 请求；单一 source stroke 可以参与不同 stroke-pair 的多个 junction。
- batch graph 当前上限：64 个 junction、64 条 source stroke、10,000 条输出 Edge；每条输入 stroke 仍受 300 段限制。
- 仍要求同一 Z 平面；连接源对象必须是直线候选，或用户明确将源曲线退回采样 Edge 并承担其离散误差；不得静默替换原生 ArcCurve。
- 全局图拒绝同一 stroke pair 的多个接触、重合的独立 junction，以及被纳入同一 batch graph 的未批准/KEEP SEPARATE 接触。
- 所有连接 stroke 在一个独立 SketchUp Group 中创建；逐 junction 核验共享 Vertex/degree，并逐 Edge 回读，失败由父导入事务回滚。
- 以上为源码实现与纯 Ruby 逻辑夹具；真实 SketchUp Vertex/Face/事务结果尚未 HOST_VERIFIED。

结论：多 junction 计划与事务入口已从单连接扩展为受控 batch graph；复杂多路同点 junction、同一 stroke-pair 多接触、非平面连接仍明确拒绝。

## 5. 已导入 SketchUp Group 的恢复路径

文件：`integration/sketchup_collector.rb` + `integration/sketchup_tool.rb` + `integration/sketchup_builder.rb`
- `collect_selection` 原本已能接收 Edge、Group、ComponentInstance，并递归遍历组/组件定义，记录 transform/path。
- R1 新增正式中文命令「恢复已导入群组曲线」和 `Commands.preview_imported_groups`；普通 Edge 入口与 Group/Component 入口分开，避免误操作。
- 两种入口共用只读 `preview_collected`、既有 `PreviewTool` 和 `replace_batch_transactionally`；预览前收集世界坐标，构建时使用记录的逆变换回写原 Entities。
- Group 容器和实例变换保留；转换只替换目标群组内部的 Edge，不 explode、不删除 Group。
- `PreviewTool` 记录原始选区容器 identity，提交后重新选择 Group/Component；源几何快照在事务前复验。
- 新增 `assert_mutation_context_safe!(entities, path:)`，沿 active_path + nested Group/Component path 检查 shared/live/procedural ComponentDefinition，避免 nested Group 的 Entities#parent 是 Group 而漏掉外层共享组件。
- SketchUp 2026 Host Acceptance 新增 Group 内 ArcCurve 事务恢复、变换保持、属性保留和 nested shared ComponentDefinition 拒绝案例；尚未在真实宿主执行。
- 这不是“第三方 DXF 导入群组自动焊接”；当前入口是对用户选定 Group/Component 中断线 Edge 链进行曲线拟合恢复，复杂拓扑仍受 Collector 保护规则约束。

## 6. 属性与来源追溯

现有矢量导入在 Group/Stroke 上写入 source filename/hash、format、page、layer、color、path、calibration、topology decisions、error certificate 等属性。应保留并扩展：
- DXF entity handle 与 entity type 已进入 stroke/segment；原始坐标、圆心、半径、角度、Bulge 正负值和顶点索引保存在 `source_geometry`。
- `source_path` 数字索引仍保留作 UI/兼容标识；owner block / INSERT path 因尚未支持块递归，仍未实现。
- weld mapping、原始端点与最终端点、移动距离和人工决定仍需扩展到统一持久化证书。
- 输出 SketchUp entity persistent_id 与 DXF source handle 的双向映射尚未证明完整。

## 7. 优先级判定

| ID | 发现 | 分类 | 优先级 |
|---|---|---|---|
| LTA011-AUD-01 | DXF 入口和 parser 已存在，不能重复开发 | DESIGN_FACT | P0 计划约束 |
| LTA011-AUD-02 | DXF ARC/CIRCLE 原先先离散再 Hybrid 拟合；R1 已增加同圆 analytic 直通分支 | PARTIALLY_FIXED_SOURCE_ONLY | P1 |
| LTA011-AUD-03 | 原生拓扑连接已增加受控 batch graph；复杂多路同点/同对多接触仍拒绝 | PARTIALLY_FIXED_SOURCE_ONLY | P1 |
| LTA011-AUD-04 | 手动 endpoint snap 仅支持开放 stroke，且 0.10 mm 上限 | CONFIRMED_LIMITATION | P1 |
| LTA011-AUD-05 | 已新增选定 Group/Component 曲线恢复入口与事务路径；宿主验收尚未执行 | PARTIALLY_FIXED_SOURCE_ONLY | P1 |
| LTA011-AUD-06 | DXF POLYLINE/INSERT/ELLIPSE/SPLINE 覆盖证据不足 | RISK_UNVERIFIED | P1/P2 |
| LTA011-AUD-07 | DXF source handle 与 SU persistent_id 映射未证明完整 | RISK_UNVERIFIED | P2 |
| LTA011-AUD-08 | 真实 SketchUp 2026 Windows 端到端导入/焊接/回读未执行 | NOT_RUN | P0 验收门禁 |

## 8. 下一批实际编码顺序

1. 先加回归锁定现有正式入口和当前行为，不更换 UI。
2. R1 已完成 analytic circular_arc parser/VectorPaths 直通及多 junction graph 初版；下一步补复合 LINE+ARC 路径语义和精确曲线交点处理。
3. 继续穷举/二分验证多 junction graph 的端点替换、同段多 split、多个 source stroke、未批准接触和 Edge 回读。
4. 对新增「恢复已导入群组曲线」执行 SketchUp 2026 实机验收：Group/Component、嵌套变换、共享定义保护、ArcCurve 回读、Undo/Redo、保存重开。
5. 为 source handle → SketchUp persistent_id 建立双向 provenance。
6. 将群组恢复与矢量拓扑审核服务进一步统一；当前尚未把 Group Recovery 与 JunctionDecisions/R83NativeTopology 的连接图决策合并。
7. 补充真实 DXF 实体样件和跨文件回归；CI Runner 修复后执行完整 Python/Ruby 测试。
8. 每个改动必须增加真实调用入口回归；Mock 不能只返回成功值，必须兑现源文件哈希、JSON、Entities、事务和回读副作用。

## 9. R1 实施后证据边界

- 新增回归文件：`tests/test_r83_dxf_analytic.py`、`tests/r83/test_r83_vector_paths_analytic.rb`；并扩展 `tests/r83/test_r83_regressions.rb`。
- 本地执行了独立 Python DXF 参数/来源几何逻辑夹具与 Ruby 解析/圆弧方向/多 junction 规划逻辑夹具，均 PASS；这些是复制自本轮修改的逻辑片段，不等于完整仓库测试。
- 对真实 GitHub Actions 提交 `248a3af4175724f277e62de8acb5a30fc275a1bb`，Push 与 PR 两类 workflow 均被触发，但所有 Job 的 `runner_id=0`、`steps=[]`、无 runner_name，属于 RUNNER_NOT_STARTED；不能标为代码测试失败，也不能标为 PASS。
- 未执行完整 Python unittest、完整 R83 Ruby Minitest、真实 SketchUp 2026 Windows 实机或最终 RBZ 构建。以上保持 NOT_RUN。

不得把源码存在、测试文件存在、局部逻辑夹具 PASS 或 runner 分配失败当作宿主验收通过。


## 10. R1 Group Recovery 源码补充

R1 新增用户入口「恢复已导入群组曲线」，允许用户选中一个或多个 SketchUp Group/ComponentInstance，在预览后恢复其中可识别的折线曲线。

- 不是重新导入 DXF，也不要求原始 DXF 文件。
- Group/Component 容器保留；通过 Collector 取得世界坐标，构建时按原实例变换逆变换回写目标 Entities。
- 共享/实时/程序化组件定义沿完整 active_path + nested path 检查；共享定义默认拒绝，要求用户先 Make Unique。
- 预览时不修改模型；提交复用单一批量事务、源几何快照和属性回写。
- 提交后重新选择原 Group/Component，避免在根编辑上下文中错误选择嵌套 Edge。
- 新增 Host Acceptance 用例，但宿主尚未执行，状态 SOURCE_PRESENT / NOT_HOST_VERIFIED。
- 该功能当前处理可识别的 Edge 曲线链；复杂拓扑连接、T/X 交叉、分支和面边界仍由 Collector 保护，不自动焊接。


## 11. R1 后续增量：混合多段线与 SketchUp 来源追溯

- 新增 `analytic_line_fit` / `analytic_composite_fit`：含 LINE + Bulge ARC 的 DXF 多段线路径按顺序输出原生 line/arc composite，不再把整条路径采样后统一 Hybrid 重拟合。
- 同圆同向的相邻圆弧段合并为一个 ArcCurve 候选；不同圆或方向变化分段输出；不连续、半径/圆心不一致和闭合不成立时拒绝。
- Builder 对 composite 子段分别执行现有 0.10 mm 误差预算和原生构建。
- 新增 Python 实际 DXF LWPOLYLINE 混合直线/Bulge 测试及 Ruby composite 逻辑测试。
- SketchUp Builder 在源 Edge 删除前保存 `persistent_id`，为输出 Edge 写入 `lta-r83-sketchup-provenance-v1`：完整源 Edge ID 列表、Group/Component 路径 ID、变换矩阵、坐标框架、几何类型和最近中点来源提示。最近中点仅为提示，不宣称精确一对一映射。
- Host Acceptance 新增来源 Edge ID 集和 Group ID 回读断言；宿主未执行，仍 NOT_HOST_VERIFIED。



## 12. R1 混合 Composite 最终门禁修复

发现并修复一个上下游接口不一致：R83 Builder 已可构建 `:composite`，但 `VectorPDFPreviewTool#assert_native_result!` 仍只接受 `:line` / `:arc` / `:closed_circle`，会在 Composite 创建后拒绝提交。

修复内容：
- Composite 最终验收检查全部输出 Edge 有效。
- ArcCurve 数量必须等于 Composite 中 ARC/CIRCLE 子段数。
- 每个 LINE 子段必须能唯一匹配一个输出 Edge 的两个端点。
- 导入确认统计按 Composite 子段统计圆弧与直线，失败/源折线数按未接受路径统计。
- 新增 SketchUp 2026 Host Acceptance：VectorPaths 解析混合 LINE+ARC，Builder 创建原生输出，再执行最终导入验收器。

当前状态：源码和 Host Acceptance 测试已提交；SketchUp 实机未执行，HOST_NOT_VERIFIED。


## 13. R1 来源 Handle → SketchUp persistent_id 追溯闭环（源码已接通，宿主未验收）

- `VectorPaths.fit_strokes` 对每条路径保留 source entity handles、entity types 和 segment indices；即使走 Hybrid fallback，也从原始 stroke/segments 回填来源信息。
- `VectorPDFPreviewTool.write_stroke_provenance!` 在每条矢量笔画 Group 和输出 Edge 上写入来源 handle/type/segment index；Group 同时记录输出 Edge persistent_id 列表，映射范围明确标为 source_stroke。
- `R83NativeTopology.prepare` 与 `prepare_batch` 将来源信息带入连接图；单 junction 与 batch graph 输出 Edge 均记录 source stroke/handle，输出 Group 保存 handle → output Edge persistent_id 映射。
- Group Recovery 复制上游 Edge 属性时保留原 DXF handle 字段，并追加完整 source Edge persistent_id 集、Group/Component path IDs、变换矩阵和最近中点来源提示；上游 schema 独立保留。
- 新增 Host Acceptance：单 junction handle 映射、多 junction graph handle 映射、混合 Composite 输出 Edge ID、Group Recovery 上游 handle 继承。
- 该链路目前 SOURCE_PRESENT / WIRED；真实 SketchUp 2026 运行尚未执行，仍 NOT_HOST_VERIFIED。



## 14. R1 DXF Handle / persistent_id 双向追溯实现补充

- 普通矢量 stroke：Group 写入 source handles/types/segment indices 与输出 Edge persistent_id 集；每个输出 Edge 写入同一 source-stroke 级 handle 元数据。
- 单 junction / batch graph：拓扑计划带入 source_provenance；每个重建 Edge 写入来源 stroke index、source handles/types；native 输出 Group 写入 handle → output Edge persistent_id 映射。
- Group Recovery：输出 Edge 保留上游 DXF handle 字段，同时写入原 SketchUp source Edge persistent_id 集、Group/Component path IDs、transform；上游 schema 保存到 `upstream_schema`。
- 明确映射边界：这是 source-stroke 级一对多关联，不声称 DXF 子段与 SU 输出 Edge 一一对应；nearest-midpoint 仅作为边级来源提示。
- 新增 Host Acceptance：单 junction 和 batch graph handle 映射、mixed composite stroke output Edge ID、Group Recovery 上游 DXF handle 继承。
- 源码已接通；上述 SketchUp Host Acceptance 未执行，仍 NOT_HOST_VERIFIED。


## 15. R2 统一拓扑审核会话

新增 `TopologyReviewSession`，统一 Vector Import 与已导入 Group/Component Recovery 的只读拓扑审核输入和证据格式：
- 标准化 points/closed/source identity，统一计算 SHA-256 输入快照。
- 水平共面输入调用原有 TopologyReview，issues 生成稳定 ID。
- 3D 非水平共面输入明确标记 `not_applicable_3d`；异常/超限标记 `blocked`；不允许将其标记为 review PASS。
- 支持按 issue ID 记录人工批准意图，批准不等于自动焊接。
- 两类 Preview 共用审核摘要和 stale-input 检查；确认前后重新验证指纹。
- PDF 导入把共享审核报告并入 topology_review_json，旧字段不覆盖。
- 新增 Ruby 单测并加入 R83 workflow。


## 16. R2.1 人工批准门禁与 NativeTopology 对接

- 新增 `TopologyReviewSession.approved_issue!`，只返回存在于当前 session 且已明确批准的 issue。
- 新增 `R83NativeTopology.prepare_reviewed`：验证 session 指纹、批准记录和其他同 stroke-pair 问题，再进入既有几何 prepare。
- 未批准、未知 ID、输入快照失效全部在写入前拒绝。
- 保留原 `prepare` 低层兼容入口；统一审核流程应走 `prepare_reviewed`。
- 新增 Ruby 单测和 SketchUp 2026 Host Acceptance 纯逻辑用例。


## 17. R3 多支线合并审计（2026-12-03）

### 17.1 已合并内容
- R3 review bridge：共享审核会话与人工逐项决定、KEEP SEPARATE 审计、决定撤销后重新同步。
- R3 spatial review：只读 3D 空间分类，不进行 XY 投影或自动焊接。
- R3 test package：beta.12 R83 专用 TEST RBZ 构建器、SHA-256/manifest/BUILD-IDENTITY、第一轮宿主清单。
- 集成分支最新源码提交：`a955f983a4416bdc0836db9ddcbbdedd2d876c97`。

### 17.2 本轮审查发现并修复
1. 相邻折线回折会被 adjacency 规则跳过：2D/3D 均改为先识别正长度共线重叠，再忽略普通相邻公共顶点。
2. 3D 共线判断把毫米误差阈值用于角度量纲：改为无量纲 `PARAM_EPS`；最近线段平行判定改为 `sin²(theta)` 比较。
3. Batch graph 原先只阻止两端都属于连接图的未审核接触：改为任何一端触及待重建 stroke 都必须已批准或明确 KEEP SEPARATE。
4. Group Recovery 与 Vector P1 的问题分类改为中文，当前问题位置增加预览高亮；3D 连接请求明确拒绝。

### 17.3 验证状态
- 新增 2D/3D 回归用例已写入仓库：SOURCE_PRESENT / NOT_RUN。
- 最新 GitHub Actions jobs 均在 Runner 分配前失败：`runner_id=0`、空 runner、零 steps。
- 未将 Runner 故障标为源码 FAIL 或 PASS。
- 未完成完整 Ruby/Python 回归。
- 未完成 SketchUp 2026 Windows 实机验收。
- 未构建本轮 RBZ；现有旧 RBZ 不得用于核验 R3 源码。

### 17.4 审计结论
R3 的源码接线和测试用例已进入统一集成分支，但仍处于 `SOURCE_INTEGRATED / EXECUTION_BLOCKED`。本轮不能核销为质量验收通过。第一轮实机测试的前置条件是获得真实构建、身份校验完整的 R3 TEST RBZ。


## 18. R3 第二轮数值边界审查

### 发现
- 2D 线段拓扑曾把毫米距离阈值复用于无量纲相交参数和夹角判断；超长、近乎平行的线段可能漏掉真实内部交叉。
- 3D 最近线段使用 `aa*cc-bb*bb` 求角度分母；长近平行线段会因两个大数相减产生精度损失。
- 近乎平行的共线判定只检查第二条线段的起点，起点共线而远端偏离时可能误判共线重叠。

### 修复
- 2D 引入独立 `PARAM_EPS`，毫米距离仍由 `EPS` 控制。
- 3D 最近线段分母改为直接叉积平方 `|u×v|²`，并对非有限数值 fail closed。
- 2D/3D 共线重叠都检查被测线段两端到参考直线的距离。
- 新增超大坐标、近乎平行、内部交叉和远端偏离测试。

### 静态一致性核对
- 对 R83 loader、2D/3D kernel、session、decision gate、native topology、两种 UI、中文标签、构建脚本、CI 和测试清单执行 18 项静态接口核对：18/18 源码标记匹配。
- 此检查未执行 Ruby/Python 解释器，不能替代 CI 和实机测试。

### 执行状态
- 最新 GitHub Actions：R83 job、Python job、Ruby parse job 均 `runner_id=0`、空 runner、零 steps。
- 分类仍为 `RUNNER_NOT_STARTED / NOT_RUN`。
- 没有 RBZ、SHA-256、manifest 或 BUILD-IDENTITY 产物。
