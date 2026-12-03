# Lines To Arcs 3.0｜R3 候选版本说明（TEST ONLY）

## 版本标识

- 产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 集成批次：`LTA-011 R3`
- 内部构建版本：`3.0.0-beta.12-r8-test.9`
- 安装包：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz`
- 源码提交：`62bc753eb4ad025ffdc2b7f82c4e697d943df1e4`
- SHA-256：`12ad1e3a767e7480a28e7172de2baccca99aef49dbd7f9500cb51eefd29154c1`

**发布级别：TEST ONLY。本文是候选构建说明，不是 Stable 正式发布公告。**

## 本轮集成内容

1. DXF LINE、ARC、CIRCLE、LWPOLYLINE Bulge 原始语义与来源信息保留。
2. 混合 LINE + ARC 复合拟合及原生曲线输出流程。
3. 多连接点拓扑图、稳定 Issue ID、CONNECT / KEEP SEPARATE 人工决定和快照失效门禁。
4. 2D / 3D 空间拓扑只读分类、数值阈值和复杂度保护。
5. Group / Component Recovery 的实例路径、变换、共享定义保护与事务回滚。
6. DXF Entity Handle → 导入 Edge persistent_id → 恢复输出 Edge persistent_id 的来源追溯链。
7. 中文界面、工具栏图标、构建身份及 SketchUp 2026 宿主验收脚本。

## 制品身份与大小

- RBZ 文件大小：218,251 bytes（约 213.1 KiB）。
- SHA-256：`12ad1e3a767e7480a28e7172de2baccca99aef49dbd7f9500cb51eefd29154c1`。
- 安装包源码树：`d4c496533c7898ed00e8fbb46a6d301ea057fbee`。
- 制品提交：`9548d71660da34c4f644632efd6f3ff26caa7f50`；该提交在源码提交之后增加构建制品和元数据，不改变 RBZ 内记录的源码提交身份。
- 以 SHA-256 和包内 `BUILD-IDENTITY.json` 识别制品，不以文件名或文件大小单独判断。

## 已核验的制品项目

- RBZ 共 54 个 ZIP 条目。
- 已对读取到的每个本地 ZIP 条目执行 CRC32 核验，未发现条目 CRC 错误。
- 已从重建的 RBZ 计算 SHA-256，并同步更新校验文件与 Manifest。
- 制品结构核验不等于功能验收，也不等于 GitHub Actions 回归通过。

## 未关闭的正式发布门禁

| 门禁 | 当前状态 |
|---|---|
| GitHub Actions 完整回归 | PASS；[Run 47078041369](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/47078041369) |
| SketchUp 2026 Windows / Ruby 3.2 安装加载 | NOT RUN |
| 原生 ArcCurve / Circle / Vertex 回读 | NOT RUN |
| 2D / 3D 拓扑人工决策与连接安全 | NOT RUN |
| Group / Component 变换与共享定义保护 | NOT RUN |
| 事务故障注入、完整回滚 | NOT RUN |
| Undo / Redo | NOT RUN |
| 保存 SKP、关闭并重新打开、属性回读 | NOT RUN |
| 独立复审 | NOT CLOSED |

未执行项必须保留 NOT RUN；失败项不得通过改写测试标准核销。只有完成全部正式发布门禁，才可将版本升级为 Stable 并创建正式 Release。

## 使用说明与源码入口

- [中文使用说明](USER_GUIDE_ZH.md)
- [R3 源码与交付物索引](R3_SOURCE_AND_DELIVERY_INDEX_ZH.md)
- [R3 当前构建实机验收补充说明](R3_CURRENT_HOST_TEST_SUPPLEMENT_ZH.md)

## 实机验收入口

执行 [R3 第一轮 SketchUp 2026 实机测试清单](LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md)。请使用独立测试模型，保存输入文件 SHA-256、操作步骤、实体检查结果、Ruby Console 输出、截图及缺陷最小复现案例。
