# Windows SketchUp 2026 安装与排查

## 安装前

- 确认当前程序是 **SketchUp 2026 Windows**，已将生产 SKP 复制成测试副本，并保存单独的备份。
- 从 GitHub 仓库的 Actions → `R83 source regressions and TEST RBZ` 下载最新成功运行产生的 R3 TEST Artifact，并核对 RBZ、SHA-256、manifest、BUILD-IDENTITY 的提交号一致。
- `immutable_baselines/` 中的 beta.12 R83 RBZ 是构建基线，不是 R3 新包；历史 beta.7 P1 Round3 RBZ 也不得用于当前 R3 验收。
- 如果安装过 beta.7、GateAlpha 或其他 P0/P1 TEST，**先禁用其他版本并重启 SketchUp**，避免相同 `LinesToArcs3` Ruby 常量冲突。

## 安装步骤

1. SketchUp：**窗口 → 扩展程序管理器 → 安装扩展程序**；选中 `.rbz`。
2. 观察扩展菜单中的矢量导入、群组曲线恢复及诊断日志命令是否正常注册。
3. Python 3 需由用户在 Windows 上自行安装。只安装所需第三方依赖，例如：

```powershell
py -3 --version
py -3 -m pip install pymupdf ezdxf
```

这些命令涉及依赖/许可，请在自己的安全环境中审核并执行；PyMuPDF 的 AGPL/商业授权需要核实。插件没有随包附带 Python 或它们的许可证。

## 三条操作路线

- **Edge**：选择线链后预览并转换，检查端点、拓扑及未选对象。
- **图片**：导入 PNG/JPG/BMP；选择宽度/两点/像素模式；图片物理精度未知时不要看成 0.10mm 真值。
- **矢量**：导入 PDF/SVG/DXF；选择页码/图层/颜色和尺度；预览时可对单条路径决定保留采样或拒绝，操作前检查不支持对象报告。

**诊断日志：** 使用 `Export Vector Diagnostic Log`，预览状态可尝试 `L`；记录本地程序版本、转换源和拒绝原因，分享日志前检查是否包含客户信息或路径。

## 真实 SketchUp 验收

在新建/已保存的测试 SKP 副本中，用 `fixtures/` 的已知半径样件验证原生实体数、中心、半径、端点、法向和所有 ArcCurve 关联 Edge；先截图，再 Undo/Redo、保存、退出重开、再次读取实体。核对创建前后原有 Edge/Face、群组和属性，必要时通过 Ruby Console 运行仓库内的宿主验收脚本。**Mock 测试不能替代这些操作。**

## 常见问题

| 现象 | 排查方向 |
|---|---|
| 菜单不存在 | 扩展是否启用，是否有旧版命名空间冲突，Ruby Console 中加载错误 |
| PDF/DXF 不可导入 | Python 环境、`pymupdf` / `ezdxf` 安装与进程权限、文件路径/编码 |
| 转换被拒绝 | 查看日志的未知尺度、裁剪/图层/不可见笔画、DXF 坐标/单位与退化路径 |
| 只生成折线 | 不能把它当原生圆弧；用已知圆弧样件排查，禁止放宽门槛 |
| SKP 出现异常 Face/Edge | 停止使用，保留原件与日志，在副本中复现并回滚 |
| 文字丢失 | A 模式文字尚未实现；应出现缺失/不支持报告，若静默跳过则视为缺陷 |

## 回退

禁用本 TEST 扩展并重启；在确保无重名加载器冲突后恢复历史 RBZ 和 SKP 备份。详见 [回退与发布规范](RELEASE_ROLLBACK_ZH.md)。
