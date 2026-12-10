# Lines To Arcs 3.0｜R3 候选版本说明（TEST ONLY）

## 版本标识

- 产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 集成批次：`LTA-011 R3`
- 内部构建版本：`3.0.0-beta.12-r8-test.9`
- 安装包：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz`
- 源码提交：`70051adfc478861c19ac7617b843bb324860982a`
- SHA-256：`fb97242d91514ff496fb78485196939d71995219e90de7b09778be7ceca37ed0`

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

- RBZ 文件大小：以当前 Manifest 的 `package_bytes` 为准。
- SHA-256：以同名 `.sha256` 文件及 Manifest 的 `package_sha256` 为准。
- 构建提交和构建树：以 Manifest 与 RBZ 内 `BUILD-IDENTITY.json` 为准。
- CI 每次重新构建后，制品身份可能更新；不要沿用历史聊天中的旧哈希。
- 以 SHA-256 和包内 `BUILD-IDENTITY.json` 识别制品，不以文件名或文件大小单独判断。

## 已核验的制品项目

- RBZ 共 54 个 ZIP 条目。
- 已对读取到的每个本地 ZIP 条目执行 CRC32 核验，未发现条目 CRC 错误。
- 已从重建的 RBZ 计算 SHA-256，并同步更新校验文件与 Manifest。
- 制品结构核验不等于功能验收，也不等于 GitHub Actions 回归通过。

## 未关闭的正式发布门禁

| 门禁 | 当前状态 |
|---|---|
| GitHub Actions 完整回归 | PASS；[Run 48610001912](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/48610001912) |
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


## R3.1 本轮专项整改

- KEEP SEPARATE 增加写入前源 Vertex / 实例上下文检查；同一 Entities 中不能独立保存的边链整批拒绝。
- 增加写入后的原生 Vertex persistent_id 与空间坐标回读；发生意外焊接时在当前事务中回滚。
- 重复转换指纹覆盖源 Edge persistent_id、完整实例路径、源变换、目标编辑上下文、拟合参数、算法版本及容差。
- 同一 ComponentDefinition 的不同实例通过实例路径区分；相同定义 Edge ID 不再构成误报重复。
- 结果组保存来源链数、源 Edge 数、输出类型、误差上界、来源上下文、变换矩阵、拟合参数和输入指纹。
- 新增 SketchUp 2026 宿主验收用例：同组共享 Vertex 整批拒绝；嵌套 Component 多实例与 Group 混合变换；统一结果组；重复执行拒绝；元数据读回。

### 自动回归证据

- 专项单元回归：13 runs / 34 assertions / 0 failures / 0 errors / 0 skips。
- GitHub Actions：Run 48607583035，19 个步骤全部 PASS。
- 本轮源码提交：62d87ff0ff6c7d77b32f4a6452bf0e32a70c56c7。
- 本轮测试包：以当前仓库 Manifest、SHA-256 文件和 BUILD-IDENTITY.json 为准。
- SketchUp 2026 Windows 原生宿主验收：NOT RUN；不得由 CI 结果代替。

