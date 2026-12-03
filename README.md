# Lines To Arcs 3.0｜SketchUp 曲线重建

**当前版本：beta.12 R83 · LTA-011 R3 · TEST ONLY。** 尚未完成 SketchUp 2026 Windows 实机验收，不得视为 Stable。

## 当前安装包

- [下载 R3 TEST RBZ](https://github.com/hc1239154642-tech/lines-to-arcs-pro/blob/dd64817aed51151909c76ba8a5922b443f8a5782/artifacts/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz)
- SHA-256：`04b3d50e8f340f0a327fc152188b38a5e863cb5f82da5bde56995a2ee4aa627a`
- 包内含 `BUILD-IDENTITY.json`；配套校验文件及 manifest 位于 `artifacts/`。
- **私有仓库下载说明：**上方链接打开 GitHub 文件页，登录有仓库访问权限的 GitHub 账号后，点击右上角 **Download raw file** 下载；不要使用 `raw.githubusercontent.com` 直链。

## 仓库只保留的必要内容

- `r83_baseline_source/`：唯一现行插件源码，含注册入口、Ruby 内核、UI、图标及 PDF/SVG/DXF 适配器。
- `artifacts/`：当前 R3 测试安装包、SHA-256 和构建 manifest。
- `immutable_baselines/`：构建器所需的 beta.12 R83 原始基线包。
- `tests/`、`fixtures/`：当前自动回归、SketchUp 宿主验收脚本及实际使用的最小测试样件。
- `scripts/build_r83_test_rbz.py`：唯一构建入口。
- `.github/workflows/r83-regression.yml`：唯一自动回归和测试包构建工作流。
- `requirements*.txt`：Python 运行与开发测试依赖。
- `docs/LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md`：唯一实机验收清单。

## 安装

1. 备份并移出旧版同名插件目录，避免同名命名空间重复加载。
2. 在 SketchUp 2026 的扩展管理器中安装 RBZ。
3. 重启 SketchUp，检查中文菜单、工具栏图标和 Ruby Console。
4. 按实机验收清单执行；未执行项保持 NOT RUN。

不要在同一个 SketchUp 进程中同时加载两个 Lines To Arcs 测试版本。

## 运行依赖

- 宿主：Windows + SketchUp 2026（Ruby 3.2）。
- Python 3：PDF/SVG/DXF 矢量提取辅助程序使用。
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

## 当前构建说明

当前 RBZ 对应源码提交 `2005d2a6a5882ab1a3868b3a85f9345ec61d2365`，构建制品提交为 `dd64817aed51151909c76ba8a5922b443f8a5782`。该包已完成版本、中文标签、2D/3D 决策门禁、DXF 来源追溯静态检查，以及 ZIP 条目回读和 CRC32 核验。由于 GitHub Actions Runner 未启动，不能声称自动测试已执行通过。

## 验收边界

源码静态检查、ZIP 完整性和本地自动测试不等于 SketchUp 宿主验收。必须在真实 SketchUp 2026 Windows 环境核验 ArcCurve、Circle、Vertex、Group/Component、来源追溯、事务回滚、Undo/Redo 和保存重开。未完成前保持 TEST ONLY。
