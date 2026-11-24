# R5｜Lines To Arcs 3.0.0-beta.9-r5-test.1 — 几何与比例误差证书

**状态：TEST。仅纯 Ruby / Python / Mock 自动化通过后才允许发布 TEST 安装包，未完成 Windows SketchUp 2026 实机及独立复审。**

## 为什么增加这一模块

以往 0.10mm 的数字曲线重建门槛容易被误读为整张源图具有 0.10mm 的真实测量精度。实际线条拟合、扫描定位、打印畸变、尺度标定、最终 SketchUp 原生实体回读是不同误差源，不能混为一谈。

新增 `PrecisionCertificate`，不修改 beta.7 Hybrid 公式，不放宽 Strict/Reject/0.10mm 约束，不伪造未知精度。

## 数学规格与边界

定义：数字几何输出上界 `E_geometry`（mm）、真实参考长度 `D_ref`（mm）、参考长度不确定度 `U_ref`（mm）、输出点相对原点的最大距离 `R_max`（mm）。

当且仅当真实参考长度和其不确定度均给定，且图纸按**单一均匀尺度因子**变换时，可构造保守的参考尺度影响上界：

```text
E_scale = R_max * (U_ref / D_ref)
E_known = E_geometry + E_scale
```

该估计是保守位置界，不是完整物理误差。缺失 `U_ref` 时 `E_scale = null`，不能视为零。仅声明矢量单位（如 mm、cm、in）不构成真实绘图比例证明，因此也不可将 `E_scale` 认定为零。坐标非法、长度负数或 NaN/Infinity 立即拒绝。

记录字段：

- `geometry_only_bound_mm`、`geometry_gate_passed`：数字几何误差是否 <=0.10mm。
- `reference_scale_error_bound_mm`：已知参考尺度产生的保守上界；缺失为 null。
- `known_combined_error_bound_mm`、`known_combined_gate_passed`：仅在两个数字界均已知时提供；未知时 null。
- `physical_total_error_certified`：固定 false，因为打印、扫描、图纸源误差和 SketchUp Windows 原生回读未获证实。
- `incomplete_evidence`：仍需补齐的证据类型。

## 生产安全和日志

Vector PDF / SVG / DXF 导入每笔画新增 `precision_certificate_json` 属性；预览导出 JSON 日志也保留数字几何门槛、尺度界和 UNKNOWN/FAIL，不记录原始文件绝对路径与笔画坐标。现有单一操作事务、单独群组、模型校验、用户排除/回退逻辑不改变。若证书本身发现非法数字，操作回滚。

## 验收证据范围

- 数学模块：本地 11 tests / 40 assertions 通过；推送 CI 后应重新执行并保存结果。
- P1 预览 Mock：需检查输出群组内证书 JSON、实际参数为非物理认证。
- R5 包需独立于 R4 和 Round3 安装目录；逐文件 SHA-256、CRC 和确定性构建。
- **未完成：** 真实扫描/绘图物理标定、SVG/DXF 复杂边界及全链路 R6、Windows SketchUp 2026 R7、第二 Agent 独立复审。
