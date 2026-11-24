# R7 版本化复盘与检查记录

**Lines To Arcs 3.0.0-beta.11-r7-test.2｜SketchUp 2026 Windows HOST NOT_RUN**

## 开发与核对事实

1. 第一次 GitHub CI [45302792661](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45302792661) 未通过：新增 Mock 测试使用无效的 Ruby 解构赋值。是测试脚本语法问题，不是几何算法已复现缺陷。
2. 第二次 CI [45302943106](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45302943106) 未通过：新增断言附加消息位置写法不合法。再次属于测试脚本语法错误，修复后未放宽断言。
3. 第三次 CI [45303074320](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45303074320) 全通过：R7 Mock 10 tests/21 assertions，另外 Python/旧 Ruby 回归和独立 RBZ 打包通过。
4. 再次复审发现原验收流程只在导入后记录模型，Undo 无法确认是否残留材料/图层/组件定义。R7.TEST.2 增加了**导入前空白已保存 SKP 基线采集**，Undo 后要求根实体、材料、图层可见性和组件定义清单与基线一致。
5. R7.TEST.2 CI [45303628835](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45303628835) 全通过：R7 Mock 11 tests / 25 assertions / 0 failures / 0 errors；Python 向量提取、Ruby 数学/Mock、RBZ 逐文件 SHA-256 与可重复构建均通过。

## 实际能证明的范围

- **通过**：严格判定模拟 ArcCurve 不等于普通 Curve/Edges；半径、圆心、法向、边线归属、线端点、额外根实体与篡改模型属性均有反例。
- **通过**：Mock 中未捕获实体变化、非法状态不能借助“零圆弧”打印 PASS。
- **准备就绪，但未实际执行**：真实 SketchUp 2026 Windows 空白模型导入 → 真原生 ArcCurve → Undo/Redo → Model#save_copy → 重开 SKP → 同视角/同几何回读。需要真实源 PDF 的 SHA-256、两份 SKP、导出 JSON 与截图。
- **没有做**：第二独立 Agent 审查/签署、真实 SketchUp 2026 安装与性能测试、超大位图的无损处理及 LTA-012 可编辑文字。

## 安全约束

真实宿主的编辑→撤销/重做、打开文件均由操作者在**确认当前专用测试 SKP**后执行。脚本不会替用户点击全局菜单，不允许覆盖已存在的文件；只在全部六阶段通过后输出候选 HOST PASS JSON。此 JSON 也**不是独立复审通过**，不得自动宣布 Stable。

历史 beta.7、R4 beta.8、R5 beta.9、R6 beta.10 不修改，所有阶段错误日志通过 GitHub Actions 保留。

