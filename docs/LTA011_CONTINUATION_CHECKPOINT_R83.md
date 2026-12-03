# LTA-011 R83｜当前集中开发检查点

- 更新时间：2026-12-03
- 产品基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST`
- 基线包：`immutable_baselines/Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz`
- 唯一集成分支：`feature/lta011-dxf-recovery-r83`
- 本次清理前源码提交：`b1417b598053779c4e4fa11ec5d363446df39a0c`
- PR #7：beta.12 R83 基线源码恢复，作为当前集成分支的基础。
- PR #8：LTA-011 R3 集成，保持 Draft / TEST-only。
- 状态：`R3_SOURCE_INTEGRATED / CI_RUNNER_NOT_STARTED / TEST_RBZ_NOT_BUILT / HOST_NOT_VERIFIED`

## 已进入集成源码

1. DXF LINE、ARC、CIRCLE、LWPOLYLINE Bulge 的解析与原始实体来源信息保留。
2. 混合 LINE + ARC 复合路径的原生拟合与输出。
3. R83 原生多连接点图构建与显式人工拓扑决定。
4. 2D / 3D 拓扑只读分类、稳定 Issue ID、CONNECT / KEEP SEPARATE 决策回放。
5. Group / Component Recovery 的共享定义保护、事务回滚和来源 Edge persistent_id 追溯。
6. DXF Entity Handle → 导入 Edge → 恢复输出 Edge 的文档级来源索引。
7. 构建身份、源码 SHA-256 清单、宿主脚本及中文实机测试清单门禁。

以上是源码接入状态，不代表完整自动测试或 SketchUp 宿主验收通过。

## 当前质量门禁

| 门禁 | 当前状态 | 核销条件 |
|---|---|---|
| Ruby / Python 完整回归 | NOT RUN | Actions 必须实际分配 Runner 并执行 steps、生成日志 |
| R3 TEST RBZ | NOT BUILT | 当前提交构建、ZIP 回读、SHA-256、manifest、BUILD-IDENTITY 一致 |
| SketchUp 2026 Windows | NOT VERIFIED | 真实 ArcCurve / Vertex / Face 回读、事务、Undo/Redo、保存重开 |
| 独立复审 | NOT CLOSED | 完成源码差异、失败最小例和回归证据复审 |

之前的 Actions 任务存在 `runner_id=0`、空 `runner_name`、`steps=null` 的记录。这属于 Runner 未进入测试步骤，不能记为源码测试失败，也不能记为 PASS。

## 本轮 Git 清理约定

- 现行源码只保留在 `r83_baseline_source/`。
- beta.7 P1 Round3 的重复运行目录及旧构建入口退出当前工作树；历史审计材料移入 `docs/archive/` 或 `audit_logs/`，必要时可从 Git 历史追溯。
- 所有不可变 RBZ 和原始 beta.7 源码分片集中放在 `immutable_baselines/`。
- 仅保留一个权威 R83 workflow；测试统一指向当前 R83 源码。
- `dist/` 与 `tmp/` 为本地生成目录，必须被 Git 忽略。
- 不重写 Git 历史，不把 NOT RUN / BLOCKED 核销成 PASS。

## 后续执行顺序

1. 先确认本次清理提交的 tree、引用路径和工作流语法。
2. 触发当前 R83 workflow，确认 Python / Ruby 任务真正进入执行步骤。
3. 只有完整自动回归通过后才生成 R3 TEST RBZ。
4. 核验 RBZ、SHA-256、manifest、BUILD-IDENTITY 和测试清单。
5. 提供真实安装包，转入 SketchUp 2026 Windows 实机验收；实机失败单独整改，不回写为源码 PASS。
