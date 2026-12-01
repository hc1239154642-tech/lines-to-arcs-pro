# Lines To Arcs 3.0 — Point3D 输入修复实机测试包

**性质：TEST ONLY。不是 Stable，不用于未经备份的生产模型。**

本测试包用于验证 beta.7 只读诊断中的“输入无效，25 个点”问题。当前源码新增：
- 数组点（单位 mm）和 Point3d-like 输入归一化；
- SketchUp Length 坐标通过 `to_mm` 转为毫米；
- 非法点索引、输入类型和首点摘要诊断；
- 25 点输入与英寸→毫米转换回归。

## 安装前保护

1. 复制一份测试用 SKP，原文件不要直接测试。
2. 在 SketchUp 扩展管理器中禁用其他 Lines To Arcs 3.0 beta / TEST 变体，避免共享 Ruby 命名空间重复加载。
3. 关闭并重新启动 SketchUp 2026。
4. 通过扩展管理器安装本 RBZ；确认插件菜单出现 `Diagnose Selection (read-only)` 和 `Preview & Convert`。

## 实机测试顺序

### A. 25 点直线链（首要复现项）
1. 在空白测试模型中建立一条由 **25 个顶点、24 条 Edge** 组成的直线链；不要用单条 Edge 代替。
2. 只选中这 24 条 Edge。
3. 打开 Ruby Console，执行菜单 `Extensions/Plugins → Diagnose Selection (read-only)`。
4. 预期：不再笼统报“输入无效，25 个点”；若几何为共线且满足认证，应输出 `ACCEPT line: 25 samples`。
5. 再运行 `Preview & Convert`，检查预览、提交、Undo/Redo 和保存重开。

### B. 几何边界
分别在独立测试模型/副本中验证：
- 25 点圆弧链、闭合圆链；
- 倾斜平面圆弧；
- 空间曲线；
- 带尖峰的链（应拒绝或指出异常点，不得静默删点）；
- 分叉链、面边界链、内部连接未选支线（应安全拒绝）；
- 断链、重复顶点、极短边。

### C. 单位与模型保护
- 对比输入模型的毫米坐标、预览端点、提交后端点和半径。
- 检查原模型未选对象、图层/标签、材质、面及相邻 Edge 未被破坏。
- 检查 Undo/Redo、保存/关闭/重新打开。
- 若使用 Group/Component，先进入其编辑上下文；本 beta 对任意嵌套实例的自动编辑仍有保护限制。

## 必须回传的证据

1. SketchUp 版本和 Windows 版本。
2. A 项 25 点链的 Ruby Console 完整输出。
3. 诊断结果截图、预览截图、提交后几何截图。
4. Undo/Redo 与保存重开结果。
5. 如失败，提供最小 SKP 副本和对应 Ruby Console 堆栈。

## 失败分类

- `invalid_input`：输入结构/类型/单位边界；
- `branch_topology`、`face_boundary_protected` 等：拓扑安全拒绝；
- `no_model_within_tolerance`：几何不满足 0.10 mm 数学认证；
- SketchUp API 异常：宿主环境或 API 兼容性问题。

**不要为了让案例通过而放宽 0.10 mm 阈值、自动删除点或忽略拓扑保护。** 本包的 GitHub Actions 通过不等于 SketchUp 2026 Windows 实机通过。
