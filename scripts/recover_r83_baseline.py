from pathlib import Path
import hashlib
import json
import re
import shutil
import zipfile

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "releases" / "Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz"
OUT = ROOT / "dist" / "r83_recovered"
REPORT = ROOT / "dist" / "R83_BASELINE_RECOVERY_REPORT.json"

if not BASELINE.is_file():
    raise SystemExit(f"R83 baseline RBZ missing: {BASELINE}")

raw = BASELINE.read_bytes()
sha = hashlib.sha256(raw).hexdigest()
OUT.mkdir(parents=True, exist_ok=True)

with zipfile.ZipFile(BASELINE) as z:
    bad = z.testzip()
    if bad:
        raise SystemExit(f"Corrupt ZIP member: {bad}")
    infos = z.infolist()
    names = [i.filename for i in infos]
    if len(names) != len(set(names)):
        raise SystemExit("Duplicate archive paths in R83 baseline")
    z.extractall(OUT)

# Commit an exact source snapshot beside the recovery tooling. Never use beta.7 files.
REPO_SOURCE = ROOT / 'r83_baseline_source'
if REPO_SOURCE.exists():
    raise SystemExit("Refusing to overwrite an existing R83 working source tree")
shutil.copytree(OUT, REPO_SOURCE)

text_files = []
for p in OUT.rglob("*"):
    if p.is_file() and p.suffix.lower() in {".rb", ".html", ".htm", ".css", ".js", ".json", ".yml", ".yaml", ".txt", ".md"}:
        try:
            data = p.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            data = p.read_text(encoding="utf-8-sig", errors="replace")
        text_files.append((p.relative_to(OUT).as_posix(), data))

entry_files = [p for p, s in text_files if p.endswith(".rb") and ("SketchupExtension.new" in s or "register_extension" in s)]
version_hits = []
for p, s in text_files:
    for m in re.findall(r"(?:version|VERSION)\s*=\s*['\"]([^'\"]+)['\"]|\.version\s*=\s*['\"]([^'\"]+)['\"]", s):
        version_hits.append({"file": p, "version": next(v for v in m if v)})

chinese_files = [p for p, s in text_files if re.search(r"[\u4e00-\u9fff]", s)]
icon_files = []
icon_tokens = ["icon", "toolbar", "svg", "png", "ico", "image", "bitmap"]
for p, s in text_files:
    if any(tok in p.lower() for tok in icon_tokens) or re.search(r"UI::Command|UI::Toolbar|\.small_icon|\.large_icon|\.icon\s*=", s):
        icon_files.append(p)

report = {
    "baseline_name": BASELINE.name,
    "baseline_sha256": sha,
    "baseline_bytes": len(raw),
    "archive_valid": True,
    "archive_member_count": len(infos),
    "extracted_file_count": sum(1 for p in OUT.rglob("*") if p.is_file()),
    "root_members": [n for n in names if "/" not in n],
    "entry_files": entry_files,
    "version_hits": version_hits,
    "chinese_source_file_count": len(chinese_files),
    "chinese_source_files": chinese_files[:100],
    "icon_and_toolbar_source_files": sorted(set(icon_files))[:150],
    "source_root": str(OUT.relative_to(ROOT)),
    "note": "Recovered byte-for-byte from the named R83 RBZ. This report does not certify host runtime behavior."
}
REPORT.parent.mkdir(exist_ok=True)
REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
print(json.dumps(report, ensure_ascii=False, indent=2))
if not entry_files:
    raise SystemExit("No SketchUp extension entry file found inside the R83 package")
if not chinese_files:
    raise SystemExit("No Chinese text found in extracted R83 source; inspect package before proceeding")
