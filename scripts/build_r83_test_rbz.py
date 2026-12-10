from pathlib import Path
import hashlib, json, os, re, subprocess, zipfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "r83_baseline_source"
EXT = SOURCE / "lines_to_arcs_3_r83_nativejunction_test"
BASELINE = ROOT / "immutable_baselines" / "Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST.rbz"
DIST = ROOT / "dist"
NAME = "Lines_To_Arcs_3.0.0-beta.12_R83_ZH_TEST_L01-L08_R3"
RBZ = DIST / f"{NAME}.rbz"
IDENTITY_NAME = "BUILD-IDENTITY.json"
IDENTITY_MEMBER = "lines_to_arcs_3_r83_nativejunction_test/BUILD-IDENTITY.json"

def sha256(data): return hashlib.sha256(data).hexdigest()
def git(*args): return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()

if not EXT.is_dir() or not (SOURCE / "lines_to_arcs_3_r83_nativejunction_test.rb").is_file():
    raise SystemExit("Recovered R83 source tree is incomplete")
if not BASELINE.is_file(): raise SystemExit("Named beta.12 R83 immutable baseline RBZ is missing")

commit = os.environ.get("GITHUB_SHA") or git("rev-parse", "HEAD")
tree = git("rev-parse", f"{commit}^{{tree}}")
entry = (SOURCE / "lines_to_arcs_3_r83_nativejunction_test.rb").read_text(encoding="utf-8")
library = (EXT / "lib" / "lines_to_arcs3.rb").read_text(encoding="utf-8")
ev = re.search(r"extension\.version\s*=\s*'([^']+)'", entry)
lv = re.search(r"VERSION\s*=\s*'([^']+)'", library)
if not ev or not lv or ev.group(1) != lv.group(1): raise SystemExit("R83 extension and internal module versions do not match")
if "beta.12-r8-test.9" not in ev.group(1): raise SystemExit(f"Unexpected R83 version: {ev.group(1)}")

chinese = (EXT / "integration" / "chinese.rb").read_text(encoding="utf-8")
source_text = "\n".join(p.read_text(encoding="utf-8", errors="replace") for p in EXT.rglob("*.rb"))
label_block = chinese.split("LABELS = {", 1)[1].split("}.freeze", 1)[0]
labels = set(re.findall(r"\b([a-z][a-z0-9_]+):", label_block))
reasons = set(re.findall(r"(?:failure\(|reason:\s*):([a-z][a-z0-9_]+)", source_text))
missing = sorted(reasons - labels)
if missing: raise SystemExit("Missing Chinese reason labels: " + ", ".join(missing))

topology_issue_types = {
    "crossing", "t_junction", "vertex_crossing", "vertex_t_junction",
    "endpoint_gap", "aligned_endpoints_not_welded", "collinear_overlap", "self_intersection",
    "spatial_crossing", "spatial_t_junction", "spatial_vertex_t_junction",
    "spatial_vertex_crossing", "spatial_aligned_endpoints_not_welded",
    "spatial_endpoint_gap", "spatial_endpoint_to_segment_gap", "spatial_collinear_overlap", "spatial_self_intersection"
}
missing_topology = sorted(topology_issue_types - labels)
if missing_topology:
    raise SystemExit("Missing Chinese topology issue labels: " + ", ".join(missing_topology))

# Every 3D topology issue must force an explicit human decision, and no 3D
# spatial issue may enter the native CONNECT allow-list.
topology_3d_source = (EXT / "lib" / "lines_to_arcs3" / "topology_review_3d.rb").read_text(encoding="utf-8")
junction_source = (EXT / "lib" / "lines_to_arcs3" / "junction_decisions.rb").read_text(encoding="utf-8")
if "REVIEW_REQUIRED = [" not in junction_source or "CONNECTABLE = [" not in junction_source:
    raise SystemExit("JunctionDecisions review/connect allow-lists are missing or malformed")
review_block = junction_source.split("REVIEW_REQUIRED = [", 1)[1].split("].freeze", 1)[0]
connect_block = junction_source.split("CONNECTABLE = [", 1)[1].split("].freeze", 1)[0]
spatial_issue_types = set(re.findall(r":(spatial_[a-z0-9_]+)", topology_3d_source))
review_required_types = set(re.findall(r":([a-z0-9_]+)", review_block))
connectable_types = set(re.findall(r":([a-z0-9_]+)", connect_block))
review_required_spatial = review_required_types & spatial_issue_types
connectable_spatial = connectable_types & spatial_issue_types
planar_issue_types = topology_issue_types - spatial_issue_types
# Exact aligned endpoints remain separate by default, but can be welded only
# after an explicit CONNECT choice and a reviewed R83 native topology plan.
planar_review_exemptions = {"aligned_endpoints_not_welded"}
planar_review_required = planar_issue_types - planar_review_exemptions
missing_planar_review = sorted(planar_review_required - review_required_types)
invalid_planar_exemptions = sorted(planar_review_exemptions - planar_issue_types)
exemptions_in_review_required = sorted(planar_review_exemptions & review_required_types)
exemptions_not_connectable = sorted(planar_review_exemptions - connectable_types)
missing_spatial_review = sorted(spatial_issue_types - review_required_spatial)
unsafe_spatial_connect = sorted(spatial_issue_types & connectable_spatial)
if missing_planar_review:
    raise SystemExit("2D topology issues missing explicit review gate: " + ", ".join(missing_planar_review))
if invalid_planar_exemptions:
    raise SystemExit("unknown 2D topology review exemption: " + ", ".join(invalid_planar_exemptions))
if exemptions_in_review_required:
    raise SystemExit("default-separate endpoint exception was incorrectly made mandatory: " + ", ".join(exemptions_in_review_required))
if exemptions_not_connectable:
    raise SystemExit("default-separate endpoint exception lost explicit CONNECT support: " + ", ".join(exemptions_not_connectable))
if missing_spatial_review:
    raise SystemExit("3D topology issues missing explicit review gate: " + ", ".join(missing_spatial_review))
if unsafe_spatial_connect:
    raise SystemExit("3D topology issues incorrectly marked CONNECTABLE: " + ", ".join(unsafe_spatial_connect))

# DXF entity/segment provenance must survive analytic fitting, SketchUp Edge
# creation, native graph creation and subsequent imported-Group recovery.
vector_paths_source = (EXT / "lib" / "lines_to_arcs3" / "vector_paths.rb").read_text(encoding="utf-8")
builder_source = (EXT / "integration" / "sketchup_builder.rb").read_text(encoding="utf-8")
vector_import_source = (EXT / "integration" / "vector_pdf_command.rb").read_text(encoding="utf-8")
native_graph_source = (EXT / "lib" / "lines_to_arcs3" / "r83_native_topology.rb").read_text(encoding="utf-8")
dxf_provenance_contract = {
    "source_segment_identity_retained": "def source_segment_refs" in vector_paths_source,
    "source_segment_output_map": "def source_segment_output_map" in vector_paths_source,
    "native_fit_child_edge_groups": "def create_with_segment_outputs" in builder_source,
    "imported_edge_source_segment_map": "source_entity_segment_to_output_edge_persistent_ids_json" in vector_import_source,
    "group_recovery_imported_edge_bridge": "source_entity_segment_to_imported_edge_persistent_ids_json" in builder_source,
    "group_recovery_output_edge_bridge": "source_entity_segment_to_output_edge_persistent_ids_json" in builder_source,
    "native_graph_source_segment_map": "source_entity_segment_to_output_edge_persistent_ids_json" in native_graph_source,
    "source_document_sha256_scoped_identity": "source_document_sha256" in vector_paths_source,
    "document_scoped_handle_index_on_import": "source_document_handle_to_output_edge_persistent_ids_json" in vector_import_source,
    "document_scoped_handle_index_on_group_recovery": "source_document_handle_to_imported_edge_persistent_ids_json" in builder_source,
    "document_scoped_handle_index_on_native_graph": "source_document_handle_to_output_edge_persistent_ids_json" in native_graph_source,
    "recovered_output_edge_persistent_id": "source_output_edge_persistent_id" in builder_source,
    "nearest_source_edge_hint": "source_edge_persistent_id_hint" in builder_source,
}
missing_dxf_provenance = sorted(name for name,passed in dxf_provenance_contract.items() if not passed)
if missing_dxf_provenance:
    raise SystemExit("DXF source provenance bridge is incomplete: " + ", ".join(missing_dxf_provenance))

loader = (EXT / "loader.rb").read_text(encoding="utf-8")
icon_names = re.findall(r"'([a-z_]+)', LinesToArcs3::", loader)
if not icon_names: raise SystemExit("No R83 toolbar icons registered")
icon_paths = []
for icon in icon_names:
    for size in (24, 32):
        path = EXT / "assets" / f"{icon}_{size}.png"
        if not path.is_file() or path.stat().st_size < 100: raise SystemExit(f"Missing or invalid R83 toolbar icon: {path}")
        icon_paths.append(path)

baseline_bytes = BASELINE.read_bytes()
baseline_sha = sha256(baseline_bytes)
with zipfile.ZipFile(BASELINE) as old:
    if old.testzip(): raise SystemExit("Baseline R83 RBZ is corrupt")
    for path in icon_paths:
        rel = path.relative_to(EXT).as_posix()
        if old.read(f"lines_to_arcs_3_r83_nativejunction_test/{rel}") != path.read_bytes():
            raise SystemExit(f"R83 icon asset changed unexpectedly: {rel}")

collector_test_source = (ROOT / "tests" / "r83" / "test_collector_mock.rb").read_text(encoding="utf-8")
required_collector_cases = (
    "test_closed_rectangle_is_collected_as_one_closed_chain_and_hybrid_fits",
    "test_minimal_four_edge_rectangle_fits_four_endpoint_locked_lines",
    "test_minimal_four_edge_face_boundary_rectangle_is_copy_only_and_fits",
    "test_closed_circle_128_edge_loop_is_collected",
    "test_equal_chord_fit_accepts_128_point_closed_circle",
    "test_face_boundary_96_edge_circle_is_classified_copy_only",
    "test_face_boundary_96_point_circle_fit_is_certified",
    "test_closed_loop_with_selected_branch_spur_recovers_only_cycle_as_copy",
    "test_real_t_branch_is_rejected_with_vertex_and_edge_diagnostics",
    "test_disconnected_closed_loop_is_not_poisoned_by_separate_branch_component",
)
missing_collector_cases = [name for name in required_collector_cases if name not in collector_test_source]
if missing_collector_cases:
    raise SystemExit("LTA-012 collector regression cases missing: " + ", ".join(missing_collector_cases))

HOST_TEST = ROOT / "tests" / "r83" / "R83_HOST_ACCEPTANCE_SKETCHUP_2026.rb"
if not HOST_TEST.is_file(): raise SystemExit("SketchUp 2026 host acceptance script missing")
host_test_source = HOST_TEST.read_text(encoding="utf-8")
required_host_cases = (
    "test_face_boundary_copy_only_conversion",
    "test_all_converted_chains_share_one_output_group",
    "test_four_edge_face_boundary_rectangle_copy_only_conversion",
)
missing_host_cases = [name for name in required_host_cases if name not in host_test_source]
if missing_host_cases:
    raise SystemExit("LTA-012 face-boundary host acceptance cases missing: " + ", ".join(missing_host_cases))
CHECKLIST = ROOT / "docs" / "LTA011_R3_FIRST_HOST_TEST_CHECKLIST_ZH.md"
if not CHECKLIST.is_file(): raise SystemExit("R3 first-host test checklist missing")
checklist_sha = sha256(CHECKLIST.read_bytes())
host_test_sha = sha256(HOST_TEST.read_bytes())
TEST_ROOT = ROOT / "tests"
test_files = sorted(p for p in TEST_ROOT.rglob("*") if p.is_file() and p.suffix in {".rb", ".py"})
if not test_files or HOST_TEST not in test_files: raise SystemExit("R83 automated test manifest is incomplete")
test_file_manifest = {p.relative_to(ROOT).as_posix(): sha256(p.read_bytes()) for p in test_files}
files = [SOURCE / "lines_to_arcs_3_r83_nativejunction_test.rb"] + sorted(p for p in EXT.rglob("*") if p.is_file())
file_manifest = {p.relative_to(SOURCE).as_posix(): sha256(p.read_bytes()) for p in files}
identity = {
    "schema": "lta-build-identity-v1", "classification": "TEST ONLY",
    "source_commit": commit, "source_tree": tree,
    "source_baseline_rbZ": BASELINE.name, "source_baseline_sha256": baseline_sha,
    "build_script": "scripts/build_r83_test_rbz.py", "build_script_sha256": sha256(Path(__file__).read_bytes()),
    "extension_version": ev.group(1), "source_file_count": len(files),
    "source_files_sha256": file_manifest, "toolbar_icons_preserved": len(icon_paths),
    "chinese_reason_labels": len(labels), "untranslated_reason_keys": missing,
    "chinese_topology_issue_labels": len(topology_issue_types),
    "missing_topology_issue_labels": missing_topology,
    "planar_topology_issue_types": sorted(planar_issue_types),
    "planar_review_exemptions": sorted(planar_review_exemptions),
    "missing_planar_review_required": missing_planar_review,
    "invalid_planar_review_exemptions": invalid_planar_exemptions,
    "planar_review_exemptions_in_review_required": exemptions_in_review_required,
    "planar_review_exemptions_not_connectable": exemptions_not_connectable,
    "spatial_topology_issue_types": sorted(spatial_issue_types),
    "missing_spatial_review_required": missing_spatial_review,
    "spatial_connectable_issue_types": unsafe_spatial_connect,
    "dxf_provenance_contract": dxf_provenance_contract,
    "missing_dxf_provenance_contract": missing_dxf_provenance,
    "host_acceptance": "REQUIRED — not certified by this build",
    "host_acceptance_checklist": CHECKLIST.name,
    "host_acceptance_checklist_sha256": checklist_sha,
    "host_acceptance_script": HOST_TEST.name,
    "host_acceptance_script_sha256": host_test_sha,
    "test_file_count": len(test_files),
    "test_files_sha256": test_file_manifest
}
identity_bytes = json.dumps(identity, ensure_ascii=False, indent=2).encode("utf-8")
DIST.mkdir(exist_ok=True)
with zipfile.ZipFile(RBZ, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for p in files: z.write(p, p.relative_to(SOURCE).as_posix())
    z.writestr(IDENTITY_MEMBER, identity_bytes)
with zipfile.ZipFile(RBZ) as z:
    if z.testzip(): raise SystemExit("Built R83 RBZ is corrupt")
    names = z.namelist()
    if len(names) != len(set(names)) or len(names) != len(files) + 1 or IDENTITY_MEMBER not in names:
        raise SystemExit("RBZ archive integrity or build identity mismatch")
    for p in files:
        rel = p.relative_to(SOURCE).as_posix()
        if sha256(z.read(rel)) != file_manifest[rel]: raise SystemExit(f"RBZ source readback mismatch: {rel}")
    embedded = json.loads(z.read(IDENTITY_MEMBER))
    if embedded["source_commit"] != commit or embedded["source_tree"] != tree:
        raise SystemExit("Embedded build identity does not match checkout")

package_sha = sha256(RBZ.read_bytes())
(DIST / f"{NAME}.sha256").write_text(f"{package_sha}  {RBZ.name}\n", encoding="utf-8")
(DIST / IDENTITY_NAME).write_bytes(identity_bytes)
(DIST / f"{NAME}.manifest.json").write_text(json.dumps({
    "package": RBZ.name, "package_sha256": package_sha, "package_bytes": RBZ.stat().st_size,
    "source_commit": commit, "source_tree": tree, "build_identity": IDENTITY_NAME,
    "baseline_rbZ_sha256": baseline_sha, "version": ev.group(1), "source_file_count": len(files),
    "toolbar_icons_preserved": len(icon_paths), "chinese_reason_labels": len(labels),
    "untranslated_reason_keys": missing,
    "chinese_topology_issue_labels": len(topology_issue_types),
    "missing_topology_issue_labels": missing_topology,
    "planar_topology_issue_types": sorted(planar_issue_types),
    "planar_review_exemptions": sorted(planar_review_exemptions),
    "missing_planar_review_required": missing_planar_review,
    "invalid_planar_review_exemptions": invalid_planar_exemptions,
    "planar_review_exemptions_in_review_required": exemptions_in_review_required,
    "planar_review_exemptions_not_connectable": exemptions_not_connectable,
    "spatial_topology_issue_types": sorted(spatial_issue_types),
    "missing_spatial_review_required": missing_spatial_review,
    "spatial_connectable_issue_types": unsafe_spatial_connect,
    "dxf_provenance_contract": dxf_provenance_contract,
    "missing_dxf_provenance_contract": missing_dxf_provenance,
    "classification": "TEST ONLY — Windows SketchUp 2026 host acceptance still required",
    "host_acceptance_checklist": CHECKLIST.name,
    "host_acceptance_checklist_sha256": checklist_sha,
    "host_acceptance_script": HOST_TEST.name,
    "host_acceptance_script_sha256": host_test_sha,
    "test_file_count": len(test_files),
    "test_files_sha256": test_file_manifest
}, ensure_ascii=False, indent=2), encoding="utf-8")
(DIST / HOST_TEST.name).write_bytes(HOST_TEST.read_bytes())
(DIST / CHECKLIST.name).write_bytes(CHECKLIST.read_bytes())
print(json.dumps({"package": RBZ.name, "package_sha256": package_sha, "source_commit": commit,
                  "source_tree": tree, "source_file_count": len(files), "embedded_build_identity": True},
                 ensure_ascii=False, indent=2))
