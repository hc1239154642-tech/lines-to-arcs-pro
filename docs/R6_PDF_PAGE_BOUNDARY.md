# R6｜Lines To Arcs 3.0.0-beta.10-r6-test.1 — PDF 可见边界保护

## 真实复现

使用 PyMuPDF 1.26.7 创建 300×300pt PDF 页面，包含 y=20 的线（CropBox 外）和 y=150 的跨裁剪区域线。设置 `CropBox=(100,100,200,200)` 后，`page.rect` 为 100×100，但 `page.get_drawings()` 仍返回部分位于负坐标或超出可见区域的线条。P1 原来将这些路径直接导入 SketchUp，有生成用户看不见线条的风险。此处为可复现的几何可见性错误，不是 Mock 工具故障。

官方 PyMuPDF 文档明确：除 `page.rect` 外，所返回的几何坐标通常位于未旋转页面坐标系；CropBox 和 MediaBox 可以不同。因此不能仅用 `page.rect.width` 缩放所有未经裁剪的返回路径。

## 本轮保守修复

新增共享 `reject_cropped_pdf_page_before_import` 检查：若每个选定 PDF 页的 CropBox 与 MediaBox 不同，拒绝导入并明确提示用户导出未裁剪的矢量 PDF；在完成精确裁剪求交、贝塞尔裁剪和拓扑重认证前，不擅自截断或延长线段。P0/P1 均复用该检查。

- 未裁剪 PDF 仍继续正常解析。
- 混合批量中任何被选页存在裁剪即整体拒绝，不能留下不完整结果。
- 旋转 PDF 的旧有拒绝策略保持不变。
- 不触碰原版 beta.7 Hybrid、Strict、Reject 或 0.10mm 拟合容差。

## R6 未关闭清单

- 真实裁剪/复杂剪切的安全转换（本轮仅拒绝）。
- SVG clip/mask/filter 的完整求交、非均匀变换椭圆的正确表达。
- DXF 非 WCS/OCS 坐标、更多 3D 资料，文字 A 模式。
- 真值比例、整链误差及 Windows SketchUp 2026 实机 ArcCurve、Undo/Redo、保存重开。
- 第二 Agent 独立审查。

本轮为 beta.10 TEST，不是 Stable；测试类别为生成 PDF 真文件 + Python 提取回归，不能代替 SketchUp Windows 宿主验收。
