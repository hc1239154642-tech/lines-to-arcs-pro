# Lines To Arcs 3.0 — SketchUp 曲线重建（LTA-011 P1 Round3 TEST）

> **状态：TEST / 未通过 Windows SketchUp 2026 实机验收，不是 Stable。** 这是便于追踪和复审的源码工程。不要用于未经备份的生产 SKP。

## 功能概览

| 输入 | 当前实现 | 输出与限制 |
|---|---|---|
| SketchUp 分段 Edge | Hybrid 几何拟合、严格端点、拓扑与安全检查 | 原生圆弧、圆或可编辑 Curve/Edge；宿主需验收 |
| PNG/JPG/BMP 线稿 | 像素中心线、分支标记、尺度标定 | 以模型坐标输出；图片物理精度不能仅凭拟合证明 |
| 矢量 PDF | 直接提取矢量路径（外部 Python 适配器） | 不栅格化 PDF；无尺度/不支持路径须拒绝或提示 |
| SVG / DXF（LTA-011 P1） | 直线、圆弧、贝塞尔及复合路径、层/颜色筛选 | 部分裁剪、非平面坐标、退化对象安全拒绝 |

## 本次重点：P1 Round3 几何边界修复

- SVG 镜像/旋转圆弧、极小变换下退化曲线与端点检查。
- SVG 父子透明度与零笔画宽度处理，无法正确解释的裁剪拒绝导入。
- DXF 弧线/bulge 边界、单位和非 WCS 法向安全防护。
- PDF 多页几何坐标同步和分页检测。
- 工具条 `Export Vector Diagnostic Log` 导出诊断日志，P1 预览支持 `L` 快捷键。

**注意：** LTA-012 的可编辑文字导入 A 模式尚未实施；不能把跳过 TEXT/MTEXT/SVG text 当作成功转换。

## 安装测试

1. 使用本仓库 `releases/` 下的 Round3 TEST RBZ；保留原始 beta.7 及回退文件。
2. 在 SketchUp 中禁用其他 Lines To Arcs 版本后重启（共享 `LinesToArcs3` Ruby 命名空间）。
3. 在测试 SKP 副本中安装扩展并测试 `Import Vector PDF / SVG / DXF [P1 TEST]`。
4. 向运行环境提供 Python 3，并按需安装 `pymupdf`、`ezdxf`；注意许可证合规，依赖本仓库**未**捆绑。
5. 用真实 SketchUp 2026 验证 `ArcCurve` 数量、圆心/半径/端点/法向、独立群组、Undo/Redo、保存重开以及未选模型完整性。

详细用法：[README_ROUND3.md](README_ROUND3.md)；逐项审查：[docs/ROUND3_GEOMETRY_BOUNDARY_AUDIT.md](docs/ROUND3_GEOMETRY_BOUNDARY_AUDIT.md)。

## 代码结构

- `lines_to_arcs_3_vectorp1_round3_geom_test.rb`：SketchUp 扩展入口。
- `lines_to_arcs_3_vectorp1_round3_geom_test/`：RBZ 实际运行文件。
- `tests/`、`fixtures/`：回归、边界与已知真值样件。
- `audit_logs/`、`patches/`：修复前后日志和 Diff。
- `immutable_baselines/`：不可变原始版本 / 回退基线。
- `build_round3.py`：本轮构建脚本，需核对原工作目录依赖。
- `releases/`：本轮测试版 RBZ。

## 精度、验收及责任边界

- **0.10mm 是有条件的数学拟合/几何离散化目标，不代表 PDF/SVG/DXF 图形源的真实物理尺寸已验证。**
- 源码/Mock 测试与 Windows SketchUp 2026 实机测试分开记录。后者目前无通过证据。
- 不支持的裁剪、投影/非 WCS 坐标、歧义拓扑和缺失文字必须明确报告，不可静默丢弃。
- 原始扩展、数学引擎、测试结果、回退包均保持可核查。第三轮审查属于本地反向测试，不等于独立第二 Agent。

## 许可

本工程未声明统一的开源许可；在确认全部源码和原始回退包权利归属前，建议保持 **Private**。PyMuPDF / 其他依赖须遵循各自许可条款。未经核准不要改为公开仓库。
