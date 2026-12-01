from pathlib import Path
import hashlib
import json
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PLUGIN_DIR = ROOT / "lines_to_arcs_3_vectorp1_round3_geom_test"
ENTRY = ROOT / "lines_to_arcs_3_vectorp1_round3_geom_test.rb"
DIST = ROOT / "dist"
NAME = "Lines_To_Arcs_3.0.0-beta.7_LTA011_P1_Round3_Point3D_HostTest"
RBZ = DIST / f"{NAME}.rbz"
CHECKSUM = DIST / f"{NAME}.sha256"

REQUIRED = [
    "loader.rb",
    "integration/sketchup_tool.rb",
    "integration/sketchup_collector.rb",
    "lib/lines_to_arcs3.rb",
    "lib/lines_to_arcs3/hybrid_engine.rb",
    "tools/vector_p1_extract.py",
]

if not ENTRY.is_file() or not PLUGIN_DIR.is_dir():
    raise SystemExit("Missing extension entry or runtime directory")

files = [ENTRY] + sorted(
    p for p in PLUGIN_DIR.rglob("*")
    if p.is_file() and "__pycache__" not in p.parts and p.suffix != ".pyc"
)
relative = {p: p.relative_to(ROOT).as_posix() for p in files}
for item in REQUIRED:
    if not (PLUGIN_DIR / item).is_file():
        raise SystemExit(f"Missing required runtime file: {item}")

DIST.mkdir(exist_ok=True)
with zipfile.ZipFile(RBZ, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
    for path in files:
        archive.write(path, relative[path])

with zipfile.ZipFile(RBZ, "r") as archive:
    bad = archive.testzip()
    if bad:
        raise SystemExit(f"Corrupt ZIP member: {bad}")
    names = archive.namelist()
    if len(names) != len(set(names)):
        raise SystemExit("Duplicate archive paths")
    for path in files:
        if archive.read(relative[path]) != path.read_bytes():
            raise SystemExit(f"Archive content mismatch: {relative[path]}")
    for item in REQUIRED:
        if f"lines_to_arcs_3_vectorp1_round3_geom_test/{item}" not in names:
            raise SystemExit(f"Required file absent from RBZ: {item}")

digest = hashlib.sha256(RBZ.read_bytes()).hexdigest()
CHECKSUM.write_text(f"{digest}  {RBZ.name}\n", encoding="utf-8")
manifest = {
    "artifact": RBZ.name,
    "sha256": digest,
    "bytes": RBZ.stat().st_size,
    "runtime_file_count": len(files) - 1,
    "classification": "TEST ONLY — SketchUp 2026 Windows host validation required",
    "source_commit": __import__("os").environ.get("GITHUB_SHA", "local"),
}
(DIST / f"{NAME}.manifest.json").write_text(
    json.dumps(manifest, indent=2), encoding="utf-8"
)
print(json.dumps(manifest, indent=2))
