# R4 — Geometry closure and scale calibration

Status: **development branch / TEST work in progress**. No Stable claim.

## Scope

R4 starts from immutable beta.7 and current P1 Round3 source. It does not overwrite beta.7, P0, Round2 or Round3 history.

### Scale modes

1. **Known dimension / two points** — user selects two source-image or vector coordinates and enters the known real distance. Both points must lie inside the source extent; coincident points and missing/non-positive distances are rejected.
2. **Paper size** — raster A0–A5 portrait/landscape presets or custom width and height. One isotropic scale is used; independent X/Y scale estimates must agree within 0.5%. Cropped, stretched, or wrong-orientation scans are rejected instead of anisotropically stretched.
3. **Explicit source unit** — vector input can explicitly declare mm, cm, m, inch, foot, PDF point or CSS pixel. This converts source coordinates to mm but does **not** infer a plotted drawing scale. For non-1:1 plots, use known dimensions or page-width calibration.
4. **Uncalibrated display only** — pixel/source units may be previewed but never presented as millimetres or physically certified.

Legacy raster image-width calibration remains supported. Physical width/distance defaults are blank so pressing Enter cannot silently accept a guessed 200 mm.

### Precision rules

- Reference uncertainty remains UNKNOWN when blank; it is never converted to zero.
- Paper-size calibration rejects aspect mismatch above 0.5%; it never stretches X and Y independently.
- Mathematical fit error (0.10 mm target) remains separate from raster localization, scan distortion, calibration uncertainty, and SketchUp native readback.
- Source-unit declaration is explicit but does not prove that a plotted drawing is 1:1.

### Large raster policy (still an R4 blocker)

The current 256px-tile implementation scans source pixels at native resolution. R4 uses validated `Sketchup::ImageRep#data` (Windows BGR(A) / macOS RGB(A)), checks row padding and orientation against `color_at_uv`, and falls back to the existing reader when ambiguous. **Important**: input beyond 64M pixels or 450k foreground pixels is still refused rather than downsampled. The size preflight runs before allocation of the additional raw buffer. No benchmark or SketchUp 2026 Windows host acceptance has yet certified performance or physical precision.

## LTA-012 text loss blocker (R4 guard, A mode not implemented)

- Previously, P1 DXF silently skipped visible TEXT/MTEXT/DIMENSION; P0/P1 PDFs did not check page text at all.
- Now, visible DXF TEXT/MTEXT/DIMENSION and **digitally extractable** PDF text on selected pages cause **explicit extraction refusal** before preview or model mutation.
- PDF guard counts characters from the raw text structure, including invisible searchable OCR text. It saves only a count in the refusal message, never the extracted text.
- SVG drawable `<text>` was already refused by P1. Text converted to outlines and text inside images cannot be recovered as editable text from this guard; they require later A/B-mode handling and source review.
- This is a fail-closed interim safeguard, **not** editable text import. Next phase prioritizes SketchUp editable annotations (A) with separate outline geometry (B), explicit fallback and typographic fidelity evidence.

### Required tests

- A0–A5 portrait/landscape, custom sizes, aspect boundary around 0.5%, malformed dimensions, missing scale, zero/negative/NaN/infinite values.
- Two-point horizontal, vertical, diagonal, reversed endpoints, near-coincident points, outside-image points, reference uncertainty.
- Source-unit factors/aliases; unknown/missing units; distinction between coordinate-unit conversion and plotted drawing scale.
- Full-resolution raw-buffer equivalence, Windows BGR(A)/macOS RGB(A), 24/32-bit data, row padding, top-down/bottom-up orientation, tile seams, alpha/polarity, cancellation and memory ceilings.
- Pure Ruby, Python extraction, SketchUp API Mock, and real Windows SketchUp 2026 remain separate gates.


## R4 CI package

After both Ruby and Python test jobs pass, GitHub Actions builds an isolated TEST RBZ with tools/build_r4_test_rbz.py and uploads the artifact lta-r4-geometry-calibration-test-rbz. It is a test candidate, not a Stable release, and does not replace the Round3 RBZ in releases/.

## R4 安装身份冲突整改（PACK-001）

在 R4 CI 打包复审发现：此前 R4 RBZ 的文件名是 R4，但压缩包内仍使用 Round3 的扩展入口与目录名，直接安装可能覆盖已安装的 Round3。**这一缺陷不是几何算法缺陷，而是打包/运行时身份问题。** 历史 artifacts 不修改，仅供追溯，不再建议安装。

修复：R4 RBZ 运行时独立安装 ID `lines_to_arcs_3_r4_geomscale_test`，独立根入口、loader 路径、扩展版本与工具栏名称。原开发源目录保留 Round3 派生名称便于审查和回退。CI 对每个打包源文件计算源/安装 SHA-256，完整解包回读字节对照、验证 CRC、检测旧安装身份泄漏，并再次构建验证确定性。输出 `.rbz`、`.rbz.sha256`、`.rbz.manifest.json` 三件套。

**注意**：虽然磁盘目录独立，R4 和旧版仍共享 Ruby `LinesToArcs3` 常量；切换扩展时必须禁用旧版并重启 SketchUp，勿同时加载。此项不等于 Windows SketchUp 2026 的实机加载通过。

## R4 专项边界穷举与原始回归加固

纸张尺寸唯一真值集中到 ScaleCalibration::PAPER_FORMATS_MM，UI 直接引用，避免 UI/引擎尺寸不一致。扩展 A0–A5 12 种横/竖版，0.5% 阈值附近二分反例，0/负数/NaN/Infinity、反向及斜向两点标定回归。CI 新增 P0 PDF 提取和之前的 Ruby loader/预览/事务/Mock 脚本整体回归；结果仍归类为云端单元与 Mock，非 SketchUp 2026 实机验收。

## CI-001｜扩展 Mock 回归首次失败（环境故障）

首次将完整 Ruby Mock 脚本并入云端回归后，`tests/test_vector_p1_command_mock.rb` 中真实 SVG/DXF/PDF Python 调用缺少 `ezdxf` 和 `fitz`，表现为 Python `ModuleNotFoundError`。**这不是几何算法产生了回归缺陷**，因为此前 Ruby job 只执行纯 Ruby 数学，不准备外部 Python 运行时。保留失败记录：GitHub Actions `45298399954`，具体 Ruby job `138124502690`。

修复方式：在 Ruby job 中显式配置 Python 3.11 并安装 `pymupdf`、`ezdxf` 后再执行 Ruby Mock 全量回归。失败阶段不可记作通过，须等待修复后实际 CI 结果。Windows SketchUp 实机和独立 Agent 审查仍为 NOT_RUN。
