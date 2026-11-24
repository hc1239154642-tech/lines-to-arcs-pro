# Lines To Arcs 3.0.0-beta.11-r7-test.2 — SketchUp 2026 Windows 宿主验收

**状态：TEST / 宿主未执行 / 独立复审未执行。** 通过 CI 仅说明 Ruby Mock 和打包测试成功，不能视为 Windows SketchUp 真机验收。

## 目标

修复验收工具的弱门槛，保证零个原生圆弧绝不通过。用仓库中 **fixtures/vector_known_circle.pdf** 建立一张真实测试模型（A），用 SketchUp **编辑 → 撤销 / 重做** 检查完整回滚，并在一个全新 SKP 副本（B）中重新验证持久化的圆弧类型和几何。

在 SketchUp 2026 Windows 中，插件身份须是 **Lines To Arcs 3.0 R7 Host Acceptance TEST**，版本 **3.0.0-beta.11-r7-test.2**。首次实测禁用旧 beta.7、R4、R5、R6 后重新启动 SketchUp；不同安装目录仍共享 `LinesToArcs3` Ruby 模块常量，不允许同时启用。

## 事先准备：避免误操作真实设计文档

1. 在 Windows 自行创建 **C:\LTA_R7** 专用文件夹。仅使用空白测试模型，先保存为 **C:\LTA_R7\blank_test.skp**；**不要打开工作中的项目 SKP**。
2. 下载本版本 CI artifact，解压后安装其中的 R7 TEST RBZ；将 `fixtures/vector_known_circle.pdf` 从仓库复制为 **C:\LTA_R7\vector_known_circle.pdf**。
3. 将 `tests/r7_host_geometry.rb` 和 `tests/sketchup_2026_r7_acceptance.rb` 两个文件放到 **C:\LTA_R7**。旧版本同名脚本不等于 R7 验收脚本。
4. **先执行下面的 capture_blank! 记录根实体、材料、图层和组件定义基线，不能先导入。**
5. 在 R7 的“矢量 PDF”命令导入该 PDF，选定第 1 页，**明确采用 Page width = 200 mm**，用户确认生成单独群组（应有原生 R30 圆和 1 条直线）。不允许导入其他对象、改变当前工作编辑上下文。
5. 此步骤不能由 CI、Linux、Ruby FakeModel 代替。

## 六级逐项执行（在 SketchUp Ruby Console）

将下面命令中的路径改为当前真实、存在的测试路径；不是脚本的默认猜测路径。

```ruby
load 'C:/LTA_R7/sketchup_2026_r7_acceptance.rb'
LTAR7HostAcceptance.capture_blank!(
  expected_skp_path: 'C:/LTA_R7/blank_test.skp',
  expected_pdf_path: 'C:/LTA_R7/vector_known_circle.pdf')
# 在 SketchUp 中导入示例 PDF，页宽 200 mm；再运行：
LTAR7HostAcceptance.verify_import!(
  expected_skp_path: 'C:/LTA_R7/blank_test.skp',
  expected_pdf_path: 'C:/LTA_R7/vector_known_circle.pdf')
```

0. **导入前空白基线**：先确认根实体数量 0，记录原始材料、图层可见性、组件定义；随后才能导入。
1. **导入 & 原生 ArcCurve 真值**：必须有准确的 1 个原生圆、1 条直线、正确 R30、圆心 [100,100,0] mm、法向 +Z、圆边归属和线端点；新增零圆弧、普通 Curve、额外 Face/Edge 一律失败。命令输出 `R7 CHECK` 只是该阶段通过，不是完整验收。
2. 在 SketchUp 菜单亲自选择 **编辑 → 撤销**，再执行：

```ruby
LTAR7HostAcceptance.verify_undo!
```

3. 在 SketchUp 菜单亲自选择 **编辑 → 重做**，再执行：

```ruby
LTAR7HostAcceptance.verify_redo!
```

4. 在没有与已有文件冲突的路径，创建独立保存副本，**不允许覆盖原始 SKP**：

```ruby
LTAR7HostAcceptance.save_copy!(output_skp_path: 'C:/LTA_R7/roundtrip_copy.skp')
```

5. 在 SketchUp 菜单中选择 **文件 → 打开** `C:/LTA_R7/roundtrip_copy.skp`。确保已进入该文件后执行：

```ruby
LTAR7HostAcceptance.verify_reopened!(
  expected_copy_path: 'C:/LTA_R7/roundtrip_copy.skp')
LTAR7HostAcceptance.export_evidence!(json_path: 'C:/LTA_R7/R7_host_evidence.json')
```

只在六个阶段均实际通过后，证据 JSON 才会记录 `PASS_IN_WINDOWS_SKETCHUP_2026_CANDIDATE_FOR_INDEPENDENT_REVIEW`。该记录仍不等于独立复审完成，不能自动改 Stable。

## 防误判、故障注入和独立复核

- 只有折线、零 ArcCurve、普通 Curve、半径错误、圆心错误、法向反向、非闭合圆、部分圆弧边线丢失、外来边线、线端点错误、非空根实体、错误物理精度标记，**必须返回失败**。
- 在真实 SketchUp 中确认撤销后根实体数量为 0，而且材料、图层与组件定义清单同导入前基线一致；重做后语义几何签名与导入时完全一致；保存副本不改变当前活动 SKP 路径；重开后实体签名一致。
- 日志记录测试模型和源 PDF SHA-256（不保存完整用户本地路径）、阶段结果、实际 SketchUp 版本；保留源 PDF、原 SKP、重开副本 SKP、屏幕截图及 JSON。
- 验收证据按“代码可执行/纯 Ruby Mock、SketchUp 2026 本机实机、独立复审”分别标注，不能混用。

## 当前明确未关闭

R7 源码和 CI 仅准备了可复核的宿主验收流程。由于 GitHub Actions Ubuntu 不是用户的 SketchUp 2026 Windows 进程，**无法代替用户本机执行导入、撤销、重做或文件重新打开**。在取得原始 SKP、保存副本和真实 JSON 前，该项始终记为 `NOT_RUN`。

严格测试脚本不直接触发 Undo/Redo 或打开文件，这些是交互式的全局 SketchUp 操作，需要用户在明确的专用测试文档中执行；避免对设计项目误操作。

## R7 版本化与回退

- beta.7 基线和历史 beta.8、beta.9、beta.10 的 TEST 安装包保持不变。
- R7 使用独立扩展标识 `lines_to_arcs_3_r7_hostgate_test`，安装包独立上传，按逐文件 SHA-256 和 CRC 回读。
- 失败时：禁用 R7，重启 SketchUp，再启用对应上一版本；不要同时启用不同版本。
