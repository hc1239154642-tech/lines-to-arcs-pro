# Lines To Arcs 3.0 · SketchUp 智能曲线重建

**中文** · [English](README.en.md) · **LTA-011 P1 / R4 TEST 分支** · **SketchUp 2026 Windows 实机未验收**

> 将 SketchUp 分段线、图片线稿和 PDF/SVG/DXF 矢量路径，尽可能安全地转换为**原生圆弧、圆或可编辑曲线**；对未知尺度、错误拓扑和无法证明的几何保持拒绝，不靠忽略漏线提高成功率。

## ✨ 为什么做这个插件？

建模时常见的麻烦：圆弧炸成几十段直线，矢量图纸导入后失去曲线属性，图片线稿只能手工描摹；“看上去顺滑”不代表原生可编辑，程序测试通过也不等于不会损坏真实模型。

本项目的基本闭环：**确认输入 → 保留原件 → 识别拓扑 → 统一 Hybrid 拟合 → 全链路精度分级 → 预览 → 安全创建 → 真实实体回读**。

## 🔎 GitHub 快速定位（源码 / 测试 / 安装包）

| 要找的内容 | 仓库内准确位置 |
|---|---|
| SVG / DXF 可见性提取修复 | [vector_p1_extract.py](lines_to_arcs_3_vectorp1_round3_geom_test/tools/vector_p1_extract.py) |
| SVG / DXF 边界回归测试 | [test_round3_geometry_boundaries.py](tests/test_round3_geometry_boundaries.py) |
| 真实文件提取回归 | [test_vector_p1_extract.py](tests/test_vector_p1_extract.py) |
| 本轮缺陷根因与未关闭事项 | [VISIBILITY_EXTRACTION_REVIEW_ZH.md](docs/VISIBILITY_EXTRACTION_REVIEW_ZH.md) |
| 当前已提交的安装包（旧版 TEST） | [releases/](releases/) |
| GitHub 自动化测试 | [Actions](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions) |

**版本对应提醒：** 修复源码已进入 `main` 并有 CI 通过记录；`releases/` 内现有 Round3 TEST RBZ 尚未针对本轮修复重新打包及回读核验。不能以旧安装包代替新源码的实机验收。

## 🚀 快速安装（Windows / SketchUp 2026）

1. 在 [GitHub 仓库](https://github.com/hc1239154642-tech/lines-to-arcs-pro) 中下载 `releases/` 的 **Round3 TEST RBZ**。
2. 在 SketchUp **扩展程序管理器 → 安装扩展程序**，选择 RBZ。**先禁用其他 Lines To Arcs 版本并重启**；不同 TEST 版仍共享 `LinesToArcs3` Ruby 命名空间。
3. **使用测试 SKP 副本**，勿在唯一生产模型中试用。
4. 矢量 PDF / SVG / DXF 路线使用**外部 Python 3 适配器**；根据所选格式安装对应 `pymupdf` / `ezdxf` 依赖（不随 RBZ 捆绑，许可证需自行核实）。
5. 打开 `Import Vector PDF / SVG / DXF [P1 TEST]`；需要诊断时点击 **Export Vector Diagnostic Log**，P1 预览中可按 **L**。

详细见 [Windows 安装与故障排查](docs/INSTALL_WINDOWS_ZH.md)。

**最新 R8.3 开发候选：Lines To Arcs 3.0.0-beta.12-r8-test.3（TEST，Windows 实机未验收）**。

**R8.4 统一精度与拓扑标准（规格阶段，尚未进入代码实现）**：[统一精度与拓扑标准](docs/UNIFIED_PRECISION_TOPOLOGY_STANDARD_ZH.md) · [机器可读契约](docs/UNIFIED_PRECISION_TOPOLOGY_CONTRACT.json) · [验收矩阵](docs/UNIFIED_PRECISION_TOPOLOGY_TEST_MATRIX.md)。唯一 0.10mm 总预算；像素/解析/拟合/变换/人工修正/拓扑/实体回读按路径记账；UNKNOWN 不当作 0；候选交点不自动焊接。R8.4 本轮仅建立规格，不修改运行时代码、不生成安装包。R8.2 逐交叉点关系判定及 R8.1 历史版本均保留在独立分支。C 连接请求在当前版本仅对**单个已确认的线性交叉/T 字/精确共端点**尝试原生 Vertex 重建；成功必须回读同一 Vertex 和分支度。圆弧拆分、多交点和闭合路径仍明确拒绝。[R8.3 原生重建及实机验收说明](docs/R83_NATIVE_JUNCTION.md)。

**R8 开发候选：Lines To Arcs 3.0.0-beta.12-r8-test.1（TEST，实机未验收）**；beta.7 基线和 beta.8–beta.11 历史分支保持不变。

**R8 拓扑修正**：矢量预览内 J 输入源/目标路径端点，U 撤销、T 查看交叉/T 字/重叠/端点间隙，L 导出脱敏日志。修正后重新拟合，移动误差计入 0.10mm 总预算；不同群组的对齐端点不等于实体焊接。[R8 验收说明](docs/R8_TOPOLOGY_REVIEW.md)。

**R7 宿主验收**：下载 beta.11 CI artifact 后，使用其中的 `tests/sketchup_2026_r7_acceptance.rb` 和 `tests/r7_host_geometry.rb`，按 [分阶段验收说明](docs/R7_HOST_ACCEPTANCE.md) 核对真实 `ArcCurve`、Undo/Redo、独立保存副本和重新打开；Mock 通过不能取代实机证据。。版本与发布门槛见 [VERSION.json](VERSION.json) 和 [版本迭代记录](docs/VERSION_HISTORY.md)。

### R4 当前开发状态（独立 TEST 分支）

- **纸张标定**：A0–A5 横/竖版及自定义尺寸；X/Y 比例差超过 0.5% 明确拒绝，不做非等比拉伸。
- **显式单位**：矢量输入可声明 mm/cm/m/in/ft/PDF pt/CSS px；单位换算不等于绘图比例认证，非 1:1 图纸仍须已知尺寸校准。
- **无猜测默认值**：图像实际宽度、两点真实距离为空时必须输入；参考不确定度为空保留 UNKNOWN。
- **大图读取优化**：Windows BGR(A)/macOS RGB(A) 使用经过 color_at_uv 抽样校验的 ImageRep#data 快速读取；不支持或方向不明确时回退原 API。
- **文字不丢失门槛**：PDF 可提取文字、DXF 可见 TEXT/MTEXT/DIMENSION 在 A 模式实现前明确拒绝整次几何导入；SVG 可见文字原已拒绝。不能将文字缺失当作成功。\n- **未关闭项**：64,000,000 源像素及 450,000 前景像素安全上限仍在；当前没有宣称完成超大图缩采样。SketchUp 2026 Windows 实机尚未验收。

R4 TEST RBZ 由 GitHub Actions 生成，当前包内安装 ID 为独立的 `lines_to_arcs_3_r4_geomscale_test`，不会复用 Round3 的磁盘扩展路径。较早 R4 artifacts（包内仍为 Round3 身份）已标为历史记录，**不可作为安全安装版使用**。每个新 artifact 附 RBZ、SHA-256 和逐文件 manifest。尽管磁盘路径独立，仍共享 Ruby 常量，切换前禁用旧版本并重启。下载入口：[R4 分支最新 CI](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions?query=branch%3Ar4%2Fgeometry-calibration)。

## 🧭 三种输入模式

| 输入 | 本地已实现的路径 | 输出和边界 |
|---|---|---|
| **SketchUp Edge** | 线链收集、拓扑、直线/圆/圆弧/Helix/B-Spline/Composite 的 Hybrid 拟合 | 圆弧/圆优先原生实体；空间曲线为可编辑 Edge/Curve；须宿主验收 |
| **PNG/JPG/BMP** | 阈值、中心线骨架、链追踪；图像宽度、两点距离、A0–A5/自定义纸张标定；raw ImageRep 快速读取 | 原始像素全量扫描；超过安全上限仍拒绝；物理精度需独立证明 |
| **矢量 PDF/SVG/DXF** | **直接提取矢量路径，未先栅格化**；支持筛选、PDF 页码、多种曲线 | 复杂裁剪、非 WCS、退化/不可解释对象拒绝或报告；文字尚不支持可编辑导入 |

### 本轮 SVG/DXF 可见性修复（TEST，未完成宿主验收）

- SVG：内联 `style` 优先于同元素 presentation attributes；隐藏父组允许可见子元素覆写 `visibility`，但 `display:none` 仍阻断子元素。
- DXF：关闭/冻结图层及实体隐藏标记必须在实体转换和边界计算前统一排除；隐藏几何不参与宽度、范围与毫米比例推断。
- SVG 极小 Bézier 的 `EPS=1e-8` 为**源坐标**阈值，尚未证明不同物理标定下的预览及模型构造可用性。
- 以上修复尚未生成新的可安装 RBZ；仓库 `releases/` 中原有 TEST 包**不含本轮变更**。

[本轮缺陷与回归记录](docs/VISIBILITY_EXTRACTION_REVIEW_ZH.md)

### P1 Round3 重点修复

- SVG 旋转与镜像圆弧、仿射变换后的退化贝塞尔；父子透明度合成和零线宽安全检查。
- DXF 正负 Bulge、单位缺失和非 WCS 法向的边界处理。
- PDF 多页坐标同步；逐笔画预览、图层/颜色筛选及诊断日志。
- **LTA-012 可编辑文字 A 模式是下一阶段需求，尚未实现。** 无法解析的文字必须报告，不得静默忽略。

[第三轮审查证据](docs/ROUND3_GEOMETRY_BOUNDARY_AUDIT.md) · [阶段计划](docs/LTA011_阶段实施矩阵与质量门槛.md)

## 🔁 使用流程

```text
选择 Edge / 位图 / 矢量文件
       ↓
读取来源、比例、页面/图层/颜色
       ↓
拓扑检查：断点 / 重复 / 交叉 / 闭环
       ↓
Hybrid 拟合 + strict 端点 + reject 异常
       ↓
拟合与离散化误差认证（仅有证据时）
       ↓
用户预览：确认/取消/导出诊断日志
       ↓
独立群组或安全事务中创建 → 回读验证
       ↓
真实 SketchUp 2026 Windows：Undo/Redo、保存重开和原模型不变性验收
```

### 精度说清楚

`≤0.10 mm` 是满足条件时的**数学拟合与输出几何**验收目标；它不证明图片像素、PDF 图纸比例、字体或扫描失真天然具有 0.10mm 物理精度。输入实际比例未知时必须标注未知。**普通 Curve/Edge 不得冒充原生 ArcCurve；零原生圆弧不能通过指定的圆弧验收样件。**

## 🧪 运行测试与区分证据

```powershell
# 在仓库根目录；Python 3 / Ruby 环境须自行安装
python -m unittest discover -s tests -p "test_*.py" -v
ruby -c .\lines_to_arcs_3_vectorp1_round3_geom_test.rb
ruby -I . tests/test_vector_p1_mathematics.rb
```

这些命令只是例子，部分用例依赖可用的 Python PDF/DXF 适配器和 SketchUp Mock。执行前检查 [测试与发布门槛](docs/QUALITY_GATES_ZH.md) 中的依赖和测试类型。GitHub CI 即使通过，也**不能**替代 SketchUp 2026 Windows 的真实 `ArcCurve`、Undo/Redo、保存重开、Face/Edge 完整性验收。

## 📁 仓库结构

```text
lines-to-arcs-pro/
├── README.md / README.en.md
├── lines_to_arcs_3_vectorp1_round3_geom_test.rb
├── lines_to_arcs_3_vectorp1_round3_geom_test/  # 实际运行入口、Ruby 引擎、外部适配器
├── fixtures/                                   # 合成真值 PDF/SVG/DXF 样件
├── tests/                                      # Python/Ruby/宿主验收脚本
├── audit_logs/ / patches/                     # 修复前后日志与 diff
├── immutable_baselines/parts/                 # 原始 beta.7 源码 ZIP 无损分片；使用脚本重组
├── releases/                                   # 独立 TEST RBZ
└── docs/                                       # 使用、架构、开发与复盘
```

原始 beta.7 源码 ZIP 因 GitHub 单次上传限制以无损分片保存：执行 `python scripts/reassemble_beta7_source.py` 并验证 SHA-256，详见 [回退说明](immutable_baselines/README.md)。

## 📚 开发复盘、工作流与问题报告

- [第一性原则开发工作流（大白话）](docs/WORKFLOW_ZH.md)：确认问题→复现→穷举与二分→最小修复→三轮复审→发版。
- [三轮开发复盘](docs/RETROSPECTIVE_ZH.md)：哪些地方做错、怎样防止重演。
- [审查与质量门槛](docs/QUALITY_GATES_ZH.md)：真实 SketchUp、Mock、纯 Ruby 分级；LTA-001～012 状态。
- [安装与故障排查](docs/INSTALL_WINDOWS_ZH.md) · [架构与算法](docs/ARCHITECTURE_ZH.md) · [回退与发布](docs/RELEASE_ROLLBACK_ZH.md)

## ⚠️ 发布状态、隐私与许可证

本仓库目前为 **TEST**，**不是 Stable，也未完成独立第二 Agent 审核及 SketchUp 2026 Windows 实机验收**。不支持的路径、交叉、非 WCS DXF、裁剪、无法解析的文字应显式报告、拒绝或交人工确认，不能隐藏遗漏。禁止上传私人图纸、客户模型或带有本机敏感路径的日志。当前未声明统一开源许可证，仓库保持 **Private**，依赖须单独核实授权。

仓库文档结构借鉴了你已有的 PPT Layout Pro 和 Software Development Audit Skills 仓库，以及 [indesign-cli](https://github.com/zhanglongxiao111/indesign-cli) 的“定位→安装→用法→验证→问题”说明组织方法；**不代表复制其工具或源码**。
