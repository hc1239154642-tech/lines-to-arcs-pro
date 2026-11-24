# R8.3｜单个线性连接点的真实顶点共享与 T 字分割

**Lines To Arcs 3.0.0-beta.12-r8-test.3｜受控 TEST。Linux GitHub CI 不能代替 SketchUp 2026 Windows 实机。**

## 几何第一原则

R8.2 中两个独立子群组的坐标即便一样，也不代表共享 SketchUp 原生 `Vertex`。R8.3 只允许**操作者在预览里明确按 C 选择 ONE 个连接问题**；先从源采样线段生成精确分割计划，在同一个目标 `Sketchup::Entities` 内重新创建有关两条路径的所有线段，最后检查返回的 `Vertex` 对象是否真正相同、`Vertex#edges` 的分支度数是否正确。

官方 API 支持 `Entities#add_line` 并提示实体可能自动合并/分割；若实际宿主把边自动删除或创建额外几何，本轮严格拒绝而非假报成功。

## 已处理范围

- 十字交叉：两条线性路径内部相交，理应有 4 条原生分支
- T 字：一条端点位于另一条直线段内部，在交点处分割被穿过的边，理应有 3 条原生分支
- 已精确对齐的端点：理应有 2 条原生分支，但因 SketchUp 可能自动合并同线端点，若实体个数变化仍以实际回读拒绝

`R83NativeTopology.prepare` 是纯数学**无副作用**预检；`R83NativeTopology.write!` 只在原有单个 SketchUp 导入事务内执行。原有未申请连接的路径继续保留独立子群组，自动分组和剪切均不触碰既有模型。输出根群组全局拓扑认证保持 false，仅对本次明确批准并成功回读的连接群组标 `native_selected_junction_verified=true`。

## 严格拒绝情况

- 一次多于一个连接请求；同一对路径有其他未连接的交点（共享上下文会意外焊接）
- 线段过小（小于 0.10mm）、Z 不共面、数值溢出或近乎平行、不属于所选线段的交点
- 原生 ArcCurve / Circle：不会为焊接而静默炸成折线
- 任何端点间隙未先 J 对齐、闭合曲线、共线重叠、自交、原始预算 + 手工修正 + 数值/宿主保留量超过 0.10mm
- SketchUp 实际生成的 Edge 数、分割段位置、共同 Vertex、实际分支度、额外 Face 任意一项不符则抛错；上层现有 SketchUp 单事务会 abort

## 证据链

- `tests/test_r83_native_topology.rb` 使用独立 FakeSketchUp Vertex 身份注册表模拟共享实体；添加故障注入验证“相同坐标但不同 Vertex”必须失败
- 原生宿主测试门槛需要 **SketchUp 2026 Windows 实机** 按专用说明加载样件，完成 Undo/Redo、保存重开，确认分支度；CI PASS 不代表实机 PASS
- 导出日志仅包含关系选择和相关路径索引、边数、度数及保守误差；真正绘图坐标不导出
- `VERSION.json` 和 CI Manifest 继续标注 HOST NOT_RUN 与独立第二复审 NOT_RUN

## 还没有实现

一次多交点跨路径焊接；真正的圆弧/圆安全分割和恢复 ArcCurve；百万段空间索引；实际 Windows 2026 上的回读/保存重开、Undo/Redo；独立第二审查及文字导入。**不得发布 Stable**。
