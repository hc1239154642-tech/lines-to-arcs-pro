# Lines To Arcs 3.0｜SketchUp 原生曲线重建

**项目简介：** 面向 SketchUp 的曲线重建与矢量导入扩展。将模型折线、位图线稿及 PDF / SVG / DXF 路径转换为可编辑的原生曲线；通过拓扑审核、精度门禁、来源追溯和事务保护，降低自动重建对原模型的误修改。

**当前构建：`beta.12 R83 · LTA-011 R3 · TEST ONLY`**  
内部版本：`3.0.0-beta.12-r8-test.9`。当前包不是 Stable 正式版，尚未完成 SketchUp 2026 Windows（Ruby 3.2）实机验收。

## 核心能力

- **多源输入：** SketchUp Edge 折线、位图线稿，以及矢量 PDF、SVG、DXF。
- **DXF 几何保留：** 支持 LINE、ARC、CIRCLE、LWPOLYLINE Bulge 的解析与来源信息保留；混合 LINE + ARC 路径可进入复合拟合与原生输出流程。
- **原生曲线：** 目标输出为可编辑 SketchUp ArcCurve / Circle / Edge 几何，不以显示用折线替代原生曲线。
- **2D / 3D 拓扑审核：** 检查交叉、T 字、近接和多连接点；使用稳定 Issue ID，明确区分 CONNECT 与 KEEP SEPARATE。未经审核的接触不得自动焊接。
- **统一结果组：** 每次转换批次的全部通过项（普通 Edge、Face 边界、圆弧、闭合轮廓及复合曲线）统一写入一个 Group，不按边链或曲线类型拆组、不创建子组；原始输入保留，单次 Undo / Redo 管理整个结果组。
- **拓扑隔离与幂等保护：** 转换前检查共享原生 Vertex、世界坐标端点冲突及实例上下文；转换后回读原生拓扑。相同输入再次转换会识别已有结果组并拒绝重复创建。结果组保存输入指纹、来源 ID、实例路径、变换、拟合参数及误差上界。\n- **Group / Component 恢复：** 处理实例路径与变换，保护共享 ComponentDefinition，保留来源追溯信息。
- **精度与安全：** 以 0.10 mm 为最大误差门禁；不确定或不支持的几何应拒绝处理。恢复操作采用事务保护，并要求验证 Undo / Redo、回滚和保存重开。

> 上述为项目功能范围与当前 R3 集成内容说明。未完成宿主实测的功能不视为已通过生产验收。首次使用请阅读[中文使用说明](docs/USER_GUIDE_ZH.md)，实机门禁见[原始验收清单](docs/LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md)及[R3 当前构建补充说明](docs/R3_CURRENT_HOST_TEST_SUPPLEMENT_ZH.md)。

## 文档入口

- [软件开发复盘与高效工作流（第一性原则）](docs/DEVELOPMENT_RETROSPECTIVE_AND_WORKFLOW_ZH.md)

- [中文使用说明](docs/USER_GUIDE_ZH.md)
- [R3 源码与交付物索引](docs/R3_SOURCE_AND_DELIVERY_INDEX_ZH.md)
- [R3 测试版发布说明](docs/RELEASE_NOTES_R3_TEST_ZH.md)
- [LTA-012 闭合轮廓与面边界安全转换说明](docs/LTA012_SELECTED_CLOSED_CONTOUR_FACE_BOUNDARY_BLOCKER_ZH.md)\n- [统一结果组转换预览界面 HTML](r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/integration/tolerance_preview.html)
- [R3 当前构建实机验收补充说明](docs/R3_CURRENT_HOST_TEST_SUPPLEMENT_ZH.md)

## 当前安装包

- [直接下载 R3 TEST RBZ](https://raw.githubusercontent.com/hc1239154642-tech/lines-to-arcs-pro/refs/heads/feature/lta011-dxf-recovery-r83/artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz)
- SHA-256：`8aa08bafb96a340c77c600f62986dde2985891f0e48200457531b978b46e454b`
- [SHA-256 校验文件](https://raw.githubusercontent.com/hc1239154642-tech/lines-to-arcs-pro/refs/heads/feature/lta011-dxf-recovery-r83/artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.sha256)
- [构建 Manifest](https://raw.githubusercontent.com/hc1239154642-tech/lines-to-arcs-pro/refs/heads/feature/lta011-dxf-recovery-r83/artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.manifest.json)

安装包对应源码提交：`125e002eaeeb0694b3b8c652cff0fd18eac1cc97`。

## 安装

1. 备份并移出旧版同名插件目录，避免重复加载同一命名空间。
2. 在 SketchUp 2026 的扩展管理器中安装 RBZ。
3. 重启 SketchUp，检查中文菜单、工具栏图标和 Ruby Console。
4. 按实机验收清单执行；未执行项目必须保持 `NOT RUN`，失败项目记录为 `FAIL` 或 `BLOCKED`。

不要在同一个 SketchUp 进程中同时加载两个 Lines To Arcs 测试版本。请先使用独立测试模型，不要直接对唯一生产模型进行验收。

## 运行依赖

- 宿主：Windows + SketchUp 2026（Ruby 3.2）。
- Python 3：PDF / SVG / DXF 矢量提取辅助程序使用。
- PDF：PyMuPDF；DXF：ezdxf；SVG：Python 标准库。

安装 Python 运行依赖：

```powershell
py -3 -m pip install -r requirements.txt
```

## 构建与回归

```powershell
py -3 -m pip install -r requirements-dev.txt
py -3 scripts/build_r83_test_rbz.py
python -m unittest discover -s tests -p "test_*.py" -v
```

Ruby 回归命令及构建身份检查以 `.github/workflows/r83-regression.yml` 为准。构建输出写入 `dist/`，临时文件写入 `tmp/`，均不提交 Git。

## 发布状态与验收边界

- R3 RBZ 已完成包内条目回读及 CRC32 检查；该检查只证明 ZIP 制品结构可读。
- 最近一次 GitHub Actions：[成功运行 48614867560](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/48614867560)；完整 Python / Ruby / 构建回归通过。SketchUp 宿主验收仍待执行。
- SketchUp 2026 Windows 宿主验收尚未完成。ArcCurve / Circle / Vertex、DXF 来源追溯、Group / Component、事务回滚、Undo / Redo、保存重开仍需按清单实测。
- 在 CI 真实运行通过、P0 与事务/保存门禁关闭、独立复审和 SketchUp 2026 Windows 实机验收完成之前，版本保持 `TEST ONLY`，不发布 Stable。

## 许可证

当前仓库尚未附加开源许可证。仓库即使设置为 Public，也不代表授予第三方复制、修改、再分发或商业使用的许可。许可证须由项目所有者另行确定。
