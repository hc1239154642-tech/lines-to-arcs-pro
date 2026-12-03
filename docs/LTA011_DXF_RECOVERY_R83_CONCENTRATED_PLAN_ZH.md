# LTA-011｜DXF 导入、拓扑焊接与原生曲线恢复｜R83 集中开发计划

- 计划版本：R3.0（持续修订）
- 日期：2026-12-03
- 唯一产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 集成起点：`c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`
- 计划分支：`feature/lta011-dxf-recovery-r83`
- 交付级别：DEV → TEST-ONLY；SketchUp 2026 Windows 实机验收前禁止 Stable
- 执行方法：Software Development Audit Skill V1.8.2、V1.8 多支线调度、V1.8.1 测试夹具一致性、三轮 R1/R2/R3 审查

## 0. 第一性原则与完成定义

用户要解决的不是“把 DXF 线段连起来”，而是把 CAD 中有明确几何语义的对象，在 SketchUp 导入后恢复为正确、可编辑、可回读、可撤销的几何。

必须同时提供两条输入路径：

1. **原始 DXF 语义恢复（优先路径）**：直接解析 DXF 中的 LINE、ARC、CIRCLE、多段线 Bulge 等实体，保留实体身份、原始中心/半径/角度/法向/图层/颜色/单位；有原始语义时不得先把它退化成无属性折线再猜圆弧。
2. **SketchUp 已导入断线恢复（兼容路径）**：用户已经通过 SketchUp 或第三方插件导入 DXF，模型只剩分段 Edge 时，从选定群组/组件/Edge 读取真实拓扑，进行保守端点聚类、候选焊接、曲线识别和原生重建。

完成必须到用户真实入口：选 DXF / 选已导入群组 → 单位确认/图层过滤 → 预览焊接与恢复候选 → 确认 → 独立输出群组/事务 → ArcCurve/Curve/Edge 回读 → Undo/Redo、保存重开、原模型完整性。源码存在、模拟测试、构建成功均不能替代宿主验收。

## 1. 基线与现有资产核查结论

### 1.1 唯一基线

只允许从 beta.12 R83 代码与资源继续开发。保留中文界面、原工具栏图标、R83 Hybrid、端点 strict、0.10 mm 全链路误差预算、拓扑保护、SketchUp 原生构建与事务。不得将 beta.7 TEST 的入口、Ruby 命名空间、Builder 或 UI 整包覆盖进 R83。

### 1.2 已发现可复用资产

主线当前存在：
- `r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/tools/vector_p1_extract.py`：外部 Python 矢量解析器；当前 `dxf_extract` 已处理 LINE、ARC、CIRCLE、LWPOLYLINE（含正负 Bulge）、INSUNITS、图层可见性、颜色、边界及 JSON 输出。
- `tests/test_vector_p1_extract.py`：实际 DXF 样件测试，覆盖原生圆、弧、Bulge、直线和拒绝样本。
- `tests/test_round3_geometry_boundaries.py`：隐藏/冻结图层、单位缺失、非 WCS 法向等 DXF 边界样本。
- `docs/LTA011_阶段实施矩阵与质量门槛.md`、`docs/ARCHITECTURE_ZH.md`：已有矢量输入架构和阶段说明。

重要修正：当前 R83 loader 已正式注册「导入 PDF／SVG／DXF」，并 require `integration/vector_p1_command.rb`；该命令通过 `tools/vector_p1_extract.py` 调用 Python，读取 PDF/SVG/DXF，随后进入 VectorPaths、TopologyReviewSession、JunctionDecisions、R83NativeTopology 和 VectorImportP1PreviewTool。DXF 不是“R83 尚无入口”，而是“已有入口与基础流程，尚需核对 DXF 语义保真、拓扑焊接扩展及实机质量”。主线阶段矩阵称 DXF 尚未开发，与现有 R83 代码及测试存在文档滞后，必须更新状态，不能重复造入口。

### 1.3 R83 已有功能与真实边界（不是已验收项）

当前 R83 的 `VectorImportP1Commands` 已有文件选择、图层/颜色筛选、单位/比例标定、外部 Python 调用、源文件 SHA 校验、预览、拓扑审核、独立群组创建和诊断日志。现有 DXF parser 支持 LINE/ARC/CIRCLE/LWPOLYLINE Bulge，明确拒绝非 WCS 圆弧法向与非平面 OCS；未见传统 POLYLINE、INSERT/Block 递归、ELLIPSE、SPLINE 的完整解析证据。现有矢量预览支持手动端点对齐，`TopologyReviewSession` 将单次移动限制在 0.10 mm；`R83NativeTopology` 当前仅支持一个批准的 junction、两条开放直线笔画、同一 Z 平面及最多 300 段。现有功能是 SOURCE_PRESENT/WIRED，部分离线测试存在；Windows SketchUp 2026 HOST_VERIFIED 仍未证明。Python 依赖 ezdxf 不得未经许可与版本核验直接捆入 RBZ。

## 2. 公共契约先行（所有支线必须遵守）

### 2.1 CanonicalVectorDocument / CanonicalPath

输入适配器不得各自创建拟合器。统一输出以下概念字段：
- document：schema/version、source_sha256、source_format、单位状态、毫米转换依据、原始文件名、坐标系、WCS/OCS/块变换信息、警告与拒绝计数。
- path：稳定 source_id、handle/实体来源、layer、颜色、线宽/样式（能可靠读取时）、closed、原始拓扑、ordered segments、source provenance。
- segment：type（line / circular_arc / ellipse_arc / cubic / spline 等）、精确端点、控制点或解析参数、法向/平面、圆心/半径/起止角/有向扫掠、原始 Bulge。
- status：converted / preserved / rejected / requires_manual_review；任何路径都必须有终态，禁止静默丢失。

圆弧在公共契约中必须有明确 `circular_arc` 语义，不能因为旧 schema 使用 `elliptical_arc` 就把圆和椭圆混为一谈。保留原始 DXF 参数与变换前后坐标，支持追溯。

### 2.2 坐标和单位

- 明确区分 DXF WCS、实体 OCS、INSERT 块局部坐标、SketchUp 群组/组件局部坐标和世界坐标。
- INSUNITS 有值时映射并记录；INSUNITS=0、缺失或不受支持时必须要求用户明确选择单位，不得猜测。
- 统一在计算边界、距离、焊接容差和拟合前转换为 mm；禁止先算局部距离后混用单位。
- OCS/任意法向圆弧需正确转换为 WCS 3D 圆平面；不能正确证明时拒绝并报告，不可静默压平 Z。
- 非均匀缩放/剪切会把圆变成椭圆；禁止继续声称原生圆弧。可保留椭圆路径或要求人工处理。

### 2.3 焊接策略

焊接是拓扑操作，不是拟合操作。必须分成候选、预览、确认和提交：
- 精确重合点：可直接作为同一拓扑候选，但仍检查来源对象/群组边界。
- 近邻端点：依据用户明确容差产生候选；默认不擅自合并。提供绝对 mm 容差与相对尺度诊断，二者不可混用。
- 端点-线段内部：单独列为 T 连接候选；需分割目标边并复核面/邻接，不等同于端点焊接。
- 线段内部交叉：不自动焊接；显示交点并要求用户选择连接、跨越或保持独立。
- 重复/重叠线：独立检测，先比较几何和属性；不因坐标近似就静默删除。
- 分支度数 >2、闭环、多重连接和不同图层相交：保留拓扑语义，交由规则或人工确认。
- 保留原始端点、焊接映射、容差、拒绝理由和每次修改的 provenance。

## 3. 四个集中开发批次

批次不是例行小补丁交付。每批内部连续完成多个节点、测试、修复和检查点；除确需 Windows SketchUp 实测的单一 TEST-ONLY 候选包外，不制作中间安装包。

### BATCH 01｜源码归集、公共契约、DXF 解析器 R83 适配

目标：审查并补齐现有 R83 DXF 输入链，统一数据契约，不另造 DXF 导入入口，不碰 R83 Hybrid/Builder 数值核心。

支线 A — DXF Adapter（文件写入所有者：`integration/dxf_adapter.rb` 与新增 parser adapter 文件）
- 审查 `vector_p1_command.rb → vector_p1_extract.py → VectorPaths` 的完整生产调用链；对 parser 做函数级审计：输入安全、单位、可见性、实体类型、OCS、异常与性能。
- 将现有 `lta-vector-paths-v1` 扩展/映射为 R83 CanonicalVectorDocument；保留 source handle（当前若缺失则补充）、layer、颜色和原始参数，避免建立第二套并行 schema。
- 第一优先：核验并补强已支持的 LINE、ARC、CIRCLE、LWPOLYLINE Bulge（含有向扫掠和原始参数回读）；第二优先：POLYLINE、INSERT/Block 递归、ELLIPSE、SPLINE 的明确支持或拒绝。
- 正负 Bulge、跨 0° 圆弧、整圆、零长度、极大坐标、负比例、镜像、重复 Handle 均建立最小样例。
- 解析器和 Ruby 插件之间使用固定 JSON schema/version、输入/输出文件 SHA、唯一任务 ID；Python 进程失败不留下可被误读的旧 JSON。

支线 B — 来源与单位/坐标契约（公共契约唯一所有者）
- INSUNITS、用户覆盖单位、WCS/OCS、Z 标高、INSERT transform、轴向和 handedness。
- 对未定义单位停止比例推断；显示“单位未知”，用户选择 MM/M/IN/CM/FT 后重新预览。
- 非均匀变换、剪切和非平面数据采用明确的 ellipse/preserve/reject 分流。

支线 C — 真值夹具与解析器对抗测试（只读测试写集）
- 真实 ezdxf 生成样件 + 手工固定 DXF 文本样件双来源。
- 校验解析结果与 DXF 原始实体参数，不只校验 JSON 数量。
- 对缺失图层、隐藏/冻结、不可见、未知实体、损坏文件、超大文件、无单位和恶意输入做拒绝测试。

BATCH 01 退出条件：
- R83 现有「导入 PDF／SVG／DXF」正式入口读取 DXF 并输出可追溯 canonical 数据；旧 beta.7 独立插件入口不参与加载。
- 所有输入路径有状态，源对象数、解析数、忽略数、拒绝数可核对。
- 单位与坐标无猜测；DXF 原始圆弧保留解析语义。
- 解析测试与现有 R83 Edge 输入测试并存，旧 UI/图标/算法无退化证据。

### BATCH 02｜端点焊接、拓扑修复与双输入汇流

目标：将 DXF 矢量导入与用户已导入 SketchUp 群组的曲线恢复逐步汇入同一拓扑契约；避免重复建设两套几何内核。

支线 D — SketchUp Group / Component Recovery（R1 已接入源码）
- 复用现有 `SketchUpCollector`，正式增加「恢复已导入群组曲线」入口，不再另造重复 Collector。
- 支持选定 Group/ComponentInstance，记录完整实例路径和 transformation；预览阶段只读，确认后在原容器 Entities 内事务式替换 Edge。
- 保留 Group、Component、实例变换、图层/属性；共享/实时/程序化 ComponentDefinition 沿完整路径拒绝，要求 Make Unique。
- 已新增 SketchUp 2026 Host Acceptance 用例；实际宿主验收尚未执行。

支线 E — Endpoint Weld Engine
- 空间哈希/网格索引避免 O(n²) 全量端点配对；候选距离精确计算。
- 现有 `TopologyReview`、`TopologyReviewSession`、`JunctionDecisions` 保持独立审核；R1 已增加受控 `prepare_batch/write_batch!` 多 junction 图构建，但 Group Recovery 尚未接入这套连接图审核。
- 当前批量图允许同一 source stroke 参与不同 stroke-pair 的多个连接；同一 stroke pair 多接触、重合 junction、未批准接触和复杂多路同点仍拒绝。
- 手动端点移动仍受 0.10 mm 上限和误差预算约束；拓扑容差不得与拟合误差混用。
- 每次候选显示移动距离、源点/目标点、所属实体、图层、邻接度数和潜在分支影响。
- 焊接容差是拓扑容差，不等于 0.10 mm 曲线拟合误差；用户未给出容差时先提供诊断与候选，不自动写入。
- 任何会改变闭环、产生分支、连接不同语义对象或影响 Face 的候选默认人工确认。

支线 F — 拓扑真值和故障注入
- 端点端点、端点内部、内部交叉、T 字、X 字、近邻但不相连、不同 Z、重复线、闭环、分支、组件嵌套。
- 检查顶点度数、连通分量、边数、端点数、闭合性和几何位移；焊接前后生成拓扑摘要。
- 源群组只读保护；失败/取消后源 Edge、Face、属性和实例变换保持不变。

BATCH 02 退出条件：
- 两种输入路径进入同一拓扑契约；拓扑服务不自行做圆拟合。
- 所有焊接有预览、明确容差、可撤销记录；歧义连接不自动处理。
- 复杂度、内存和大图纸性能达到预设阈值；阈值先定义再实测。

### BATCH 03｜曲线语义恢复、R83 Hybrid 认证、原生构建

目标：优先保留 DXF 原始曲线语义；只有原始语义丢失时才进行拟合推断。

支线 G — Analytic Curve Reconstruction
- DXF ARC/CIRCLE/Bulge 直接恢复中心、半径、法向、起止角、扫掠方向和闭合状态。
- 原生解析证书与拟合证书分开记录；原始解析准确对象不必降级成采样折线再拟合。
- 多段线按每一段类型恢复 line + arc 的复合链；相邻段端点和切向连续性单独检查。
- 圆弧拟合仅用于已丢失 CAD 语义的 SketchUp Edge 链，进入 R83 Hybrid 与统一 0.10 mm 总误差认证。
- 不能通过误差/拓扑门禁的对象拒绝或 preserve，不放宽容差。

支线 H — Native SketchUp Builder Integration
- 原生圆弧输出 ArcCurve；整圆回读 ArcCurve；直线保留 Edge；多段线可组织 Curve；椭圆/Spline 依能力采用可编辑 Edge/Curve 近似并标注非原生 NURBS。
- 原生实体回读圆心、半径、法向、扫掠、端点、Edge 数和闭合性；ArcCurve 数量必须核验，零 ArcCurve 不得 PASS。
- 图层/颜色/线宽/材料/属性映射；保存 source_id 与 DXF handle provenance。
- 变换前后世界坐标一致；非均匀缩放/镜像/剪切不能假装是普通圆弧。

支线 I — Precision / Differential Tests
- 原始 DXF 解析参数与 SU 输出回读差分；端点、圆心、半径、法向、扫掠角、曲线方向、最大误差。
- 与 CAD 导出真值比对；比较直接 DXF 语义路径和 SU 已导入折线拟合路径，记录何时应优先使用哪条。
- 多段线复合、多个独立圆弧、整圆闭合、倾斜平面和极端角度样本。

BATCH 03 退出条件：
- 原生 ARC/CIRCLE 确实回读为 SketchUp ArcCurve；普通 Curve 不冒充 ArcCurve。
- 原始语义恢复与拟合推断分层，均有证书或明确拒绝原因。
- 0.10 mm 误差预算包含拟合、变换和 SketchUp 离散化，端点 strict。
- 模型保护、属性保留和事务回滚测试通过。

### BATCH 04｜正式 UI、批量处理、性能、实机与最终收束

目标：把能力接到用户真实操作入口，形成完整可用产品。

支线 J — DXF Recovery Workbench
- 中文入口：`DXF 曲线恢复`；沿用现有工具栏图标风格，不更换既有图标。
- 两种模式：`从 DXF 文件恢复`、`从已导入群组/选中 Edge 恢复`。
- 文件选择、单位确认、图层/颜色/实体筛选、焊接容差、预览、逐类统计、确认/取消、结果报告。
- 预览明确显示原始对象、焊接候选、分支/交叉、预计输出 ArcCurve/Curve/Edge 和拒绝项。
- 处理结果按源路径分组；保留原始导入群组，输出到独立命名 Group；成功回读后才允许用户选择替换源对象。

支线 K — Transaction / Undo / Persistence
- 一个 DXF 文件或一个导入群组作为明确事务边界；多文件/多页任务独立子事务。
- 中途创建失败、属性写入失败、提交失败、用户取消、目标模型/编辑上下文改变时安全回滚。
- Undo/Redo、保存关闭重开、组件实例、嵌套群组、已有 Face/Edge 和原模型属性回归。
- 不覆盖源文件，不自动删除原始导入群组。

支线 L — Scale / Performance / Compatibility
- 1k / 10k / 50k / 100k 实体级别性能；空间索引与批量处理；内存峰值和响应时间阈值预先制定。
- SketchUp 2024/2026 API 差异，Ruby 3.2；Windows 文件路径、Python 依赖检测、无 Python 环境明确报错。
- Python ezdxf 版本和许可审查；不擅自把依赖捆进 RBZ。明确安装/配置/故障日志。

BATCH 04 退出条件：
- 正式中文 UI 的两种入口都实际可用；不是只存在 Ruby API 或 CLI。
- 真实 DXF 导入、焊接预览、曲线恢复、原生回读、取消/回滚形成完整闭环。
- Windows SketchUp 2026 实机验收，兼容性范围按实际测试记录。
- Undo/Redo、保存重开、原模型保护、属性、图层、组件变换、压力测试通过。
- 完成三轮审查、六项清单、Git 归档、完整源码双归档和唯一 TEST 候选包。

## 4. 依赖 DAG 与并行调度

```mermaid
flowchart TD
  C[公共数据契约 / 来源身份 / 单位坐标] --> A[DXF 原始语义 Adapter]
  C --> D[SketchUp 已导入 Edge Collector]
  C --> T[真值夹具与测试基架]
  A --> N[统一 Canonical Document]
  D --> W[端点焊接与拓扑服务]
  N --> W
  W --> R[曲线语义恢复 / R83 Hybrid]
  N --> R
  R --> B[原生 ArcCurve / Curve Builder]
  B --> X[事务 / 属性 / 原模型保护]
  T --> A
  T --> W
  T --> R
  T --> B
  X --> U[中文工作台与批量入口]
  U --> H[SketchUp 2026 Windows 实机验收]
  H --> Z[最终三轮审查与 TEST 包]
```

实际调度原则：
- 先由唯一契约所有者完成 Canonical schema、单位、坐标、错误码、provenance、状态枚举。
- 契约冻结后，A、D、T 可在独立文件写集上并行；W 依赖 C/D；R 依赖 A/W；B 依赖 R；X 依赖 B；U 可先做 UI 结构与静态接线设计，但最终接线依赖服务接口。
- 同一共享文件、公共 Builder、主 loader、Ruby 注册入口、schema 和构建脚本必须单一写入所有者串行修改。
- 只有真实并发工具/隔离工作树同时运行才标 PARALLEL；同一模型交错推进标 SERIAL_ORCHESTRATION，不虚构多个 Agent。
- 每支线回收记录基线 SHA、文件写集、接口、测试命令、退出码、回退点；按 DAG 顺序合并，阶段集成立即跑公共契约、旧功能和跨模块回归。

## 5. 三轮集中审查与整改

### R1 — 根因、架构与最小闭环
- 归集已有 PDF/SVG/DXF 资产与 R83 代码，核对文件 SHA/依赖/许可。
- 找出旧 P1 与 R83 的重复入口、重复拟合器、重复 schema；明确复用/迁移/废弃，不双轨长期维护。
- 为 DXF 解析、单位、Bulge、OCS、焊接、拓扑、原生 ArcCurve 建立最小真值样本。
- 实现 BATCH 01 的核心闭环，修复实际入口缺陷。

### R2 — 穷举、二分、差分与故障注入
- 单位、坐标、实体类型、变换、拓扑组合穷举。
- 对每个失败样本做稳定谓词二分和最小化；保留首次失败证据。
- 焊接前后拓扑差分；解析参数与 SU 回读差分。
- 在几何创建后、删除源边后、属性写入时、提交时分别注入失败。
- 复核性能上限、超大 DXF、恶意文件、缺依赖和 Python 进程中断。
- 完成 BATCH 02/03 的跨模块合并回归。

### R3 — 对抗审查、旧功能、真实宿主与收束
- 独立挑战错误单位、伪圆弧、闭合错判、错误 OCS、负 Bulge、镜像、非均匀缩放、交叉误焊、Face 破坏和零产出假成功。
- 审查中文 UI、工具栏、旧 Edge/位图/PDF/SVG 功能、R83 拟合和旧项目兼容。
- 真实 SketchUp 2026 Windows 安装与用户操作；ArcCurve 回读、Undo/Redo、保存重开、原模型保护。
- 完成唯一 commit/tree 的构建身份、包内文件 SHA、RBZ 解压回读和完整源码双归档。
- 独立审查 Agent 未实际调用时标 SELF_REVIEW，独立审查 NOT_RUN；宿主未执行时维持 TEST-ONLY/BLOCKED。

## 6. 测试矩阵（最低覆盖，不是当前通过结果）

| 分类 | 样本/边界 | 必须验证 |
|---|---|---|
| DXF 基础实体 | LINE/ARC/CIRCLE | 端点、中心、半径、角度、法向、单位 |
| 多段线 | 正/负 Bulge、闭合、混合直线圆弧 | 有向扫掠、复合段、闭合拓扑 |
| 坐标 | WCS/OCS、任意法向、Z 标高、INSERT | 变换、平面、单位、拒绝策略 |
| 单位 | INSUNITS 0/1/2/4/5/6/14、用户覆盖 | mm 映射正确，不猜未知单位 |
| 图层 | On/Off/Frozen、颜色、实体不可见 | 过滤前后对象数和边界一致 |
| 复杂对象 | POLYLINE/ELLIPSE/SPLINE/INSERT | 明确支持或明确拒绝，不静默漏项 |
| 拓扑 | 端点近邻、T/X 交叉、重叠、分支、闭环 | 不误焊、候选可审、拓扑守恒 |
| SketchUp 导入 | 群组/组件/嵌套/非单位变换 | 世界坐标、实例定义和属性保护 |
| 原生输出 | ARC/CIRCLE/Curve/Edge | ArcCurve 数量及参数回读 |
| 故障 | 创建/删除/属性/提交/取消失败 | 回滚、源对象仍有效、Undo/Redo |
| 规模 | 1k/10k/50k/100k 实体 | 时间、内存、响应阈值 |
| 持久化 | 保存/关闭/重开 | 实体类型、几何、属性和来源 ID 保留 |

每个用例记录 fixture SHA、DXF 文件 SHA、Git commit/tree、命令、退出码、首轮结果、复测结果、宿主级别；MOCK 不冒充 HOST。

## 7. 六项迭代清单（每批必填）

1. 旧功能保护：R83 Edge、位图、已有 PDF/SVG 矢量、中文 UI、图标、Undo/Redo。
2. 新增功能：DXF 直接解析、导入群组焊接、曲线恢复、来源追溯。
3. 优化功能：空间索引、批处理、预览、增量/分组事务。
4. 缺陷根因：逐条绑定最小反例、代码位置、修复 diff、回归。
5. 风险遗留：单位未知、OCS/块变换、复杂实体、依赖许可、宿主差异。
6. 回归验收：T0 静态、T1 单元、T2 边界/故障、T3 影响域、T4 全量集成、T5 实机、T6 包。

## 8. Git 与交付策略

- 新功能在独立 R83 feature 分支开发；当前 R83 修复分支作为集成起点，不合并 main，不将 beta.7 P1 插件作为产品基线。
- 所有文件单一写入所有者；每次提交以最新 branch HEAD 对应 tree 为基底，使用 expected_sha 防止覆盖。
- 每批源码检查点；每轮结束保存 PROJECT-STATE、CONTINUATION-CHECKPOINT、EVIDENCE-INDEX。
- 最终从固定 commit/tree 干净 checkout 构建；包内 BUILD-IDENTITY 记录基线 RBZ SHA、source commit/tree、构建脚本 SHA、每个运行文件 SHA、外部依赖及版本。
- 只在需要 SketchUp 实机反馈时提供一个 TEST-ONLY RBZ；不例行小包，不将测试候选标 Stable。
- 完整源码 ZIP + Git Bundle + manifest + SHA256 + 恢复命令；独立空目录 verify/fsck/clone/checkout 和文件哈希核验。
- 发布前确认依赖许可、Python 安装路径、无网络/无依赖时的清晰错误和回退方法。

## 9. 当前真实状态与首批下一动作

- R83 修复集成起点：`c239c360ffd9ea86f8c19d5c6f9d6f39140ddc83`。
- R83 已有「导入 PDF／SVG／DXF」正式入口，已接入外部 parser、VectorPaths、TopologyReviewSession、JunctionDecisions 和 R83NativeTopology。
- 当前重点不是导入入口。R1 已实现简单同圆 DXF ARC/CIRCLE/Bulge 的解析参数保留与 analytic ArcCurve 候选直通，并增加受控多 junction graph。剩余重点为混合 LINE+ARC 复合语义、复杂拓扑、多路 junction、已导入群组恢复和真实宿主回读。
- 现有 P1 入口会建立独立导入群组；R1 已新增独立的「恢复已导入群组曲线」入口，能对选定 Group/Component 内可识别的 Edge 链进行预览和事务式曲线替换，并保护共享组件定义。该入口尚未与 JunctionDecisions/R83NativeTopology 的连接图决策完全统一；多 junction batch graph 仍主要服务于矢量导入流程。
- R1 已新增实际 DXF 文件与 Ruby analytic path / batch graph 回归；GitHub Actions 触发后仍出现 `runner_id=0`、`steps=[]`，标记 RUNNER_NOT_STARTED / NOT_RUN；本地独立逻辑夹具 PASS 不替代完整项目测试。
- Windows SketchUp 2026 实机尚未验证。
- R1 下一动作：将 Group Recovery 与 JunctionDecisions/R83NativeTopology 连接图决策统一；补混合 LINE+ARC analytic path、source handle→persistent_id provenance、拓扑全局差分与故障注入。
- 禁止在源码身份未核对前复制整个旧插件、禁止在拓扑不明确时自动焊接、禁止用拟合误差代替单位/坐标正确性、禁止用脚本存在冒充实测。

## 10. 大白话总结

以前 CAD 导入 SU 后，圆弧变成一段一段的线。现在不是简单地把这些线焊起来，而是先看 CAD 原文件到底画的是什么：如果原文件说它是圆弧，就按圆弧原样恢复；如果原文件没了，只剩 SU 里的折线，再通过拓扑和几何判断恢复。焊接前先给候选，不乱连；转换前保留原件；生成后必须检查 SU 里真的出现了原生 ArcCurve；失败可以撤销。两条路最后共用 R83 的几何内核和精度标准。


## 11. R1 实际源码实施记录（2026-12-03）

### 已写入 feature 分支的实现
1. DXF parser 将 ARC/CIRCLE/LWPOLYLINE Bulge 圆段标记为 `circular_arc`，并保留源 handle、entity type、源 segment index、原始 source_geometry；Bulge 额外保留原始正负值与顶点索引。
2. `VectorPaths.analytic_circular_fit` 对同一圆心/半径、连续且同向的整条圆弧 stroke 直接构造 R83 原生 :arc / :closed_circle fit 结果；不再将这些 DXF 圆弧采样后交给 Hybrid 重新拟合。
3. 预览采样误差与原生圆弧源几何误差分开；强制回退为采样 Edge 时重新计入 0.10 mm 总误差预算。
4. `R83NativeTopology.prepare_batch/write_batch!` 与导入事务接通，支持多个已审核 junction 形成一个 graph/group，并逐 junction / Edge 回读。
5. 新增 Python 实际 DXF 文件测试、Ruby analytic vector path 测试和多 junction graph 回归；R83 workflow 已接入这些测试步骤。
6. 新增「恢复已导入群组曲线」入口，复用 Collector/PreviewTool/批量事务；保护 Group 容器、实例变换和 nested shared ComponentDefinition。

### 当前受控边界
- analytic 直通只覆盖整条 stroke 全部为同一圆心/半径圆弧的情形；混合 LINE+ARC、一般椭圆/Bezier 仍走旧有有证书路径。
- batch graph 上限 64 junction / 64 strokes / 10,000 output edges；每条输入 stroke 最多 300 段。
- 同一 stroke pair 的多接触、重合 junction、batch 内未批准/KEEP SEPARATE 接触、非平面或非线性连接均拒绝。
- 已新增第三方导入 Group/Component 的曲线恢复入口；尚未与矢量导入的多 junction 审核/连接图共享完整决策会话，且宿主验收未执行。
- 以上代码未获 SketchUp 2026 HOST_VERIFIED。

### 当前验收状态
- 本地独立 Python DXF 参数/来源几何夹具：PASS（逻辑片段核验）。
- 本地独立 Ruby analytic arc/circle 方向与端点夹具：PASS（逻辑片段核验）。
- 本地独立 Ruby 多 junction graph 规划夹具：PASS（逻辑片段核验）。
- 完整仓库 Python/Ruby 测试：NOT_RUN（GitHub runner_id=0 / steps=[]）。
- SketchUp 2026 Windows 实机、Undo/Redo、保存重开、RBZ：NOT_RUN。


## 12. R1 Group Recovery 实施记录

- 新增 Loader 菜单/工具栏入口：`恢复已导入群组曲线`，沿用现有 `convert` 图标，不替换原有图标。
- 新增 `Commands.preview_imported_groups`，只接受选中的 Group/ComponentInstance。
- 抽取公共 `preview_collected`，普通 Edge 预览和 Group Recovery 共享拟合、误差预检、PreviewTool。
- PreviewTool 现在比较原始选区容器 identity；Group Recovery 成功后重新选择容器，而不是尝试在根编辑上下文选择嵌套 Edge。
- Builder 的 mutation guard 新增完整 instance path 检查，保护 nested Group 所属的共享/实时/程序化 ComponentDefinition。
- SketchUp 2026 Host Acceptance 新增：Group 内 64 Edge 圆弧恢复、ArcCurve 回读、Group transform/属性保持、嵌套共享 ComponentDefinition 拒绝。
- 所有以上功能目前 SOURCE_PRESENT；真实 SketchUp 2026 HOST_VERIFIED 仍 NOT_RUN。


## 13. R1 后续增量：混合线弧多段线与来源追溯

- 混合 LWPOLYLINE 的 LINE 与 circular Bulge 段按原顺序保留为 native composite；圆弧不再无条件离散后 Hybrid 重拟合。
- 多圆弧 run 按圆心/半径/方向连续性分组；每段独立证书，整体 composite 使用最大子段误差界；任何不连续/非法参数均拒绝。
- sampled-Edge fallback 必须把 preview chord bound 重新计入 0.10 mm 总误差预算。
- Group/Component/Edge Recovery 输出写入来源 Edge persistent_id 集、实例路径 ID、变换矩阵和映射方式；nearest-midpoint 明确标注为提示。
- 新增真实 DXF 混合 polyline 与 Ruby composite 单测，以及 SketchUp 2026 Host Acceptance 来源追溯断言。
- 以上源码和测试夹具已提交；完整 Python/Ruby 测试、宿主实测仍 NOT_RUN。


## 14. R1 Composite 下游验收一致性修复

- Builder 原本支持 `:composite`，但 VectorPDFPreviewTool 的最终 native-result gate 不支持，形成提交阶段阻断。
- 现在 Composite 最终验收检查输出 Edge 有效、ArcCurve 数量与子段一致、每条直线端点唯一回读。
- 导入确认 UI 对 Composite 内部的直线/圆弧逐段计数，不再把复合路径误报为源折线 fallback。
- 新增 SketchUp 2026 Host Acceptance 覆盖 VectorPaths → Builder → 最终验收器的完整混合路径；该用例尚未在 SketchUp 实机执行。


## 15. R1 来源追溯与多 junction 宿主用例

- 普通矢量导入：每个 stroke Group 和 output Edge 保存 DXF entity handle/type/segment indices；stroke Group 保存输出 Edge persistent_id。
- 单 junction 与 batch graph：计划携带 source provenance，native graph 每条输出 Edge 记录来源 stroke/handle，native output Group 保存 handle → output Edge persistent_id 映射。
- Group Recovery：在保留上游 DXF handle 字段的基础上，追加原 SketchUp Edge persistent_id 集、Group/Component 路径 ID、实例变换和明确标注的最近中点提示。
- 映射精度声明：当前是 source-stroke 级来源关联，不宣称每个 DXF 子段与每个 SketchUp 输出 Edge 一一对应；nearest-midpoint 只用于恢复提示。
- 新增 SketchUp 2026 Host Acceptance：单 junction、多 junction graph、混合 LINE+ARC composite、DXF handle 到输出 Edge persistent_id、Group Recovery 上游来源继承。
- 源码与宿主用例已提交；完整测试和实机运行仍 NOT_RUN。


## 16. R1 来源追溯映射边界

来源追溯采用两级：
1. **Vector Import / Native Junction：** DXF entity handle → source stroke → output SketchUp Edge persistent_id 集，按 source-stroke 级关联保存。
2. **Group Recovery：** imported SketchUp source Edge persistent_id 集 → recovered output Edge persistent_id；同时继承上游 DXF handle 元数据、Group/Component 路径和实例变换。

不得将 nearest-midpoint 提示或 source-stroke 级关联宣称为严格的 DXF segment 与 ArcCurve Edge 一一映射。真正的逐段映射需要 Builder 返回 segment-to-output inventory，再单独验收。



## 17. R2 统一拓扑审核会话实施

1. 建立 `TopologyReviewSession`：规范化来源、坐标、闭合状态、快照指纹与 issue 稳定编号。
2. Vector Import 与 Group/Component Recovery 共享同一只读审核会话和审核摘要。
3. 提交前、用户确认后校验源几何指纹；变化则取消，禁止基于过期审核继续修改。
4. 明确 3D 非水平共面输入为 not-applicable，不冒充平面审核通过。
5. 人工批准记录独立于几何构建；未进入后续显式 NativeTopology prepare/write 前，不得产生焊接副作用。
6. 自动回归覆盖稳定 ID、快照失效、3D 不适用、未知 ID 拒绝、空输入与异常 fail closed。


## 18. R2.1 审核决策到原生构建的门禁

- 人工批准必须指向稳定 issue ID，不允许仅凭数组索引。
- 批准记录不修改几何；构建前由 `prepare_reviewed` 再次校验输入指纹。
- 同一 stroke pair 存在其他未处理接触时，沿用 R83 原有拒绝规则，不因批准一个 issue 自动放行其余接触。
- 保留旧 prepare API 兼容，统一新流程采用 session → explicit approval → prepare_reviewed → transactional write。
- 测试覆盖未批准、未知 ID、过期 session、成功预构建。


## 19. R3 多支线集中推进与收束结果

本轮采用三条真实 Git 开发支线，不把模拟角色说成独立 Agent：
- review bridge：人工审核、共享决定、中文交互。
- spatial review：3D 空间拓扑分类与数值/复杂度保护。
- test package：TEST RBZ 构建、身份清单、实机验收清单。

三支线在共同 beta.12 R83 基线上阶段性合并，集成分支保持唯一写入点。失败支线不阻塞其余支线；所有改动通过集成分支统一收束。

### R3 已完成源码项
1. 2D/3D 审核共用稳定 issue ID、输入指纹和审计记录。
2. Group Recovery 与 Vector P1 支持逐项人工审核；N/P 浏览、T 详情、K 保持分离、B 撤销。
3. 当前问题位置高亮、中文分类、3D C 连接禁用。
4. 3D 精确空间分类，不用 XY 投影代替空间关系；不提供 3D 自动焊接。
5. 2D/3D 相邻回折自相交识别。
6. 3D 大尺度数值容差改为无量纲角度判定。
7. Batch graph 对任何触及重建 stroke 的未审核接触执行 fail-closed。
8. 新增对应 Ruby 回归和 SketchUp 2026 Host Acceptance 用例。

### R3 质量门禁
- 源码存在、接口接通、测试用例存在：已提交。
- 完整 Ruby/Python 执行：NOT RUN（GitHub Runner 尚未分配）。
- SketchUp 2026 Windows：NOT RUN。
- 原生 ArcCurve/Vertex/Face 回读：NOT RUN。
- Undo/Redo、事务故障注入、保存重开：NOT RUN。
- 本轮 R3 RBZ：NOT BUILT。

### 第一轮实机测试包门槛
必须由 `scripts/build_r83_test_rbz.py` 从指定 beta.12 R83 源码树构建，并同时产出：
- RBZ 安装文件；
- SHA-256；
- manifest；
- BUILD-IDENTITY；
- SketchUp 2026 宿主验收脚本；
- 第一轮中文测试清单。

完整自动回归执行通过、包内回读通过后，才交付第一轮测试包。禁止使用 `immutable_baselines/` 中的基线包替代。

### 实机测试分三轮
- **Host Round 1｜安装与兼容**：安装身份、中文菜单/图标、启动、基础 Edge/位图/矢量入口、旧功能不回退。
- **Host Round 2｜真实几何**：DXF ARC/CIRCLE/Bulge、混合 LINE+ARC、Group/Component、2D/3D 拓扑审核、ArcCurve/Vertex/来源映射。
- **Host Round 3｜破坏性与持久化**：故障注入、整体事务回滚、Undo/Redo、保存关闭重开、属性与审核 JSON 回读。

每轮发现的问题进入独立缺陷清单，先缩小失败案例再整改回归；三轮均完成后再做最终发布审查。


## 20. R3 第二轮数值边界整改

- 将 2D/3D 参数容差与毫米距离容差分开，避免量纲混用。
- 2D 相交分母与端点参数使用无量纲 `PARAM_EPS`；共线重叠必须检查第二线段两端。
- 3D 最近线段用直接叉积平方计算角度分母，避免大数相减造成精度损失。
- 3D 共线重叠要求方向满足无量纲角度容差，且第二条线段两端都位于参考直线的距离容差内。
- 穷举长尺度近乎平行、起点重合、远端轻微偏移、内部真实交叉、正常连续与回折重叠。
- 仅在测试实际执行并通过后，才能把该轮标记为回归通过；当前测试用例已写入，执行状态仍 NOT_RUN。


## 21. R3.1—R3.3 三维拓扑边界补齐
- 同一空间接触点跨相邻线段的多重发现必须聚合为单个稳定审核问题，并保留所有来源线段组合。
- 同一笔画对在不同空间位置的真实多个接触不得被错误合并。
- 开放端点至另一笔画线段内部/内部顶点的近接间隙纳入 3D 只读分类，搜索复用空间网格并保持复杂度上限。
- 端点至外部端点的近接只产生端点—端点 gap，不产生重复端点—线段 gap。
- 新增类型必须同时登记中文标签、构建标签门禁、测试用例和实机清单。
- 当前所有新增测试尚待 Ruby Runner 实际执行。
