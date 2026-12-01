# Lines To Arcs｜版本迭代与验收状态

> 版本号是**功能与测试基线**，不代表稳定性。每轮保持原版及原测试包可回退。只有 SketchUp 2026 Windows 真实宿主验收并经独立复审后，才能将 TEST 升级为 Stable。

| 版本 | 迭代节点 | 功能交付与证据 | 发布状态 |
|---|---|---|---|
| 3.0.0-beta.7 | 不可变原始基线 | 原始 RBZ、源码拆分 ZIP、第三轮局部修复等见 immutable_baselines | **IMMUTABLE BASELINE** |
| 3.0.0-beta.7-LTA011 P0 TEST | P0 | 矢量 PDF、标定、原生 ArcCurve 模拟验收、回滚 | **TEST / HOST NOT_RUN** |
| 3.0.0-beta.7-LTA011 P1 Round3 TEST | P1 | SVG/DXF/PDF、几何变换、边界拒绝、文本缺失诊断入口 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.8-r4-test.1** | **R4** | A0–A5/已知尺寸/显式源单位标定，raw ImageRep 读取，文本零遗漏拒绝，独立安装身份与哈希清单；GitHub Actions 三组通过 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.9-r5-test.1** | **R5** | 新增数字几何与参考尺度误差证书，不确定性未知不默认为零；安装包独立 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.10-r6-test.1** | **R6** | 真实 PDF CropBox/MediaBox 外不可见线条安全门槛；未支持裁剪明确拒绝 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.11-r7-test.2** | **R7** | 严格原生 ArcCurve 样件真值判定；Undo/Redo、保存副本与重开分阶段验收脚本；故障注入 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.12-r8-test.1** | **R8** | 交叉/T 字/重叠/端点间隙诊断，J 端点对齐、U 撤销、再拟合并合并误差预算 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.12-r8-test.2** | **R8.2** | 逐交叉点编号、显式保留独立/请求连接、撤销、几何变化选择失效、日志持久化；原生连接暂拒绝 | **TEST / HOST NOT_RUN** |
| **3.0.0-beta.12-r8-test.3** | **R8.3** | 仅对单个人工确认的线性交叉/T 字/共端点进行同一 Entities 原生重建、分割、shared Vertex 回读；不支持多交点或原生圆弧拆分 | **TEST / HOST NOT_RUN** |
| **R8.4-STD SPEC.1** | **R8.4 统一精度与拓扑标准** | 统一 0.10mm 全链路误差预算、图像/矢量/三维采样颗粒度、拓扑语义与原生实体回读门禁；文档及 JSON 契约，未修改运行时代码 | **DESIGN ONLY / NO RBZ** |
| 3.0.0-beta.13-r9-test.1 | R9（后续） | LTA-012 A 原生可编辑文字 | **PLANNED** |
| 3.0.0-beta.14-r10-test.1 | R10（后续） | LTA-012 B 文字轮廓独立转换 | **PLANNED** |

## R4 逐项复盘（仓库实际代码和 CI：45298507752）

| 编号 | 项目 | 核查结论 | 尚缺的证据 |
|---|---|---|---|
| R4-01 | SVG/DXF/PDF 向量曲线适配及边界保护 | 源码及 Python 单测通过 | 跨软件真实数据、SketchUp 实机 |
| R4-02 | 三种尺度标定、无猜测默认值、A0–A5 单一真值 | 代码和 Ruby 回归通过 | 纸质图纸/扫描畸变真实标定 |
| R4-03 | 大图保线像素读入、raw data 校验 | 代码和 Ruby Mock 通过 | 64M 以上大图算法、内存/时间压力 |
| R4-04 | 原生 ArcCurve 真值、0.10mm 与撤销安全 | **Mock 和数学门槛通过，不是宿主验收** | 真实 ArcCurve 类/半径/圆心/端点、Undo/Redo、保存重开 |
| R4-05 | PDF/DXF 文本不静默遗漏 | P0/P1 明确拒绝，CI 通过 | LTA-012 可编辑 A 模式及乱码/字体处理 |
| R4-06 | 独立 TEST RBZ/逐文件哈希/版本回退 | CI 构建、解包及再构建通过 | Windows 实机安装及卸载 |
| R4-07 | 独立第二审查者 | 未执行 | 审查报告及失败注入复核 |

## 研发门槛

- G0：源码能解析、构建动作成功；**不等于功能正常**。
- G1：纯数学测试通过。
- G2：适配器真实测试文件与 Mock 事务通过。
- G3：真实 SketchUp 2026 Windows 创建原生实体与模型回读通过。
- G4：独立审查及生产验收；只有此时才允许 Stable。

下一轮 R5 专注几何误差证书和参考尺度的误差传播，未知尺度或不确定度不得计为零；若合成误差超过 0.10mm，应显示不达标，而不是降低门槛。
