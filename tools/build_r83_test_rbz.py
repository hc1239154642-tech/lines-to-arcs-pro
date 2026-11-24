#!/usr/bin/env python3
"""Build, audit and fingerprint an *independently installed* R8 TEST SketchUp RBZ.

IMPORTANT: the source directory inherits a Round3 working name for historical
diffs, but the packaged extension ID and on-disk folder must be different.
Otherwise SketchUp would overwrite the installed Round3 extension.
"""
from pathlib import Path
import hashlib
import json
import os
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE_NAME = "lines_to_arcs_3_vectorp1_round3_geom_test"
TARGET_NAME = "lines_to_arcs_3_r83_nativejunction_test"
SOURCE_DIR = ROOT / SOURCE_NAME
SOURCE_ENTRY = ROOT / (SOURCE_NAME + ".rb")
DIST = ROOT / "dist"
VERSION = json.loads((ROOT / "VERSION.json").read_text(encoding="utf-8"))
assert VERSION["status"] == "TEST_ONLY"
assert VERSION["extension_id"] == TARGET_NAME
assert VERSION["baseline"] == "3.0.0-beta.7"
PACKAGE = DIST / ("Lines_To_Arcs_" + VERSION["version"] + "_R83_TEST.rbz")
SHA_FILE = Path(str(PACKAGE) + ".sha256")
MANIFEST = Path(str(PACKAGE) + ".manifest.json")

REQUIRED_SOURCE = [
    SOURCE_ENTRY,
    SOURCE_DIR / "loader.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/image_trace.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/scale_calibration.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/vector_paths.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/precision_certificate.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/topology_review.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/topology_review_session.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/junction_decisions.rb",
    SOURCE_DIR / "lib/lines_to_arcs3/r83_native_topology.rb",
    SOURCE_DIR / "integration/image_trace_command.rb",
    SOURCE_DIR / "integration/vector_p1_command.rb",
    SOURCE_DIR / "tools/vector_p1_extract.py",
    SOURCE_DIR / "tools/pdf_vector_extract.py",
]

def sha256(data):
    return hashlib.sha256(data).hexdigest()

def transform_entry(payload):
    text = payload.decode("utf-8")
    old_name = "Lines To Arcs 3.0 Vector Import P1 Round3 Geometry TEST"
    old_loader = SOURCE_NAME + "/loader"
    old_version = "3.0.0-beta.7-lta011-p1-round3-geometry-test.1"
    for token in (old_name, old_loader, old_version):
        if text.count(token) != 1:
            raise ValueError("R8.2 package identity transform requires exactly one " + token)
    text = text.replace(old_name, "Lines To Arcs 3.0 R8.3 Native Junction TEST")
    text = text.replace(old_loader, TARGET_NAME + "/loader")
    text = text.replace(old_version, VERSION["full_version"])
    text = text.replace(
        "LTA-011 P1 geometry transform and boundary guards, separate TEST candidate; real SketchUp host unverified.",
        "R8.3 controlled one-junction native Vertex split/weld; TEST only, Windows host unverified."
    )
    return text.encode("utf-8")

def transform_loader(payload):
    text = payload.decode("utf-8")
    old_toolbar = "Lines To Arcs 3 Vector Import P1 Round3 TEST"
    if text.count(old_toolbar) != 1:
        raise ValueError("R8.2 toolbar identity transform requires one original toolbar label")
    return text.replace(old_toolbar, "Lines To Arcs 3 R8.3 Native Junction TEST").encode("utf-8")

def archive_name(src):
    if src == SOURCE_ENTRY:
        return TARGET_NAME + ".rb"
    return TARGET_NAME + "/" + src.relative_to(SOURCE_DIR).as_posix()

def runtime_files():
    missing = [str(p.relative_to(ROOT)) for p in REQUIRED_SOURCE if not p.is_file()]
    if missing:
        raise ValueError("missing required R8 runtime files: " + ", ".join(missing))
    files = [SOURCE_ENTRY]
    for path in sorted(SOURCE_DIR.rglob("*")):
        if path.is_file() and "__pycache__" not in path.parts and path.suffix != ".pyc":
            files.append(path)
    return files

def main():
    files = runtime_files()
    prepared = {}
    evidence = []
    for path in files:
        src_bytes = path.read_bytes()
        content = (
            transform_entry(src_bytes) if path == SOURCE_ENTRY
            else transform_loader(src_bytes) if path == SOURCE_DIR / "loader.rb"
            else src_bytes
        )
        archive_path = archive_name(path)
        if archive_path in prepared:
            raise ValueError("duplicate R8.2 archive path: " + archive_path)
        prepared[archive_path] = content
        evidence.append({
            "source": path.relative_to(ROOT).as_posix(),
            "installed": archive_path,
            "source_sha256": sha256(src_bytes),
            "installed_sha256": sha256(content),
            "bytes": len(content),
        })
    DIST.mkdir(exist_ok=True)
    # Fixed timestamps and file permissions make equal source trees reproducible.
    with zipfile.ZipFile(PACKAGE, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for archive_path in sorted(prepared):
            zi = zipfile.ZipInfo(archive_path, (2026, 1, 1, 0, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            archive.writestr(zi, prepared[archive_path], compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    with zipfile.ZipFile(PACKAGE, "r") as archive:
        failed = archive.testzip()
        if failed:
            raise ValueError("RBZ CRC verification failed at " + failed)
        if set(archive.namelist()) != set(prepared):
            raise ValueError("packaged path set does not match source manifest")
        for path, expected in prepared.items():
            if archive.read(path) != expected:
                raise ValueError("RBZ readback differs from input source: " + path)
        names = archive.namelist()
        if any(n.startswith((SOURCE_NAME + "/", SOURCE_NAME + ".rb")) for n in names):
            raise ValueError("R8.2 RBZ contains an old Round3 install identity")
        if TARGET_NAME + ".rb" not in names or TARGET_NAME + "/loader.rb" not in names:
            raise ValueError("R8.2 RBZ has no independent extension entry and loader")
        root_text = archive.read(TARGET_NAME + ".rb").decode("utf-8")
        if TARGET_NAME + "/loader" not in root_text or VERSION["full_version"] not in root_text:
            raise ValueError("R4 loader/version identity was not rewritten")
        if any(n.startswith(("tests/", "docs/", "audit_logs/", "immutable_baselines/")) for n in names):
            raise ValueError("RBZ includes development files")
    digest = sha256(PACKAGE.read_bytes())
    SHA_FILE.write_text(digest + "  " + PACKAGE.name + "\n", encoding="utf-8")
    report = {
        "schema": "lta-r83-install-identity-and-source-readback-v1",
        "status": "TEST_ONLY_NOT_SKETCHUP_HOST_CERTIFIED",
        "source_git_sha": os.environ.get("GITHUB_SHA", "LOCAL_UNVERIFIED"),
        "source_extension_id": SOURCE_NAME,
        "installed_extension_id": TARGET_NAME,
        "installed_version": VERSION["full_version"],
        "core_version": VERSION["version"],
        "iteration": VERSION["iteration"],
        "release_gates": VERSION["release_gates"],
        "rbz_file": PACKAGE.name,
        "rbz_sha256": digest,
        "total_file_count": len(evidence),
        "files": sorted(evidence, key=lambda e: e["installed"]),
        "host_acceptance": "NOT_RUN",
    }
    MANIFEST.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("R83_TEST_RBZ=" + str(PACKAGE))
    print("R83_INSTALL_ID=" + TARGET_NAME)
    print("R83_RUNTIME_FILES=" + str(len(evidence)))
    print("R83_RBZ_SHA256=" + digest)
    print("R83_MANIFEST=" + str(MANIFEST))

if __name__ == "__main__":
    main()
