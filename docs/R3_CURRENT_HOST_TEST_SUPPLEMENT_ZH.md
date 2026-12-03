# R3 当前构建身份｜实机验收补充说明

本文件用于补充随 RBZ 封存的第一轮验收清单，不修改、不覆盖原始清单，以免破坏其在构建身份中的 SHA-256 对应关系。

## 当前正确构建身份

- 安装包：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz`
- 内部版本：`3.0.0-beta.12-r8-test.9`
- 构建分类：TEST ONLY
- RBZ 大小、SHA-256、source_commit 和 source_tree：每次下载后以仓库当前 `artifacts/*.manifest.json`、`.sha256` 及 RBZ 内 `BUILD-IDENTITY.json` 三方一致为准。

CI 会在源码或构建文档变化后重新生成测试包，因此旧的大小、SHA 和构建提交不能继续当作当前值。

## 对旧清单尾部历史基线的说明

原始封存清单末尾保留了早期验收基线提交 `74840bfe55e71332bfe1a4e8b6a810bf02d89497`。该行是历史验收记录，不是当前 RBZ 的源码提交身份。核验当前安装包时，应以 RBZ 内部 `BUILD-IDENTITY.json`、当前 Manifest 的 `source_commit` / `source_tree`、以及本补充文件列出的身份为准。

不要直接修改封存清单并继续声称其 SHA-256 与原 Manifest 一致。若需要替换封存清单，必须重新构建 RBZ、更新 Manifest 和 SHA-256，并重新执行构建回归。

## 当前尚未关闭的宿主验收

以下项目仍须在 Windows + SketchUp 2026（Ruby 3.2）实机执行并留证：

- 插件安装、加载、中文菜单和工具栏；
- 原生 ArcCurve / Circle / Vertex 的实体回读；
- 2D / 3D 拓扑审核与 CONNECT / KEEP SEPARATE；
- DXF 来源追溯链；
- Group / Component 实例变换和共享定义保护；
- 事务故障注入与完整回滚；
- Undo / Redo；
- 保存 SKP、关闭重开和属性回读；
- 独立复审。

每项必须记录 PASS / FAIL / NOT RUN / BLOCKED，不得把未执行项核销为通过。
