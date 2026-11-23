# GitHub 私有仓库与同步说明

当前已创建私有仓库：**https://github.com/hc1239154642-tech/lines-to-arcs-pro**。

## 克隆与运行

```powershell
git clone https://github.com/hc1239154642-tech/lines-to-arcs-pro.git
cd lines-to-arcs-pro
python scripts/reassemble_beta7_source.py
```

原始 beta.7 ZIP 存放为 `immutable_baselines/parts/*.part-*` 无损分片，重组脚本每一片及整体 SHA-256 均校验，且不会覆盖已有输出。**不要将重组的 ZIP 再次提交到 Git**，仓库已保留其完整构建原料和哈希。

安装 TEST 扩展请查看 [Windows 安装说明](docs/INSTALL_WINDOWS_ZH.md)。当仅修改文档或执行自动化测试时，不会因此取得 SketchUp 2026 Windows 宿主验收资格。

## 后续版本更新

```powershell
git checkout -b fix/<问题编号>-<描述>
# 修改代码 + 添加最小复现及回归
# 使用 TEST RBZ 包检查真实运行文件
# 本地测试、日志与 diff
# 推送独立分支，创建 Pull Request 供审查
```

仓库保持 **Private**。未完成实机测试、独立审查、开源权利核实之前不声明 Stable、不自动公开，也不加入真实客户图纸及包含隐私的日志。
