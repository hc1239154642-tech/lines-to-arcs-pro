# 不可变回退基线 / Immutable backups

- 原始 `Lines_To_Arcs_3.0.0-beta.7.rbz`、Round3 PartialFix、GateAlpha 均为原始二进制文件，校验 SHA-256 再安装。
- 原始 beta.7 源码 ZIP 因 GitHub API 单次文件写入限制，**无损拆分成 38 个 128 KiB 内的 `.part-xxx` 文件**，不是新的软件版本。
- 在仓库根目录运行 `python scripts/reassemble_beta7_source.py`，重建完整 ZIP；脚本逐片核对 SHA-256、整体核对 SHA-256 且拒绝覆盖已存在输出。
- 重组原始 ZIP SHA-256：`f3237ce2ce62593fe961c245441ea06f43303e7b7265a1252ae06b803275651c`，字节数：`4858658`。
- 这批文件是回退材料，不表示现在的 TEST 已经过 Windows SketchUp 2026 宿主验收。

- 当前产品唯一基线：`Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz`。该包位于本目录，是 R3 构建器读取并核验的不可变输入；它本身不包含当前 R3 集成分支的全部改动，不能替代 Actions 生成的 R3 TEST Artifact。
- 历史 `Lines_To_Arcs_3.0.0-beta.7_LTA011_P1_Round3_GeometryBoundary_TEST.rbz` 仅用于历史比对，不作为当前开发或安装验收版本。
