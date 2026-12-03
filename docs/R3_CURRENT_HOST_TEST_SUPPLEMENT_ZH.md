# R3 当前构建身份｜实机验收补充说明

本文件用于补充随 RBZ 封存的第一轮验收清单，不修改、不覆盖原始清单，以免破坏其在构建身份中的 SHA-256 对应关系。

## 当前正确构建身份

- 安装包：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3.rbz`
- 内部版本：`3.0.0-beta.12-r8-test.9`
- 源码提交：`7df70d515abddffa9832ddfda6c7adcc7d4420f7`
- 源码树：`d4c496533c7898ed00e8fbb46a6d301ea057fbee`
- RBZ 大小：218,251 bytes
- RBZ SHA-256：`eb74484f278c050d46a203e71802ef2fb4a7d0e0db46cfbd9049f2273d87bbc3`
- 制品提交：`9548d71660da34c4f644632efd6f3ff26caa7f50`
- 构建分类：TEST ONLY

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
