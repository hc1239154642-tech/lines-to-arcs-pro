# R83 L01-L08 R2 审查整改记录

日期：2026-12-03
基线：Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST
整改分支：fix/r83-baseline-source-recovery
性质：TEST ONLY；不代表 SketchUp 2026 Windows 实机验收。

## 本次修复

- AUD-001：只读诊断入口将采集结果保存为 collected，所有诊断和 JSON 输出复用同一份采集快照，避免重复采集和未定义变量。
- AUD-002：增加诊断方法调用链回归，验证采集只调用一次、两个消费者都读取 collected。
- AUD-003/004：构建脚本把 source commit、source tree、基线 RBZ SHA、构建脚本 SHA、逐个源码文件 SHA-256 写入包内 BUILD-IDENTITY.json，并从刚生成的 RBZ 解压回读核验。
- AUD-007/008：README 明确 beta.7 仅为历史资料，不得作为 R83 的恢复或构建基线。

- CI 环境核查：多个最新 Commit 的 Job 均在 2–3 秒内结束，`runner_id=0`、`runner_name` 为空、`steps=[]`，无执行日志；当前属于 GitHub Actions 未分配 Runner 的执行阻断，不能归因于源码，也不能计为测试通过。

- AUD-010：SketchUp 2026 宿主脚本新增真实事务故障注入：先让原生几何创建成功，再注入异常，检查事务回滚、源 Edge 几何/属性恢复；随后执行正常事务替换并检查属性继承。此项已编入宿主测试脚本，尚未在真实 SketchUp 环境执行。

- AUD-011：Git 树更新审计发现早期一次多文件提交使用了旧 Tree SHA，导致该次提交暂时未携带后续新增的宿主故障注入脚本；已在当前分支最新 Tree 上重新恢复，并逐文件回读核验诊断修复、构建身份、宿主故障注入、静态回归及文档。后续提交强制以最新分支 Commit 的 Tree SHA 为基底，避免覆盖并发改动。

## 尚未关闭

- AUD-005：事务创建/属性写入/提交失败注入与原模型回滚实测。
- AUD-006：SketchUp 2026 Windows Undo/Redo、保存重开、Face/Edge 与属性保护。
- AUD-009：正式安装后的菜单、工具栏及诊断入口实机验收。
- 独立复审：需另一审查主体对新提交执行挑战审查；本记录不冒充独立 Agent 结论。

## 验收原则

GitHub Actions 通过只证明 CI 中实际执行的检查通过；不替代 SketchUp 实机验收。RBZ 只能标记 TEST，直到宿主证据齐全。
