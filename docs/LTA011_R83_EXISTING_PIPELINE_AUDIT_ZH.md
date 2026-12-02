# LTA-011｜R83 现有 DXF / 拓扑链路源码审计

- 日期：2026-12-03
- 唯一产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 审计源码起点：`c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`
- 审计性质：源码静态审计；未执行 Windows SketchUp 2026 实机操作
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

文件：`lines_to_arcs_3_vectorp1_round3_geom_test/tools/vector_p1_extract.py`

当前可见 `dxf_extract`：
- LINE → line
- ARC/CIRCLE → 若干 `elliptical_arc` 记录（圆弧以 rx=ry 表示）
- LWPOLYLINE → line 或由 Bulge 推导的 `elliptical_arc`
- 读取 `$INSUNITS`；映射英寸、英尺、毫米、厘米、米等常见单位；单位为 0 时不推断毫米宽度
- 排除关闭/冻结图层和不可见实体
- 读取图层、颜色、原始边界，生成 `lta-vector-paths-v1` JSON
- 对非 WCS 法向 ARC/CIRCLE、非平面 LWPOLYLINE、Z 非零 LINE 采取拒绝策略
- 当前可见代码对传统 POLYLINE、INSERT/Block、ELLIPSE、SPLINE 未形成完整支持证据；不得宣称全实体覆盖

已有测试文件：
- `tests/test_vector_p1_extract.py`
- `tests/test_round3_geometry_boundaries.py`

已存在测试样本：DXF circle、arc、LWPOLYLINE bulge、line、非平面拒绝、未知实体拒绝、关闭/冻结图层、单位缺失、非 WCS 法向拒绝。测试脚本存在不等于当前 feature branch/本轮 CI 已实际执行通过。

## 3. 发现的核心语义损失

文件：`lib/lines_to_arcs3/vector_paths.rb`

- `validate_payload!` 只接受 `lta-vector-paths-v1`。
- `vector_points` 将 line、cubic、elliptical_arc 统一转成点链。
- `sample_elliptical_arc!` 将 DXF 圆弧（即使 rx=ry）离散为点。
- `fit_strokes` 随后将点链送入 HybridEngine，尝试重新识别 line/arc/closed_circle。

结论：现有流程可以“DXF 圆弧 → 采样折线 → R83 拟合 → 原生 ArcCurve 候选”，但未证明直接保留原始 ARC/CIRCLE 的精确实体语义。此流程可能引入不必要的离散化与重新拟合误差。BATCH 03 应增加 analytic circular_arc 语义分支，优先直接构造精确参数证书；只有来源语义丢失或几何被人工修改时，才回退 Hybrid 拟合。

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
- 当前提交入口只接受恰好一个 CONNECT 请求。
- 仅连接两条开放 stroke；要求同一 Z 平面。
- 当前仅允许被识别为直线的连接对象，禁止静默替换原生 ArcCurve。
- 每条输入最多 300 段；有端点/交点参数、共享顶点度数、Edge 数和回读检查。
- 未支持多连接组件、多个独立 junction 的原子事务与拓扑全局一致性。

结论：已有拓扑审核基础可复用；本轮主要扩展“多连接图计划 + 连通组件构建 + 全局度数/回读验证”，不是重写交叉检测器。

## 5. 已导入 SketchUp Group 的恢复路径

文件：`integration/sketchup_collector.rb`
- `collect_selection` 能接收 Edge、Group、ComponentInstance，并递归遍历组/组件定义，记录 transform/path。
- 当前 collector 主要服务于所选边链拟合；有 Face boundary、branch、unselected junction、native arc、partial curve 等保护。
- 尚未证明它与矢量导入的 `TopologyReviewSession/JunctionDecisions/R83NativeTopology` 共用同一组 records、预览与事务入口。
- 不能将 collector 能读取 Group 误写成“已完成第三方 DXF 导入群组自动焊接”。

新增路径应独立建立 ImportedGroupRecoveryCommand/Session，先只读收集、候选预览，再复用拓扑与构建服务；默认不修改组件定义，不遍历未选中的整个模型。

## 6. 属性与来源追溯

现有矢量导入在 Group/Stroke 上写入 source filename/hash、format、page、layer、color、path、calibration、topology decisions、error certificate 等属性。应保留并扩展：
- DXF entity handle / owner block / INSERT path（目前 source_path 主要为枚举索引，需补稳定 handle）
- 原始 DXF entity type、原始坐标/单位、OCS/WCS 变换
- weld mapping、原始端点与最终端点、移动距离和人工决定
- 输出 SketchUp entity persistent_id 与 source handle 映射

## 7. 优先级判定

| ID | 发现 | 分类 | 优先级 |
|---|---|---|---|
| LTA011-AUD-01 | DXF 入口和 parser 已存在，不能重复开发 | DESIGN_FACT | P0 计划约束 |
| LTA011-AUD-02 | DXF ARC/CIRCLE 先被离散，再由 Hybrid 重新拟合 | CONFIRMED_ARCHITECTURE_LIMIT | P1 |
| LTA011-AUD-03 | R83 一次仅允许一个原生 junction | CONFIRMED_LIMITATION | P1 |
| LTA011-AUD-04 | 手动 endpoint snap 仅支持开放 stroke，且 0.10 mm 上限 | CONFIRMED_LIMITATION | P1 |
| LTA011-AUD-05 | 已导入 Group 尚未接入矢量拓扑审核闭环 | RISK_UNVERIFIED | P1 |
| LTA011-AUD-06 | DXF POLYLINE/INSERT/ELLIPSE/SPLINE 覆盖证据不足 | RISK_UNVERIFIED | P1/P2 |
| LTA011-AUD-07 | DXF source handle 与 SU persistent_id 映射未证明完整 | RISK_UNVERIFIED | P2 |
| LTA011-AUD-08 | 真实 SketchUp 2026 Windows 端到端导入/焊接/回读未执行 | NOT_RUN | P0 验收门禁 |

## 8. 下一批实际编码顺序

1. 先加回归锁定现有正式入口和当前行为，不更换 UI。
2. 将 DXF parser 产物保留为带解析参数的 analytic path；补 circular_arc 类型及旧 schema 兼容。
3. 为 VectorPaths 增加解析语义优先的 analytic conversion；解析精确、无人工位移的圆弧直接构造 R83 native fit result，不再无条件采样后重拟合。
4. 保留 cubic/ellipse/general polyline 的现有有证书离散路径。
5. 在独立支线设计多 junction graph plan；先对两个以上 CONNECT 的现有失败建立最小反例，不能简单删除 `requests.length==1` 限制。
6. 新增第三方导入 Group Collector / Recovery Session，复用拓扑分析和安全预览，但保持独立事务上下文。
7. 每个改动必须增加真实调用入口回归；Mock 不能只返回成功值，必须兑现源文件哈希、JSON、Entities、事务和回读副作用。

## 9. 证据边界

本报告基于指定 Git Commit 的源码读取。未执行 Python 单测、Ruby 单测、GitHub Actions、SketchUp Windows 实机或最终 RBZ 构建。所有运行证据当前为 NOT_RUN。不得把源码存在、测试文件存在或历史记录中的 PASS 当作本轮通过。
