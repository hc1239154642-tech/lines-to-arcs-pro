# Lines To Arcs 3.0 — LTA-011 Vector Import P0 TEST

**状态：可安装的功能候选，尚无 Windows SketchUp 2026 实机验收；不得称 Stable。**

## 本轮实现（P0）

1. 新增工具条/Extensions 菜单：**Import Vector PDF → Curves [P0 TEST]**。
2. Python/PyMuPDF 从指定 PDF 页直接抽取 **stroked vector path** (`l`, `c`, `re`, `qu`)，不栅格化；逐条保留来源路径编号、颜色及线宽元数据。
3. 三类显示尺度：**页宽（mm）**、**两点已知距离（mm）**、**PDF 点数显示单位**（明确未标定）。所有转换在模型根部 XY 平面；PDF 上方朝下的 Y 坐标翻转到 SketchUp Y 朝上。
4. Bézier 使用递归 de Casteljau 细分，并对每段保存保守控制点到弦段的偏差上界；曲线候选交给原有 `HybridEngine` 识别 line、arc、closed_circle，**不以任意 Bézier 冒充原生圆弧**。可认证圆弧调用已有 `SketchUpBuilder.create`，几何超差则保留以有误差上界描摹的普通 Edge Curve（在独立群组内）。
5. 原有 LTA Gate+Alpha 折线/图片功能未删改；新增 PDF 独立预览工具，**蓝色 = 数学拟合成立，不代表来源图纸测量精度成立；橙色 = 保留采样路径**；Enter/单击确认，Esc 取消。
6. 提交前核对 PDF 文件 SHA-256、活动模型/编辑上下文、根实体清单与 Edge/Face；在一个 SketchUp operation 中创建独立根群组。失败 `abort_operation`；返回的 Edge 数量及端点必须回读校验。
7. 生成父群组及子曲线群组记录 SHA、页码、标定、类型、矢量扁平化/输出误差；**真实图纸尺寸不认证**。

## 安装与首次测试

**独立测试扩展安装包：** `Lines_To_Arcs_3.0.0-beta.7_LTA011_VectorPDF_P0_TEST.rbz`

- 在 SketchUp 2026 Windows 中先禁用其他 Lines To Arcs 版本并重启；不要在同一进程启用多个同命名空间的 TEST。
- 本测试版外部 PDF 读取依赖用户自行安装的 **Python 3 + PyMuPDF**，不包含 PyMuPDF 二进制。Windows 常见安装：`py -3 -m pip install pymupdf`。如 `py -3` 不可用，适配器依次尝试 `python` / `python3`；无法调用时直接拒绝并显示错误，不修改模型。PyMuPDF 采用 AGPL／商业授权体系，商业再分发前请评估许可。
- 扩展管理器安装 RBZ 后，以一个**空白、已保存的测试 SKP**开始。
- `Import Vector PDF → Curves [P0 TEST]` → 选择随包附带的 `fixtures/vector_known_circle.pdf` → 页码 `1` → `Page width (mm)` → `200.00`。
- 预期预览：一条闭合圆拟合候选、一条直线拟合候选；确认后应只有**一个根级输出群组**，其中有 **1 个原生 Sketchup::ArcCurve（R30mm，圆心 X=100 Y=100）** 和 **1 条原生 Edge 直线**。必须运行 `tests/sketchup_2026_vector_pdf_gate.rb` 进行实机回读；零圆弧不得宣称通过。
- 另一个开放圆弧样件：`fixtures/vector_known_open_arc.pdf`，同样按 200mm 页宽导入，理论 R20mm 四分之一圆弧；真实 ArcCurve 还需独立宿主验收。

## P0 已知限制／阻断

- PDF 的**描边向量路径**优先。仅填色轮廓、扫描 PDF/纯嵌入图片、加密 PDF、虚线/透明描边以及带旋转属性的页，在 P0 中明确拒绝或者显式标记忽略；不静默当作成功。
- 此版本只允许**单页、根级 XY 平面、人工输入页面真实比例**。默认 PDF 页面在纸张上的物理尺寸**不等于**工程实物尺寸。误差 ≤0.10mm 只约束标定坐标下「源 PDF 路径到输出几何」的数学转换层，绝不证明原始设计图纸或打印扫描的真实尺寸。
- Clip path、OCG 隐藏图层、PDF 自定义页面坐标、变形文字转轮廓、超复杂复合形状尚未完整识别与独立宿主验证。复杂图纸不得直接用于生产；P1 必须完善。
- 限制：单 PDF ≤40MB、每页至多 500 个描边子路径、单条最多 12k 点、全页最多 60k 点。超限明确拒绝；不通过有损抽样掩盖漏线。
- Python 读取器为外部依赖。SketchUp Ruby 本身没有内建通用 PDF 路径提取 API。另需真实 SketchUp 2026 Windows 实机验证、保存重开、撤销/重做和复杂真实文件矩阵；当前为 **TEST 候选**。

## 验收分层与证据

- Python + PyMuPDF 实际矢量 PDF 抽取：本地执行。
- Ruby 3.3.8 数学拟合 / 校验：本地执行。
- SketchUp API Mock：模拟独立群组和事务故障注入。本地执行。
- SketchUp 2026 Windows 原生 API：**未执行**；严格脚本已提供，但不能凭脚本存在宣称通过。
- 独立第二 Agent 审查：**未执行**。

详见 `docs/LTA011_阶段实施矩阵与质量门槛.md`、`audit_logs/`、`tests/`。
