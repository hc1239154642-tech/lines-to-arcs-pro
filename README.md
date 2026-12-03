# Lines To Arcs 3.0 · SketchUp 智能曲线重建

**中文** · [English](README.en.md) · **LTA-011 R3 / TEST ONLY** · **唯一基线：beta.12 R83** · **SketchUp 2026 Windows 实机未验收**

> 将 SketchUp 分段线、图片线稿和 PDF/SVG/DXF 矢量路径，尽可能安全地转换为**原生圆弧、圆或可编辑曲线**；对未知尺度、错误拓扑和无法证明的几何保持拒绝，不靠忽略漏线提高成功率。

## 当前 R83 开发状态（2026-12-03）

- **唯一产品基线**：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`。
- **集成分支**：`feature/lta011-dxf-recovery-r83`。
- **源码定位**：以集成分支当前 HEAD 为准；README 不固定易过期的提交 SHA。
- **PR #8**：Draft / TEST-only。
- R3 的 2D/3D 拓扑审核、人工决定、空间分类、批量连接门禁、TEST 包构建脚本和实机清单已进入集成分支。
- **本轮 R3 RBZ 尚未构建**。GitHub Actions jobs 在 Runner 分配前结束（`runner_id=0`、`steps=[]`），完整自动回归未执行。
- `immutable_baselines/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz` 是指定的不可变基线包，不含本轮 R3 全部修改；**不要把它当作本轮实机测试包安装验收**。
- 第一轮实机包必须由 R83 专用构建流程生成，并同时提供 RBZ、SHA-256、manifest、BUILD-IDENTITY、宿主脚本和中文测试清单。

## ✨ 为什么做这个插件？

建模时常见的麻烦：圆弧炸成几十段直线，矢量图纸导入后失去曲线属性，图片线稿只能手工描摹；“看上去顺滑”不代表原生可编辑，程序测试通过也不等于不会损坏真实模型。

本项目的基本闭环：**确认输入 → 保留原件 → 识别拓扑 → 统一 Hybrid 拟合 → 全链路精度分级 → 预览 → 安全创建 → 真实实体回读**。

## 🔎 GitHub 快速定位（源码 / 测试 / 安装包）

| 要找的内容 | 仓库内准确位置 |
|---|---|
| beta.12 R83 DXF 解析器 | [R83 vector_p1_extract.py](r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/tools/vector_p1_extract.py) |
| 2D/3D 拓扑审核 | [TopologyReview / TopologyReview3D](r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib/lines_to_arcs3/) |
| R83 Ruby 回归 | [tests/r83](tests/r83/) |
| 第一轮实机测试清单 | [LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md](docs/LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md) |
| TEST RBZ 构建器 | [build_r83_test_rbz.py](scripts/build_r83_test_rbz.py) |
| GitHub 自动化测试 | [Actions](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions) |

**版本对应提醒：** `immutable_baselines/` 中的同名 beta.12 R83 RBZ 只作为不可变基线。R3 新源码的安装包尚未生成；在自动回归真正执行并通过、RBZ 构建回读完成前，不提供旧包替代。

## 🚀 快速安装（Windows / SketchUp 2026）

**当前暂不安装旧包进行 R3 验收。** 第一轮 R3 TEST RBZ 尚未构建，待 Actions 产出真实 artifact 后，再按随包清单执行：
1. 核验 RBZ、SHA-256、manifest 与 BUILD-IDENTITY 的提交号一致。
2. 关闭 SketchUp，备份并移出其他同名 Lines To Arcs 测试版本，避免共享 Ruby 命名空间冲突。
3. 使用 SketchUp **扩展程序管理器 → 安装扩展程序**安装 R3 RBZ。
4. 使用测试 SKP 副本，勿在唯一生产模型中试用。
5. 按随包的 `R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb` 和中文测试清单逐项记录 PASS / FAIL / NOT RUN / BLOCKED。

详细见 [Windows 安装与故障排查](docs/INSTALL_WINDOWS_ZH.md)。

## 🧭 三种输入模式

| 输入 | 本地已实现的路径 | 输出和边界 |
|---|---|---|
| **SketchUp Edge** | 线链收集、拓扑、直线/圆/圆弧/Helix/B-Spline/Composite 的 Hybrid 拟合 | 圆弧/圆优先原生实体；空间曲线为可编辑 Edge/Curve；须宿主验收 |
| **PNG/JPG/BMP** | 阈值、中心线骨架、链追踪、三种尺度标定 | 像素来源的真实物理精度未知；歧义交叉不自动连接 |
| **矢量 PDF/SVG/DXF** | **直接提取矢量路径，未先栅格化**；支持筛选、PDF 页码、多种曲线 | 复杂裁剪、非 WCS、退化/不可解释对象拒绝或报告；文字尚不支持可编辑导入 |

### 本轮 SVG/DXF 可见性修复（TEST，未完成宿主验收）

- SVG：内联 `style` 优先于同元素 presentation attributes；隐藏父组允许可见子元素覆写 `visibility`，但 `display:none` 仍阻断子元素。
- DXF：关闭/冻结图层及实体隐藏标记必须在实体转换和边界计算前统一排除；隐藏几何不参与宽度、范围与毫米比例推断。
- SVG 极小 Bézier 的 `EPS=1e-8` 为**源坐标**阈值，尚未证明不同物理标定下的预览及模型构造可用性。
- 以上修复尚未生成新的可安装 RBZ；仓库 `immutable_baselines/` 中原有 TEST 包**不含本轮变更**。

[本轮缺陷与回归记录](docs/VISIBILITY_EXTRACTION_REVIEW_ZH.md)

### 现行矢量导入与边界保护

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

R83 当前宿主验收脚本包含事务故障注入：在真实几何创建后强制抛错，检查 SketchUp 操作回滚、原始 Edge 几何与属性恢复；随后执行正常事务替换并检查属性继承。该用例必须在 SketchUp 2026 Windows 实机运行，纯 Ruby CI 不会执行宿主 API。

```powershell
# 在仓库根目录；Python 3 / Ruby 环境须自行安装
python -m unittest discover -s tests -p "test_*.py" -v
ruby -I r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib tests/test_vector_paths.rb
ruby -I r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/lib tests/test_vector_p1_mathematics.rb
ruby -c .\r83_baseline_source\lines_to_arcs_3_r83_nativejunction_test.rb
ruby -c .\tests\r83\R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb
```

这些命令只是例子，部分用例依赖可用的 Python PDF/DXF 适配器和 SketchUp Mock。执行前检查 [测试与发布门槛](docs/QUALITY_GATES_ZH.md) 中的依赖和测试类型。GitHub CI 即使通过，也**不能**替代 SketchUp 2026 Windows 的真实 `ArcCurve`、Undo/Redo、保存重开、Face/Edge 完整性验收。

## 📁 仓库结构

```text
lines-to-arcs-pro/
├── r83_baseline_source/       # 唯一现行 beta.12 R83 源码快照
├── tests/                     # 当前 R83 / SVG / PDF / DXF 自动化与宿主验收
├── fixtures/                  # 合成真值 PDF/SVG/DXF 样件
├── scripts/                   # R83 构建与 beta.7 源码分片校验重组
├── immutable_baselines/       # beta.12 R83 基线包、beta.7 回退包及原始源码分片
├── audit_logs/                # 历史失败、修复、回归及审计证据
├── docs/                      # 现行说明、计划、门禁与 archive 历史文档
└── .github/workflows/         # 唯一 R83 自动回归与 TEST RBZ 构建工作流
```

本地构建产物写入 `dist/`，临时文件写入 `tmp/`；两者均由 `.gitignore` 排除，不提交生成物。当前 R3 安装包由 GitHub Actions 作为 Artifact 提供，不把基线 RBZ 当作 R3 新包。

历史 beta.7 源码 ZIP 以无损分片保存在 `immutable_baselines/parts/`；原始 beta.7、历史 P1 Round3 和 beta.12 R83 基线包均归档于 `immutable_baselines/`。这些文件只用于回退、比对和构建身份核验，不是当前 R3 安装包。

## 📚 开发复盘、工作流与问题报告

- [第一性原则开发工作流（大白话）](docs/WORKFLOW_ZH.md)：确认问题→复现→穷举与二分→最小修复→三轮复审→发版。
- [三轮开发复盘](docs/RETROSPECTIVE_ZH.md)：哪些地方做错、怎样防止重演。
- [审查与质量门槛](docs/QUALITY_GATES_ZH.md)：真实 SketchUp、Mock、纯 Ruby 分级；LTA-001～012 状态。
- [安装与故障排查](docs/INSTALL_WINDOWS_ZH.md) · [架构与算法](docs/ARCHITECTURE_ZH.md) · [回退与发布](docs/RELEASE_ROLLBACK_ZH.md)

## ⚠️ 发布状态、隐私与许可证

本仓库目前为 **TEST**，**不是 Stable，也未完成独立第二 Agent 审核及 SketchUp 2026 Windows 实机验收**。不支持的路径、交叉、非 WCS DXF、裁剪、无法解析的文字应显式报告、拒绝或交人工确认，不能隐藏遗漏。禁止上传私人图纸、客户模型或带有本机敏感路径的日志。当前未声明统一开源许可证，仓库保持 **Private**，依赖须单独核实授权。

仓库文档结构借鉴了你已有的 PPT Layout Pro 和 Software Development Audit Skills 仓库，以及 [indesign-cli](https://github.com/zhanglongxiao111/indesign-cli) 的“定位→安装→用法→验证→问题”说明组织方法；**不代表复制其工具或源码**。
