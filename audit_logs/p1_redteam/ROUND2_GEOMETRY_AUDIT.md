# LTA-011 P1 — 第二轮穷举与二分复审（2026-11-23）

## 证据范围

基线：`LTA011_VectorP1_LogExport_TEST`；修复工作副本：`LTA011_VectorP1_Round2_GeometryFix_TEST`。
本轮只修改矢量提取器的 SVG 失败关闭检查；未触碰原始 beta.7、P0、Hybrid、SketchUp Builder 或现有 P1 注册代码。环境为 Python 3 + ezdxf/PyMuPDF 与 MRI Ruby 3.3.8，**不等于 SketchUp 2026 Windows 实机验收，也不构成独立第二 Agent 审查**。

## 第二轮修复前问题

| 反例 | 修复前实际结果 | 定性 | 修复 |
|---|---|---|---|
| SVG `scale(0 1)` 使水平 10 单位直线塌缩 | 零长度直线仍被提取器接受 | 已复现实际缺陷 | 在完成仿射变换之后，检查实际输出直线长度；退化立即拒绝 |
| SVG `scale(1e-12)` 使直线长约 `1e-11` | 近零长度仍被接受 | 已复现实际缺陷 | 同上；不放宽几何阈值 |
| SVG `<line clip-path="url(#clip)">` | 只显示一小段的线被提取成完整 100 单位线 | 已复现实际缺陷 | 暂不假装支持裁剪；若节点或祖先含 clip-path/mask/filter 引用则拒绝并要求人工复核 |
| DXF `TEXT/MTEXT` 混在可导入图形中 | 记录 `ignored_non_curve_entities`，尚不生成文字 | **功能缺失**，非本轮已修复项 | 先完成几何风险收敛，再优先开发 A 原生可编辑文字；B 字体轮廓后续独立开关 |

修复前二次探针：**{'PASS': 15, 'WARN': 1, 'FAIL': 3, 'ERROR': 0}**；修复后相同探针：**{'ERROR': 0, 'FAIL': 0, 'WARN': 1, 'PASS': 18}**。这里 PASS/FAIL/WARN 是 19 个**探针条目**的状态，不是生产质量验收统计。

## 穷举 / 二分

- SVG 变换穷举：8 种旋转/镜像/仿射组合 × 6 个椭圆角 × 2 个 large-arc 标志 × 2 个 sweep 标志 = **192 组**；每组检查端点和 7 个内部对照采样，全部通过，核验容差 `1e-7` **源坐标单位**（不是毫米）。
- DXF：正负 12 个 Bulge 值、全样例端点测试通过；这只证明所测范围的端点关系，**不能证明所有 DXF 坐标与物理尺寸都正确**。
- SVG 裁剪/遮罩/滤镜：元素自身与祖先、XML 属性与 style 属性的组合共 **12 组**，统一明确拒绝，不隐式延伸可见曲线。
- 缩放退化阈值：长度 10 的直线，二分缩放系数 40 次，边界约 `1e-9`；临界值以下拒绝，上方按判定函数处理。它是计算安全阈值，不是用户尺度标定的毫米精度标准。
- `SVG <text>`：仍明确拒绝，未悄悄生成错误曲线。

## 本地回归（本轮实际执行）

- Python P1 真实文件提取：**9 tests / 0 failures**（PDF、SVG、DXF 等原有样本）。
- 新增 Round2 几何专项：**5 tests / 0 failures**（其中包含 192 组穷举与 40 步二分）。
- Ruby `test_vector_p1_mathematics.rb`：4 tests / 30 assertions / 0 failures。
- Ruby `test_vector_p1_command_mock.rb`：4 tests / 17 assertions / 0 failures。
- Ruby `test_vector_p1_preview_transaction.rb`：12 tests / 46 assertions / 0 failures。
- Ruby `test_vector_paths.rb`：10 tests / 3058 assertions / 0 failures。

总计这六个脚本/测试模块共 44 个测试方法、3151 条 Ruby 断言；**尚不是完整历史全量回归**。修改为 SVG 适配器内的防御性约束，不改变已有 Hybrid 数学公式。

## 下一步骤（优先级）

1. P1 几何边界继续：DXF 更多 OCS/单位、SVG 文本样式/裁剪、真实来源文件几何核对；不能自动处理的保持显式拒绝。
2. **LTA-012 A 模式优先**：SVG `<text>/<tspan>`、DXF `TEXT/MTEXT` 和 PDF 文本层，形成保留字符串、文字样式、坐标、方向、字号、编码与字体替换状态的文字记录；映射到 SketchUp 的可编辑文字表现。字体缺失及非完全保真时明确提示确认或拒绝，不允许静默丢失。
3. **LTA-012 B 独立模式**：字形轮廓转可编辑 Edge/Curve，与 A 的文字内容保真解耦；不可直接把 B 作为 A 的替代。
4. SketchUp 2026 Windows：原生 ArcCurve/Curve、文字显示与保存重开、Undo/Redo、独立群组、安全回滚均需实机证据。

**本次只交付几何专项补丁与报告，未宣布 A 模式完成、P1 全量关闭或 Stable。**
