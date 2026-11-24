# Lines To Arcs 3.0.0-beta.12-r8-test.1｜拓扑诊断与人工纠错

> TEST 开发候选。GitHub Ruby / Python / Mock 测试不等于 Windows SketchUp 2026 实机验收；原始 beta.7 和 beta.8–beta.11 分支保持不变。

## 范围和第一性原则

矢量资料 PDF/SVG/DXF 包含多条独立曲线时，视觉上的十字交叉、T 字接触与端点坐标相同，不能证明它们在实际 SketchUp 拓扑里彼此焊接。R8 第一轮仅实现**2D 拓扑问题完整检测、人工端点位置校正、校正后重新拟合和保守误差认证**；绝不凭投影猜测 3D 立交、道路跨越和实体连接。

新增纯 Ruby `TopologyReview` 识别：

- `crossing`：两条折线段在内部相交，尚未确定连通还是跨越
- `t_junction`：一条路径端点落在另一线段内部，需要分割/焊接决策，当前不自动合并
- `self_intersection`：同一路径发生非相邻自交
- `collinear_overlap`：共线重叠区段，不能重复创建或者自动去重
- `endpoint_gap`：两条路径端点相距大于数值阈值、且不超过 0.10mm
- `aligned_endpoints_not_welded`：坐标相同，但仍位于不同 SketchUp 子群组，因此**未焊接**

无差别扫描超过 **20,000** 个线段、**400,000** 空间网格引用、**500,000** 线段候选或 **3,000** 个问题时，明确拒绝“检查已完整”，不能静默跳过事件。空段、非有限坐标、非二维路径也保守拒绝。

## 实际操作（矢量 P1 预览）

1. 选择 PDF/SVG/DXF、按现有尺度流程标定，进入预览。
2. **T**：查看数量统计。交叉、T 字、共线重叠不会自动生成连接。
3. **Tab**：选中单条路径；**J**：填写源路径序号（从 1 开始）、移动源端点（start 或 end）、目标路径序号、目标端点（start 或 end）。
4. 仅对**两条不同的开放曲线端点**吸附；本次移动以及相对原始输入的累计最大移动均必须 ≤0.10mm。闭合曲线不能当作开放端点。
5. **U**：撤销上一次预览中的手工调整，不触及 SketchUp 模型。
6. **F**：强制源折线回退；**X**：显式排除路径；**R**：复位原 F/X 选择；**L**：导出脱敏诊断 JSON；**Enter** 或鼠标左击：仅在用户确认后，进入单一 SketchUp 事务导入。
7. 人工修改过的路径和被依赖的目标路径不能再通过 X 排除。需先 U 撤销或重新纳入。
8. 预览中所有路径依旧是私有候选数据，源文件不变，绝不能自动修改用户正在编辑的 SKP。

### 误差再认证

以 `E_fit + E_tessellation + E_source_flatness + E_manual_movement` 为数字几何误差的**保守上界**；新端点距离原始端点的位置变化按最大欧氏距离计算，**不能重置为零或遗漏**。编辑后必须重新运行 Hybrid 线/圆弧拟合，再调用 SketchUpBuilder 原有总误差预算预检。若原生数学拟合过不了剩余预算，可降级为源折线，但折线也必须通过 `E_source_flatness+E_manual_movement ≤0.10mm`。提交事务时再次使用扣除源平坦化及人工移动的预算并对实际输出校验。源图纸物理测量精度和真正跨群组拓扑焊接始终未认证。

### 审计与回退

- 根群组：`manual_topology_edits_json`、`topology_review_json`、`topology_connectivity_certified=false`。
- 单路径群组：`manual_topology_displacement_mm`、`manual_recertified`、`topology_connection_certified=false`、`precision_certificate_json`。
- 脱敏诊断 JSON：拓扑类别、路径序号、分段序号、人工编辑事件和尺度误差等级；**不记录真实源文件路径或坐标数据**。
- SketchUp 事务错误必须 abort，原有 root/context/source SHA/预览冻结检测仍保持有效。未通过 Windows SketchUp 实机验收前不能声明生产 Stable。

## R8 尚未实现的内容

- 真实 SketchUp 内跨子群组焊接、自动 T 字分割与 3D 立交语义判定
- 拖拽式屏幕控制点；第一轮使用显式 J 表单输入路径端点，避免误选
- 完整多图层百万边实时索引；现有复杂度/内存上限明确拒绝，不静默缩采样
- 第二独立审查者签署、SketchUp 2026 Windows 原生边线保存重开/Undo/Redo 实机通过、文字 A/B 解析

## R8 回归验收清单

穷举/二分：水平、垂直、斜线、共线、端点贴合、自交、T 字、跨越、零长度、NaN/Infinity、拓扑数量上限、0.10mm 临界内外、闭合路径、累积移动超过原始位置限、人工 Undo 原样恢复、排除被依赖路径、源文件/模型根上下文变化、改后误差证书与返回实际实体、RBZ 版本回读及原生圆弧零个不能通过。失败回归应保存原日志和最小反例；Mock 测试不替代真机验收。
