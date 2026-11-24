# Lines To Arcs 3.0.0-beta.12｜R8 拓扑与人工修正审查记录

**版本：3.0.0-beta.12-r8-test.1；发布状态 TEST ONLY，SketchUp 2026 Windows HOST NOT_RUN。**

## 证据链（明确区分工具失败和几何缺陷）

| 测试轮次 | CI | 结果 | 故障性质与处理 |
|---|---|---|---|
| 第一轮 | [45305461943](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45305461943) | FAIL | R8 诊断接口 `VectorDiagnostics.topology!` 未实际纳入合并提交，预览初始化 NoMethodError；属于集成遗漏，修复后重跑 |
| 第二轮 | [45305638363](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45305638363) | PASS | 补齐诊断导出；数学、预览与老回归通过，RBZ 构建通过 |
| 边界专项 | [45306020493](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45306020493) | FAIL | 0.10mm 近邻判断 `+EPS` 与人工吸附严格阈值不一致，同时测试错误期待 Hash.new(0) 返回 nil；修正规则为严格阈值，改为零次断言 |
| 三轮复验 | [45306168066](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45306168066) | **PASS** | Python、Ruby 全历史回归和 R8 RBZ 打包全部通过，未覆盖旧版本 |

## 可证明的结果

- R8 拓扑数学：14 测试／43 断言／0 失败。
- R8 边界二分、不同 Z 共面检测与防篡改：8 测试／16 断言／0 失败。
- R8 实际 P1 预览与事务 Mock（包含继承的旧测试）：17 测试／84 断言／0 失败。
- 严格区分 `crossing` / `t_junction` / `self_intersection` / `collinear_overlap` / `endpoint_gap` / `aligned_endpoints_not_welded`。
- J 人工定位源/目标路径的 start/end；U 仅撤销预览中的手工调整；原始记录不可变；输入错误与超限不会写入现有 SketchUp 模型。
- 对原始输入移动量建立独立的保守误差上界，编辑后执行 Hybrid 重拟合和 SketchUpBuilder 原生输出误差预算预检；提交前再次校核，失败则单事务回滚。
- 日志仅保留问题类别、序号、误差界和修改事件；不记录源绝对路径和二维坐标。
- R8 TEST 使用独立 `lines_to_arcs_3_r8_topology_test` 扩展 ID，按文件 SHA-256、CRC 与可重复构建验收。

## 尚未完成／不可冒称的内容

1. **原生连通**：跨 SketchUp 子群组的端点真实焊接没有实现。坐标对齐只表示空间位置一致，不表示边线共享同一个 Vertex。
2. **交叉语义**：十字和 T 字问题被检测、显示和要求确认，但目前不会自动认定应该连接、分割，或保持跨越；精确人工分支关系设置/真正连接是 R8 后续子节点。
3. **大型文件**：为避免错误标为“检查完成”，超过 20,000 线段、400,000 空间网格引用、500,000 候选对、3,000 问题时明确拒绝，而不是静默跳过。
4. **真实宿主**：SketchUp 2026 Windows 里原生 ArcCurve、修改后保存重开、Undo/Redo、真实性能测试未运行。
5. **独立审查**：第二审查者签署未执行；不能发布 Stable。文字 A 模式与真正尺寸测量精度也未认证。

## 下一开发小节（仍属 R8，不跳过验收）

- R8.2：显示逐问题路径/分段索引、逐问题人工“保留独立 / 需要连接”选择，明确阻止尚未实现的实际连接需求。
- R8.3：安全的跨群组节点合并／T 字分割前先引入高低层拓扑映射，验证几何编辑后仍能真正回读实体连接和同一 Vertex 关系。
- R7 宿主验收持续保持 NOT_RUN，不可因为 R8 CI PASS 而自动变更。

