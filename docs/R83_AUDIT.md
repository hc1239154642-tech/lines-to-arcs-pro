# Lines To Arcs 3.0.0-beta.12｜R8.3 原生顶点、T 字分割与实体回读复审

**状态：3.0.0-beta.12-r8-test.3，TEST ONLY。Windows SketchUp 2026 宿主 NOT_RUN，独立第二审查 NOT_RUN。**

## 真实开发证据链

1. **代码首轮** [45309560784](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45309560784)：Ruby 历史回归失败，根因是 P1 构建 topology review JSON 时提前引用了未初始化的请求数组。修复：在第一次引用前赋值，只调整顺序。
2. **第二轮** [45309734443](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45309734443)：Ruby 回归只剩 R8.2 旧版负例断言失败。R8.2 期待 CONNECT 在开启事务前被拒；R8.3 对已确认的线性连接会执行创建事务，而旧 FakeModel 缺少真正的 Vertex 和 add_line，此时**应该发生单事务 abort**。将 R8.3 分支中的负例更新为检验 Starts=1、Aborts=1、Commits=0、原始根不污染，原 R8.2 分支测试未改。
3. **第三轮** [45309923577](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45309923577)：Python、Ruby、Mock、RBZ 构建与回读全部通过；R8.3 测试脚本包括继承用例 **34 tests / 146 assertions / 0 failures / 0 errors**。安装包、Manifest 与 SHA-256 CI Artifact 成功产生。

## 能证明什么

- 逻辑可为**单个**人工批准的线性 T 字、十字、精确端点连接生成同一个 SketchUp Entities 上下文的分割计划。
- 数值误差、分割后极短边、小于 0.10mm 数值与移动预算、非同一 Z 平面、多连接点、闭合曲线、原生 ArcCurve 原生曲线拆分等不可证明的输入被明确拒绝。
- 在专用 Ruby FakeSketchUp 中按同坐标维护 Vertex 身份，并用 `Vertex#edges`、实际 `Sketchup::Edge` 数、端点几何与共同 Vertex 做回读；**故意让相同坐标产生两个不同 Vertex 时不能 PASS**。
- 单一事务由原有 `VectorPDFPreviewTool#commit` 统一启动与回滚；只有成功通过 `R83NativeTopology.verify_group!` 才记录本次独立连接群组 `topology_connection_certified=true`，根群组整体仍标 false。
- 非连接的全部其他笔画不受影响，旧 beta.7 和 R4～R8.2 安装包/分支均保留，插件安装 ID 独立。

## 尚未证明什么（阻断 Stable）

- Windows SketchUp 2026 的真实 `Vertex` 身份、自动 Edge 分割合并行为、生成 Face、副本 SKP 重开及 Undo/Redo，**尚未实际运行**。脚本 `tests/sketchup_2026_r83_native_gate.rb` 已准备，必须在明确的空白保存测试 SKP 内执行。
- 本次原生连接范围限于**每次导入一个、涉及两条非闭合线性路径**。并不支持任意多交点/多分支网络、自动重合线清理、原生圆弧精确保留性分割、跨层 Z 的互通或真实 3D 立交判断。
- 真实源图的物理尺度精度，人工辨识的语义正确性，独立第二 Agent 复审、SketchUp 2026 兼容性以及大型项目性能均未获得验收。

## 后续节点

1. R8.3-Host 实机：专用已保存空白 SKP → 同 context 的 3 支 T 字，核对唯一 Vertex → Undo → Redo → save_copy → reopen → JSON，严格区分 builder 验收和 PDF/SVG/DXF 整链验收。
2. R8.4：按组件化拓扑关系进一步支持多连接点、分组合法重建及有原生曲线的安全拆分；先证伪不做猜测；继续真实文件压力测试。
3. 仍坚持三轮故障注入、二分最小反例、独立审查，Host 未通过不合并到 main 或 Stable。
