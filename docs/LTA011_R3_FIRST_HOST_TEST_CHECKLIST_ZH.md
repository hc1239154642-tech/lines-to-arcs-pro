# Lines To Arcs beta.12 R83｜第一轮 SketchUp 2026 实机测试清单

> 本清单对应 R3 TEST 候选包。安装包只用于测试，不代表稳定版或实机认证已经通过。必须记录实际结果；未执行项保持 NOT RUN，不得改写成 PASS。

## 0. 测试对象与环境

- 产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 内部版本：`3.0.0-beta.12-r8-test.9`
- 目标宿主：Windows + SketchUp 2026（Ruby 3.2）
- 包分类：TEST ONLY
- 测试模型：新建空白测试模型；不要使用唯一生产模型
- 安装前备份当前 R83 插件目录及测试模型

## 1. 安装包真实性核验

1. 从仓库 `artifacts/` 下载以下三个文件：
   - `Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz`
   - 对应 `.sha256`
   - 对应 `.manifest.json`
2. 从仓库 `tests/r83/R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb` 下载宿主验收脚本；本清单即为随仓库提供的实机测试清单，不需要解压外层 GitHub Actions Artifact。
3. PowerShell 执行：

```powershell
Get-FileHash .\\Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz -Algorithm SHA256
```

4. 将结果与 `.sha256` 文件逐字比对，并核对 manifest 中的 `package_sha256` 与 `package_bytes`。
5. 使用 7-Zip 打开 RBZ，在 `lines_to_arcs_3_r83_nativejunction_test/BUILD-IDENTITY.json` 读取内嵌构建身份，核对：
   - `classification = TEST ONLY`
   - `source_commit = 70051adfc478861c19ac7617b843bb324860982a`
   - `source_baseline_rbZ` 指向 beta.12 R83 基线
   - `source_baseline_sha256` 与 manifest 一致
   - `host_acceptance` 明确为 REQUIRED
6. 本包的 ZIP 结构、条目 CRC32 与回读已完成核验；这不代表 GitHub Actions 自动测试或 SketchUp 宿主验收已通过。
7. 若文件缺失、SHA 不符、构建身份不一致，停止安装，结果记为 FAIL。


## 2. 安装与加载

1. 关闭所有 SketchUp 进程。
2. 备份并移出旧版同名测试扩展，避免同名目录重复加载。
3. 启动 SketchUp 2026，通过 Extension Manager 安装 R3 RBZ。
4. 重启 SketchUp。
5. 检查 Plugins 菜单及工具栏：
   - 中文名称完整
   - 图标完整
   - 无重复工具栏
   - 无 Ruby Console 启动异常
6. 打开 Ruby Console，执行随包提供的 `R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb`。使用实际解压路径，不要猜测路径。
7. 保存完整 Ruby Console 输出和弹出的验收结果。脚本失败时保留第一条异常及完整 backtrace。

## 3. 既有功能兼容性（P0）

- [ ] 原有手动端点对齐 `J` 正常工作
- [ ] 手动对齐累计移动不超过 0.10 mm
- [ ] `U` 撤销最近一次手动对齐
- [ ] 源几何变化后旧连接决定失效并要求重新审核
- [ ] `N/P` 切换拓扑问题
- [ ] `K` 明确保持分离
- [ ] `C` 只提出连接请求，不绕过批准门禁；三维空间拓扑禁用 `C`，只能明确保持分离
- [ ] `B` 撤销最近一次连接决定
- [ ] `T` 查看问题分类、逐项决定和三维问题位置
- [ ] `L` 导出诊断日志
- [ ] `Tab` 切换笔画
- [ ] `F` 显式保留源折线
- [ ] `X/R` 排除/恢复路径
- [ ] `Enter` 确认，`Esc` 取消
- [ ] 取消或预检失败后模型实体数量不变

## 4. DXF / SVG / PDF 原生几何

使用独立测试文件，记录每个输入文件 SHA-256、单位、标定方式和预期几何。

- [ ] DXF ARC：输出原生 ArcCurve，检查圆心、半径、法向、起止端点
- [ ] DXF CIRCLE：输出原生闭合圆，检查 ArcCurve 与闭合性
- [ ] LWPOLYLINE 正/负 Bulge：方向和端点正确
- [ ] 混合 LINE + ARC：顺序、分段数量和 ArcCurve 数量正确
- [ ] 两段及多段不同圆心 ARC：不得错误合并为一个圆
- [ ] 非法/断裂/不支持 SPLINE：明确拒绝或按已定义策略处理，不得静默丢段
- [ ] 0.10 mm 误差预算超限：必须拒绝
- [ ] 选择 sampled fallback 时：离散误差计入总误差预算

## 5. 拓扑审核与原生连接

- [ ] 交叉、T 字、内部顶点交叉分别显示
- [ ] 每个问题显示中文分类、来源笔画、线段和稳定 Issue ID；当前问题位置在预览中高亮
- [ ] 保持分离后仍保留各自独立实体
- [ ] 未批准的连接请求不能进入 reviewed prepare
- [ ] 批量批准仅包含明确选择的 Issue ID
- [ ] 同一笔画对存在第二个未处理接触时，拒绝自动焊接
- [ ] 多连接点共点或重复分割时拒绝
- [ ] 连接图任意待重建 stroke 若还接触图外 stroke，未审核时必须阻止 batch prepare
- [ ] 明确 KEEP SEPARATE 图外接触后，允许其他已批准连接安全构建
- [ ] 相邻线段正常连续不误报；相邻反向回折必须报告自相交
- [ ] 大尺度近乎平行但实际相交的 2D/3D 线段不能漏检
- [ ] 大尺度近乎平行但不共线的线段不能误报共线重叠
- [ ] 构建后检查原生 SketchUp Vertex 的共享关系和度数
- [ ] 每条输出 Edge 的 persistent_id 可追溯到来源笔画/实体句柄

## 6. Group / Component 恢复

- [ ] 选中普通 Group 恢复曲线
- [ ] 原 Group 保留，或按既定事务规则正确更新
- [ ] 实例变换、嵌套路径和属性不丢失
- [ ] 普通 Component 可安全恢复
- [ ] 共享 ComponentDefinition 被保护，不得误改其他实例
- [ ] 嵌套共享定义被保护
- [ ] 每条输出 Edge 的 `source_output_edge_persistent_id` 与实际 `edge.persistent_id` 一致
- [ ] `source_edge_persistent_id_hint` 必须属于该笔画的 `source_edge_persistent_ids_json`，并明确标记为最近中点提示
- [ ] 上游 DXF handle 元数据保留；无一对一依据时不得虚称精确一对一映射

## 7. 事务、保存与回退

- [ ] 正常转换后 Undo 一次，完整恢复原状
- [ ] Redo 一次，重建结果一致
- [ ] 在构建中注入失败，事务整体回滚
- [ ] 失败后不残留空 Group、半条 ARC 或悬空属性
- [ ] 保存 SKP、关闭 SketchUp、重新打开
- [ ] 重新打开后 ArcCurve、Vertex、来源属性及审核 JSON 仍在
- [ ] 再次 Undo/Redo 无异常

## 8. 每个案例必须记录

| 字段 | 记录内容 |
|---|---|
| Case ID | 唯一编号 |
| 输入文件 | 文件名及 SHA-256 |
| 环境 | SketchUp 版本、Windows 版本 |
| 操作 | 具体步骤和参数 |
| 预期 | 原生实体、数量、尺寸、拓扑关系 |
| 实际 | 截图、实体检查、控制台输出 |
| 结果 | PASS / FAIL / NOT RUN / BLOCKED |
| 缺陷 | 最小失败案例、复现步骤 |
| 回归 | 修复提交及复测结果 |

## 9. 验收判定

- 工具栏出现不等于插件验收通过。
- Ruby Console 无异常不等于几何正确。
- 实体数量正确不等于 ArcCurve、圆心、半径和端点正确。
- 预览审核通过不等于原生 Vertex 已共享。
- 本地 Ruby 测试不等于 SketchUp Windows 宿主测试。
- 所有 P0 项、事务回滚、保存重开及来源追溯完成后，才算第一轮实机测试完成。
- 未完成项目明确记为 NOT RUN / BLOCKED，不得核销。


## 10. R3.1 3D 拓扑去重补充
- [ ] 两条多段线在同一内部顶点相交：审核列表仅出现一个稳定问题，关联 4 个线段组合。
- [ ] 内部顶点与另一条线段相交：仅出现一个空间 T 字问题，保留 2 个关联线段组合。
- [ ] 同一位置不同类型的接触不得被错误合并。
- [ ] 不同空间位置的同类型问题不得被合并。


## R3.3 3D 端点—线段近接
- [ ] 开放笔画端点靠近另一笔画线段内部，距离 ≤ 0.10 mm 时报告空间端点—线段间隙。
- [ ] 靠近另一笔画内部顶点时只报告一次，并保留两条相邻来源线段。
- [ ] 靠近另一笔画外部端点时只生成端点—端点间隙，不重复报告。
- [ ] 3D 间隙仅分类，不得产生原生连接或焊接。


## 11. R3.4 人工决策重基与共享审核会话
- [ ] 在 Vector P1 中构造一个无关笔画和多个交点；排除无关笔画后，原 Issue ID 保持稳定。
- [ ] 一个交点选择 CONNECT、另一个选择 KEEP SEPARATE；提交重建审核快照后，两项决定都必须保留。
- [ ] Batch graph 同时连接多个明确批准的交点，其他接触保持分离；不得把 KEEP SEPARATE 丢成未审核。
- [ ] Group/Component Recovery 与 Vector P1 使用同一 `TopologyReviewSession.apply_decisions`；Group Recovery 仍不开放跨笔画焊接。
- [ ] 输出 Edge 的审核 session JSON 与 decisions JSON 可读回，且与提交前一致。

## 12. R3.5 三维端点—线段间隙审核
- [ ] 三维开放端点靠近另一笔画线段内部时，报告 `spatial_endpoint_to_segment_gap`。
- [ ] 未选择 KEEP SEPARATE 时禁止提交；选择 CONNECT 必须被拒绝。
- [ ] 选择 KEEP SEPARATE 后，审核决定写入共享 Session；不得产生共享 Vertex 或几何焊接。
- [ ] 内部顶点相邻两段只报告一次并保留两个来源线段；外部端点不重复生成端点—线段间隙。

## 13. R3.6 二维精确端点默认分离例外
- [ ] 两条笔画端点精确重合时，默认保持两个实体分离，不自动焊接。
- [ ] 默认状态不强迫用户按 K；无 CONNECT 决定时不得生成原生连接计划。
- [ ] 未经显式 CONNECT / shared-session approval，`prepare_reviewed` 必须拒绝。
- [ ] 用户明确 CONNECT 后，输出一个共享原生 Vertex，度数为 2；Undo 后恢复两个源笔画。
- [ ] 用户选择 KEEP SEPARATE 时仍可保存明确的分离决定。

## 14. R3 构建证据完整性
- [ ] `BUILD-IDENTITY.json` 包含完整测试文件 SHA-256 清单。
- [ ] `R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb` 的 SHA-256 与 manifest 一致。
- [ ] 本清单自身 SHA-256 与 manifest 一致。
- [ ] source_commit、source_tree、RBZ SHA-256 和测试证据清单可相互核对。


## 15. R3.9 DXF 来源追溯链
- [ ] DXF LINE 的 Entity Handle、文件 SHA-256、原始线段参数与单条导入 Edge persistent_id 一致。
- [ ] LWPOLYLINE 每个直线段分别映射到其输出 Edge；混合 LINE/Bulge 的两个子项分别回读。
- [ ] ARC/CIRCLE 象限映射到同一 ArcCurve Edge 集合，映射范围明确标记为 analytic component，不得伪称一对一。
- [ ] 每条导入 Edge 都能反查 source document SHA-256、Entity Handle、source segment index 和输出 Edge persistent_id。
- [ ] R8.3 native graph 保留 source segment → graph Edge 映射。
- [ ] Group Recovery 保留 DXF segment → imported Edge persistent_id → recovered output Edge persistent_id 三段映射。
- [ ] 两个 DXF 文件使用相同 Entity Handle 时，document-scoped handle index 不得串线。
- [ ] 最近来源 Edge 仅作为 hint；输出 Edge persistent_id 必须与实际 SketchUp Edge persistent_id 一致。

- [ ] GitHub Actions 作业必须产生实际步骤记录、日志与测试报告；空步骤/无日志作业不得计作 PASS。

- [ ] 当前验收基线提交为 74840bfe55e71332bfe1a4e8b6a810bf02d89497；CI 作业必须产生实际步骤、日志及制品后，才允许核销源码回归与 RBZ 构建。


## LTA-012 选区闭合轮廓、分支与面边界安全转换（P0）
- [ ] 最小四边矩形（4 条 Edge、4 个唯一 Vertex、1 个闭合回返点）被识别为 closed chain，并强制分成 4 个端点锁定直线段；误差上界不超过 0.10 mm。
- [ ] 每边细分的矩形闭环仍通过 Hybrid composite 拟合；不得因支持最小四边矩形而破坏原有复合拟合。
- [ ] 不带 Face 的圆形闭合轮廓被识别为 closed chain，输出原生 SketchUp ArcCurve/Circle，检查圆心、半径、法向和闭合性。
- [ ] 带 Face 的矩形边界走非破坏性副本路径，在独立 Group 中重建 4 条直线 Edge；原 Face、原边、面积、材质、属性和连接关系保持不变。
- [ ] 带 Face 的圆形边界走非破坏性副本路径，在独立 Group 中创建原生 ArcCurve/Circle；原 Face、原边、面积、材质、属性和连接关系保持不变。
- [ ] Group 输出使用当前活动编辑上下文与 edit_transform 定位；嵌套 Group / Component 的世界坐标不得偏移。
- [ ] 闭合环附带一个已选分支短枝时，只提取简单 2-core 闭合环作为独立副本；分支边保留并逐项报告。
- [ ] 无闭合环的真实 T 分支继续拒绝；报告分支 Vertex persistent_id、度数、关联 Edge persistent_id 和世界坐标。
- [ ] 闭合环与不连通分支同时选中时，闭合环不得被另一连通分量污染。
- [ ] 非破坏性副本故障注入后无残留 Group/Edge；原 Face/Edge 快照完全一致。
- [ ] 非破坏性副本 Undo/Redo 只撤销/恢复输出 Group，不改变原 Face/Edge。


## 16. R3.1 同组拓扑隔离、重复转换与复杂变换（本轮新增 P0）

### 16.1 KEEP SEPARATE 同组拓扑冲突
- [ ] 在同一个源 Group / Entities 中创建两条不同边链，并让它们共用同一个原生 Vertex；执行 KEEP SEPARATE 副本转换时，必须在创建结果组之前拒绝整批。
- [ ] 记录错误信息必须明确指出共享 Vertex 和冲突边链；不得自动拆成多个结果组，也不得悄悄改写成 CONNECT。
- [ ] 拒绝后源 Edge、Vertex、Face、Group 均保持有效；结果 Group 数量不增加。
- [ ] 两个不同 Vertex 的世界坐标端点完全重合或落入原生匹配容差时，同样拒绝整批。
- [ ] 同一 ComponentDefinition 被不同实例引用时，源 Vertex persistent_id 相同但实例路径不同；只要世界坐标不冲突，应允许作为不同来源上下文进入同一批次。
- [ ] 不同实例变换后若端点在世界坐标中重合，仍必须拒绝；不能因实例路径不同而绕过空间冲突检测。
- [ ] 输出写入后再次检查结果 Edge 的原生 Vertex persistent_id 与坐标；若 SketchUp 已将不同边链焊接，必须触发事务回滚，不得保留部分结果。

### 16.2 重复转换与输入指纹
- [ ] 对同一模型、同一源 Edge persistent_id、同一实例路径、同一源变换、同一目标编辑上下文、同一拟合参数及容差重复执行，第二次必须拒绝并定位到已有结果组。
- [ ] 重复拒绝前后，模型 Group 数量、原始 Edge、已有结果组和结果组几何保持不变。
- [ ] 仅改变源 Edge、实例路径、旋转、镜像、缩放、平移、目标编辑上下文、拟合参数或容差时，指纹必须相应改变。
- [ ] 同一 ComponentDefinition 的多个实例可以拥有相同源 Edge persistent_id；必须使用实例路径区分，不得错误地整批拒绝。
- [ ] 关闭并重新打开 SKP 后再次执行同一批输入，仍能从结果组属性识别重复结果。

### 16.3 复杂变换与混合来源
- [ ] 普通 Group 平移、旋转及嵌套 Group 变换后，输出世界坐标与拟合结果一致。
- [ ] Component 实例旋转、镜像及非均匀缩放后，输出坐标正确。
- [ ] 同一个 ComponentDefinition 的两个不同实例同时选中，来源 Edge persistent_id 重复时仍能分别采集、拟合和输出。
- [ ] 同一批次混合嵌套 Component、Group 和不同 Entities 来源时，所有输出 Edge 仍位于一个结果 Group 的同一 Entities 中。
- [ ] 不得生成按来源、边链或曲线类型拆分的子组。
- [ ] 输出后逐链核对世界坐标、端点方向、边数和来源映射；坐标超出误差预算时整批回滚。

### 16.4 结果组元数据与生命周期
- [ ] 结果组保存 schema、algorithm_version、input_fingerprint_sha256、result_group_persistent_id。
- [ ] 结果组保存源链数、源 Edge 数、源 Edge persistent_id、实例上下文路径、来源信息。
- [ ] 结果组保存每条来源链的变换矩阵、拟合参数、输出类型及最大误差上界。
- [ ] 属性读回后，源 Edge ID、上下文路径、变换矩阵、拟合参数和输出 Edge 数量相互一致。
- [ ] 保存、关闭并重新打开 SKP 后，以上元数据仍可读回。
- [ ] 一次 Undo 删除完整结果组；一次 Redo 恢复完整结果组及其元数据。
- [ ] 本轮脚本已提供自动重复检测和元数据写入；重新生成、按来源定位及专用整组删除 UI 属后续功能，不得将元数据存在误报为这些 UI 已实现。

**结果记录：** 上述每项均须保留 PASS / FAIL / NOT RUN / BLOCKED、SketchUp 版本、模型文件及 Ruby Console 证据。CI 静态与模拟回归不能替代 Windows SketchUp 2026 原生宿主验收。

