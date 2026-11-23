# SVG / DXF 可见性与极小 Bézier 边界整改记录

> 状态：源码整改已提交；本地/CI 与 SketchUp 实机结果分层记录。此文档不是 Stable 验收证明。

## 问题、证据和归属

| ID | 优先级 | 用户提供的最小复现 | 归属 | 改动 |
|---|---|---|---|---|
| VIS-001 | 高 | SVG 同一元素 `stroke="black" style="stroke:none"` 仍导线；隐藏父组显式可见子元素却漏线 | **提取层缺陷** | presentation attributes 先合入，inline style 后覆盖；将 visibility 判断下移到叶节点；保留 display:none 子树剪枝 |
| VIS-002 | 高 | DXF 可见 X=0–10，加入隐藏线后误导入三条并将范围扩大至 X=2010 | **提取层缺陷** | 读取 DXF layer off/frozen、entity invisible/negative ACI 后跳过；同一候选列表同时用于 strokes、bounds、suggested_page_width_mm |
| GEO-003 | 中 | 8 单位横向 Bézier，二分发现 scaleX 约 1.25e-9、变换跨度 1e-8 | **源坐标精度边界，尚非宿主缺陷** | 新增临界拒绝回归；不同物理标定→预览→原生构造未验收 |

## 设计不变量

- SVG：`style` 比同元素 presentation attribute 优先；`visibility` 可由可见后代覆盖；`display:none` 祖先不可被后代覆写；父子 opacity 不可互相抵消。未支持的 class/stylesheet 继续安全拒绝。
- DXF：不可见实体不能参与实际生成、几何包围盒、范围和宽度标定；没有可见可导入路径则明确拒绝，不能给出假成功。
- 精度：EPS 属源坐标，不等于毫米；必须获得真实比例和真实宿主回读才能宣称 ≤0.10 mm。

## 回归用例

- `tests/test_round3_geometry_boundaries.py`：SVG style 双向覆盖、父 visibility 显式覆盖与非覆盖、display:none、DXF off/frozen/实体 invisible 的输出数与 bounds/width 一致性，以及 Bézier 临界两侧。
- `tests/test_vector_p1_extract.py`：修正原先测试样件中使用不存在的 `Arcs` DXF layer（创建图层后再写入）；不把无效测试样件解释成产品正确。
- `docs/QUALITY_GATES_ZH.md` 的宿主门槛与本轮保持一致。

## 必须补做的宿主矩阵

按同一个几何源文件分别在 0.001、1、1000 mm/源单位下导入，检查：预览是否报告正确、几何是否被创建/拒绝、输出 Edge/Curve/ArcCurve 类型与数目、坐标/端点/误差、Undo/Redo、保存重开、其他 Face/Edge 不变。要检查缩放前 EPS 和缩放后宿主最小边长造成的两类不同失败，不可混淆。

## 状态与回退

- 源码提交在 main 的 Git 历史，历史 RBZ、原始 beta.7、分片 ZIP 及旧审查证据不覆盖。
- **本轮尚未打包新的 TEST RBZ**，现有 release 目录不代表包含本修复。
- 本次提交后的 CI 状态应以 GitHub Actions 对**具体 commit SHA**的实际结果为准；提交本报告并不自动表示 CI 成功。
- **Windows SketchUp 2026 实机：未验收。独立第二 Agent：未完成。生产交付：禁止宣称通过。**

## 下一轮实施顺序

1. 获取本次提取器 Git 提交，重构建 RBZ，并从 RBZ 解压回读修复源码哈希，确认打包包含新补丁。
2. 对上述输入做纯 Python、打包源代码及 Mock 的同样例回归，留修复前后证据。
3. Windows SketchUp 2026 真实安装、独立模型与不同标定测试，截图、日志、输出 SKP、Undo/Redo 和重开。
4. 第二 Agent 按穷举、二分、故障注入独立挑错；有阻断则回退和重新审查。
