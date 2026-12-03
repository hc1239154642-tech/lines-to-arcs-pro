# R3 源码与交付物索引

## 唯一构建身份

- 仓库：`hc1239154642-tech/lines-to-arcs-pro`
- 集成分支：`feature/lta011-dxf-recovery-r83`
- 安装包源码提交：`7df70d515abddffa9832ddfda6c7adcc7d4420f7`
- 安装包源码树：`d4c496533c7898ed00e8fbb46a6d301ea057fbee`
- 制品提交（包含安装包、SHA、Manifest 与 README 同步）：`9548d71660da34c4f644632efd6f3ff26caa7f50`
- 内部版本：`3.0.0-beta.12-r8-test.9`
- 分类：`TEST ONLY`

注意：`7df70d5` 是实际打包源码提交；`9548d71` 是随后将已构建 RBZ 和构建元数据提交到集成分支的制品提交。两者职责不同，不是版本冲突。

## 安装包

| 文件 | 仓库路径 |
|---|---|
| SketchUp RBZ | `artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz` |
| SHA-256 | `artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.sha256` |
| Manifest | `artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.manifest.json` |
| 构建身份 | RBZ 内部 `lines_to_arcs_3_r83_nativejunction_test/BUILD-IDENTITY.json` |

制品核对值：

- 文件大小：218,251 bytes
- SHA-256：`eb74484f278c050d46a203e71802ef2fb4a7d0e0db46cfbd9049f2273d87bbc3`
- ZIP 条目：54
- ZIP CRC：本次上传文件本地核验通过

## 源码目录

- `r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test.rb`：扩展入口。
- `r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/loader.rb`：菜单、工具栏与命令注册。
- `.../lib/lines_to_arcs/core/`：基础拟合、端点、平面和数学核心。
- `.../lib/lines_to_arcs3/`：复合曲线、图像线稿、拓扑审核、2D/3D 空间拓扑、矢量路径和审核会话。
- `.../integration/`：SketchUp 建模器、采集器、图像线稿、PDF、PDF/SVG/DXF 导入和诊断集成。
- `.../tools/`：PDF 与矢量提取辅助程序。
- `tests/`：Python、Ruby、几何边界、矢量解析及 R83 回归测试。
- `tests/r83/R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb`：SketchUp 宿主实机验收脚本。
- `.github/workflows/r83-regression.yml`：自动回归与构建流程。

## 文档

- `README.md`：项目入口、构建身份、下载与状态。
- `docs/USER_GUIDE_ZH.md`：中文安装和操作说明。
- `docs/RELEASE_NOTES_R3_TEST_ZH.md`：R3 测试版变更及发布门禁。
- `docs/LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md`：随构建身份封存的原始实机验收清单。
- `docs/R3_CURRENT_HOST_TEST_SUPPLEMENT_ZH.md`：针对当前 R3 构建身份的补充核验说明。

## 构建与回归入口

```powershell
py -3 -m pip install -r requirements-dev.txt
py -3 scripts/build_r83_test_rbz.py
python -m unittest discover -s tests -p "test_*.py" -v
```

Ruby 测试命令以 GitHub Actions workflow 为准。构建输出 `dist/` 与临时目录 `tmp/` 不应提交。

## 验收边界

GitHub Actions 成功和 RBZ 完整性检查只证明对应自动化检查通过。SketchUp 2026 Windows / Ruby 3.2 的真实安装加载、原生实体回读、拓扑人工决策、Group／Component 共享定义保护、事务回滚、Undo／Redo、保存重开及独立复审仍是独立门禁。未实测项保持 NOT RUN；当前不是 Stable。
