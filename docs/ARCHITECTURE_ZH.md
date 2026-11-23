# 架构与算法｜输入独立，统一数学内核

```text
SketchUp Edge ─── Collector ──────────┐
PNG/JPG/BMP ── Image Trace / Calib ──┼── Canonical stroke/chain ── Topology ── Hybrid Fit ── Certified Output
PDF/SVG/DXF ── Python Vector Adapter ┘                                │                │                 │
                                                                      Reject/Review      Precision      SketchUp Transaction
```

**第一性原则：** 输入资料只是来源，统一的是其几何与来源元数据，而不是给每种格式另造一套圆拟合器。数学层与宿主层分别验收。

## 核心模块

| 模块 | 任务 | 典型失败 |
|---|---|---|
| Image Trace | 阈值、中心线、骨架拓扑、尺度来源 | 采样相位漏线、透明极性、歧义分支 |
| Vector Adapter | 解析 PDF/SVG/DXF、页面/图层/颜色/单位 | 裁剪遗漏、仿射镜像、椭圆弧参数、缺单位 |
| Hybrid Engine | Line/Circle/Arc/Helix/B-Spline/Composite | 端点漂移、误拟合、超差误通过 |
| Certifier | source fit、离散化/输出、图像定位不确定度分级 | 局部拟合通过冒充物理真实精度 |
| SketchUp Builder | 原生 ArcCurve / Curve / Edge 与组内事务 | 只生成折线却声称 ArcCurve、意外 Face/Edge |
| Gate / Audit Log | 最小真值样件、拒绝原因、可回退证据 | Mock 误判、包内运行代码不同步 |

## 不变量

- 开放曲线严格锁首尾端点；闭合曲线保护闭环/拓扑与参考几何。
- 每条源路径有状态：`converted`、`preserved-polyline`、`rejected` 或 `requires-manual-review`，不能静默消失。
- SVG 仿射矩阵按层级组合；圆弧拟合必须对端点及内部几何同验；非相似变换后的圆可能成为椭圆，不能强行生成圆弧。
- DXF `Bulge` 与 WCS/OCS 必须配合原单位与法向验证；未定义单位不使用从 PDF 借来的默认缩放。
- 图形创建统一在可撤销事务中处理，输入源模型保护与新实体完整性独立回读。
- 整体质量判断必须区分真实来源、数学拟合证书、原生实体和物理尺度信息。

## 能力限制

- 单张 2D 图像不能唯一求得 3D Z 坐标。
- SketchUp 对空间通用 NURBS 没有等价原生实体；可编辑 Curve/Edge 不等于 NURBS。
- 不支持 SVG 裁剪、非 WCS DXF、无法确定字体或单位时采取保守拒绝。
- 当前 PDF/SVG/DXF 解析依赖外部 Python 适配器；没有在 Windows SketchUp 上完成端到端验收。
