# 发布、回退与版本冻结

## 仓库身份

**当前分支：TEST**。不加 `Stable` 或 `Production Ready` 徽标、不自动发正式版；原 beta.7 不作为本轮开发目录覆写。

## 包检查清单

1. 记录原始 RBZ、源码 ZIP、Round3 PartialFix、最近测试版的 SHA-256。
2. 从干净工作树构建新 `.rbz`；解压检查实际加载路径及版本；确认源代码与包内运行文件一致。
3. 分开执行纯 Ruby/Python、Mock、真实 Windows SketchUp 2026。未执行项写 `NOT_TESTED`。
4. 保存修复前失败、修复后真值、穷举/二分边界、故障注入及独立审查报告。
5. 真实宿主必须执行：开/闭弧样件、圆心/半径/端点/法向、Undo/Redo、保存重开和既有 Edge/Face 不变性。
6. 发布 `TEST` 候选及 SHA 清单；P0+独立审查+实机缺失时不得发布 Stable。

## 安全回退

- 原始 beta.7 RBZ、P1 Round3 历史包、beta.12 R83 基线 RBZ 和源码 ZIP 分片统一保存在 `immutable_baselines/`；校验 SHA-256 后才可用于回退或比对。
- 当前 R3 TEST 包只从 GitHub Actions Artifact 获取；不得把 `immutable_baselines/` 中的基线包当作本轮新包。
- **每次只启用一个 Lines To Arcs 版本**，禁用后重启再切换版本。
- 保留生产 SKP 母版，不在唯一文件上执行测试；异常先保存 Ruby Console 和诊断日志，再恢复备份。
- Git 只提交源码、合成样件和必要 TEST 安装包；大型历史压缩包需注意托管容量和权利归属。私有仓库不自动等于许可可分发。

## Github 审查协作

建议每轮使用独立 branch 或 Draft PR，提交一项缺陷对应一个 diff/测试；不要直接把未经实机验收的功能标签写成“全部关闭”。
