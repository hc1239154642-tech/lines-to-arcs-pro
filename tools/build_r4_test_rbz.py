#!/usr/bin/env python3
"""Build a clean, isolated SketchUp RBZ from the R4 TEST extension source."""
from pathlib import Path
import hashlib
import zipfile

ROOT = Path(__file__).resolve().parents[1]
EXT_NAME = "lines_to_arcs_3_vectorp1_round3_geom_test"
EXT_DIR = ROOT / EXT_NAME
ENTRY = ROOT / f"{EXT_NAME}.rb"
DIST = ROOT / "dist"
PACKAGE = DIST / "Lines_To_Arcs_3.0.0-beta.7_LTA011_R4_GeometryCalibration_TEST.rbz"
SHA_FILE = PACKAGE.with_suffix(PACKAGE.suffix + ".sha256")

REQUIRED = [
    ENTRY,
    EXT_DIR / "loader.rb",
    EXT_DIR / "lib/lines_to_arcs3/image_trace.rb",
    EXT_DIR / "lib/lines_to_arcs3/scale_calibration.rb",
    EXT_DIR / "lib/lines_to_arcs3/vector_paths.rb",
    EXT_DIR / "integration/image_trace_command.rb",
    EXT_DIR / "integration/vector_p1_command.rb",
    EXT_DIR / "tools/vector_p1_extract.py",
    EXT_DIR / "tools/pdf_vector_extract.py",
]

def main():
    missing = [str(p.relative_to(ROOT)) for p in REQUIRED if not p.is_file()]
    if missing:
        raise SystemExit("RBZ build refused; missing required runtime files: " + ", ".join(missing))
    DIST.mkdir(exist_ok=True)
    runtime = [ENTRY]
    for path in sorted(EXT_DIR.rglob("*")):
        if not path.is_file():
            continue
        if "__pycache__" in path.parts or path.suffix == ".pyc":
            continue
        runtime.append(path)
    with zipfile.ZipFile(PACKAGE, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for path in runtime:
            archive.write(path, path.relative_to(ROOT).as_posix())
    with zipfile.ZipFile(PACKAGE, "r") as archive:
        bad = archive.testzip()
        if bad:
            raise SystemExit(f"RBZ integrity failure at {bad}")
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise SystemExit("RBZ contains duplicate paths")
        for required in REQUIRED:
            rel = required.relative_to(ROOT).as_posix()
            if rel not in names:
                raise SystemExit(f"RBZ missing {rel}")
        forbidden = [n for n in names if n.startswith(("tests/", "docs/", "audit_logs/", "immutable_baselines/"))]
        if forbidden:
            raise SystemExit("RBZ unexpectedly includes development-only files: " + ", ".join(forbidden[:5]))
    digest = hashlib.sha256(PACKAGE.read_bytes()).hexdigest()
    SHA_FILE.write_text(f"{digest}  {PACKAGE.name}\n", encoding="utf-8")
    print(f"RBZ={PACKAGE}")
    print(f"FILES={len(runtime)}")
    print(f"BYTES={PACKAGE.stat().st_size}")
    print(f"SHA256={digest}")

if __name__ == "__main__":
    main()
