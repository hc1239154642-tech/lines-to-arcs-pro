from pathlib import Path
import hashlib
import json
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "r83_baseline_source"
EXT = SOURCE / "lines_to_arcs_3_r83_nativejunction_test"
BASELINE = ROOT / "releases" / "Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz"
DIST = ROOT / "dist"
NAME = "Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R1"
RBZ = DIST / f"{NAME}.rbz"

if not EXT.is_dir() or not (SOURCE / "lines_to_arcs_3_r83_nativejunction_test.rb").is_file():
    raise SystemExit("Recovered R83 source tree is incomplete")
if not BASELINE.is_file():
    raise SystemExit("Named beta.12 R83 immutable baseline RBZ is missing")

entry = (SOURCE / "lines_to_arcs_3_r83_nativejunction_test.rb").read_text(encoding="utf-8")
library = (EXT / "lib" / "lines_to_arcs3.rb").read_text(encoding="utf-8")
entry_version = re.search(r"extension\.version\s*=\s*'([^']+)'", entry)
library_version = re.search(r"VERSION\s*=\s*'([^']+)'", library)
if not entry_version or not library_version or entry_version.group(1) != library_version.group(1):
    raise SystemExit("R83 extension and internal module versions do not match")
if "beta.12-r8-test.9" not in entry_version.group(1):
    raise SystemExit(f"Unexpected R83 version: {entry_version.group(1)}")

chinese = (EXT / "integration" / "chinese.rb").read_text(encoding="utf-8")
source_text = "\n".join(p.read_text(encoding="utf-8", errors="replace")
                           for p in EXT.rglob("*.rb"))
label_block = chinese.split("LABELS = {", 1)[1].split("}.freeze", 1)[0]
labels = set(re.findall(r"\b([a-z][a-z0-9_]+):", label_block))
reasons = set(re.findall(r"(?:failure\(|reason:\s*):([a-z][a-z0-9_]+)", source_text))
missing = sorted(reasons - labels)
if missing:
    raise SystemExit("Missing Chinese reason labels: " + ", ".join(missing))

loader = (EXT / "loader.rb").read_text(encoding="utf-8")
icon_names = re.findall(r"'([a-z_]+)', LinesToArcs3::", loader)
if not icon_names:
    raise SystemExit("No R83 toolbar icons registered")
icon_paths = []
for icon in icon_names:
    for size in (24, 32):
        path = EXT / "assets" / f"{icon}_{size}.png"
        if not path.is_file() or path.stat().st_size < 100:
            raise SystemExit(f"Missing or invalid R83 toolbar icon: {path}")
        icon_paths.append(path)

baseline_bytes = BASELINE.read_bytes()
baseline_sha = hashlib.sha256(baseline_bytes).hexdigest()
with zipfile.ZipFile(BASELINE) as old:
    if old.testzip():
        raise SystemExit("Baseline R83 RBZ is corrupt")
    for icon_path in icon_paths:
        rel = icon_path.relative_to(EXT).as_posix()
        original_name = f"lines_to_arcs_3_r83_nativejunction_test/{rel}"
        if old.read(original_name) != icon_path.read_bytes():
            raise SystemExit(f"R83 icon asset changed unexpectedly: {rel}")

DIST.mkdir(exist_ok=True)
HOST_TEST = ROOT / "tests" / "r83" / "R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb"
if not HOST_TEST.is_file():
    raise SystemExit("SketchUp 2026 host acceptance script missing")
(DIST / HOST_TEST.name).write_bytes(HOST_TEST.read_bytes())
files = [SOURCE / "lines_to_arcs_3_r83_nativejunction_test.rb"] + sorted(
    p for p in EXT.rglob("*") if p.is_file()
)
with zipfile.ZipFile(RBZ, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for path in files:
        arcname = path.relative_to(SOURCE).as_posix()
        z.write(path, arcname)

with zipfile.ZipFile(RBZ) as z:
    if z.testzip():
        raise SystemExit("Built L01-L08_R1 RBZ is corrupt")
    names = z.namelist()
    if len(names) != len(set(names)):
        raise SystemExit("Duplicate archive entries")
    if len(names) != len(files):
        raise SystemExit("RBZ file count mismatch")
    if "lines_to_arcs_3_r83_nativejunction_test.rb" not in names:
        raise SystemExit("R83 extension root entry missing")
    if not any(n.endswith("/loader.rb") for n in names):
        raise SystemExit("R83 loader missing")

sha = hashlib.sha256(RBZ.read_bytes()).hexdigest()
(DIST / f"{NAME}.sha256").write_text(f"{sha}  {RBZ.name}\\n", encoding="utf-8")
manifest = {
    "package": RBZ.name,
    "package_sha256": sha,
    "package_bytes": RBZ.stat().st_size,
    "source": "recovered exact from Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz, then narrowly patched",
    "baseline_rbZ_sha256": baseline_sha,
    "baseline_rbZ_bytes": len(baseline_bytes),
    "version": entry_version.group(1),
    "source_file_count": len(files),
    "toolbar_icons_preserved": len(icon_paths),
    "chinese_reason_labels": len(labels),
    "untranslated_reason_keys": missing,
    "source_revision": __import__("os").environ.get("GITHUB_SHA", "local"),
    "classification": "TEST ONLY — Windows SketchUp 2026 host acceptance still required"
}
(DIST / f"{NAME}.manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
print(json.dumps(manifest, ensure_ascii=False, indent=2))
