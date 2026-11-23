from pathlib import Path
import hashlib,zipfile,subprocess,shutil,tempfile,json
ROOT=Path(__file__).resolve().parent
OUT=ROOT.parent
DIR='lines_to_arcs_3_vectorp1_round3_geom_test'
NAME='Lines_To_Arcs_3.0.0-beta.7_LTA011_P1_Round3_GeometryBoundary_TEST'
RBZ=OUT/(NAME+'.rbz')
SRC=OUT/(NAME+'_Source_Evidence.zip')
SHA=OUT/(NAME+'_SHA256SUMS.txt')
BASELINES={
 'Original_beta7_RBZ':OUT/'Lines_To_Arcs_3.0.0-beta.7.rbz',
 'Original_beta7_Source':OUT/'Lines_To_Arcs_3.0.0-beta.7_Source.zip',
 'Round3_localfix_TEST':OUT/'_lta7_received/Lines_To_Arcs_beta7_Round3_PartialFix_TEST.rbz',
 'VectorPDF_P0_TEST':OUT/'Lines_To_Arcs_3.0.0-beta.7_LTA011_VectorPDF_P0_TEST.rbz',
 'P1_Round2_evidence':OUT/'LTA011_P1_Round2_GeometryFix_Evidence.zip',
}
assert all(f.is_file() for f in BASELINES.values()),'missing original baseline'
basehash={k:{'filename':f.name,'sha256':hashlib.sha256(f.read_bytes()).hexdigest(),'bytes':f.stat().st_size} for k,f in BASELINES.items()}
(ROOT/'audit_logs/round3/BASELINE_SHA256.json').write_text(json.dumps(basehash,indent=2),encoding='utf-8')
root_loader=ROOT/(DIR+'.rb')
assert root_loader.is_file() and (ROOT/DIR/'loader.rb').is_file()
runtime=[root_loader]+[f for f in (ROOT/DIR).rglob('*') if f.is_file() and '__pycache__' not in str(f) and f.suffix!='.pyc']
with zipfile.ZipFile(RBZ,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
 for f in sorted(runtime):z.write(f,f.relative_to(ROOT).as_posix())
with zipfile.ZipFile(RBZ) as z:
 assert z.testzip() is None
 assert len(set(z.namelist()))==len(z.namelist())
 for f in runtime:assert z.read(f.relative_to(ROOT).as_posix())==f.read_bytes(),f
 for required in (DIR+'.rb',DIR+'/loader.rb',DIR+'/tools/vector_p1_extract.py',DIR+'/integration/vector_p1_command.rb',DIR+'/integration/vector_diagnostics.rb'):
  assert required in z.namelist(),required
# Prove actual shipped RBZ is loadable by existing independent mocked SketchUp loader
with tempfile.TemporaryDirectory(prefix='lta-round3-rbz-') as t:
 t=Path(t)
 with zipfile.ZipFile(RBZ) as z:z.extractall(t)
 (t/'tests').mkdir()
 shutil.copy2(ROOT/'tests/test_vector_loader.rb',t/'tests/test_vector_loader.rb')
 r=subprocess.run(['ruby',str(t/'tests/test_vector_loader.rb')],capture_output=True,text=True,timeout=30)
 (ROOT/'audit_logs/round3/PACKAGED_LOADER_TEST.log').write_text(r.stdout+'\n'+r.stderr,encoding='utf-8')
 assert r.returncode==0 and '0 failures, 0 errors' in r.stdout,(r.stdout,r.stderr)
 # Critical helper should parse a real SVG from the *extracted* package.
 with tempfile.TemporaryDirectory(prefix='p1-artifact-') as s:
  out=Path(s)/'out.json'
  py=subprocess.run(['python',str(t/DIR/'tools/vector_p1_extract.py'),str(ROOT/'fixtures/p1_layers.svg'),str(out)],capture_output=True,text=True,timeout=20)
  assert py.returncode==0,py.stderr
  data=json.loads(out.read_text())
  assert len(data['strokes'])==2

with zipfile.ZipFile(SRC,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as z:
 for rel in (DIR, 'tests','fixtures','docs','patches','audit_logs'):
  for f in sorted((ROOT/rel).rglob('*')):
   if f.is_file() and '__pycache__' not in str(f) and f.suffix not in ('.pyc',):
    z.write(f,(Path('LTA011_P1_Round3_GeometryBoundary_TEST')/f.relative_to(ROOT)).as_posix())
 for f in (root_loader, ROOT/'README_ROUND3.md', ROOT/'build_round3.py'):
  z.write(f,(Path('LTA011_P1_Round3_GeometryBoundary_TEST')/f.relative_to(ROOT)).as_posix())
 for k,f in BASELINES.items():
  z.write(f,(Path('LTA011_P1_Round3_GeometryBoundary_TEST/immutable_baselines')/f.name).as_posix())
with zipfile.ZipFile(SRC) as z:assert z.testzip() is None
SHA.write_text(''.join(hashlib.sha256(f.read_bytes()).hexdigest()+'  '+f.name+'\n' for f in (RBZ,SRC)),encoding='utf-8')
print('RBZ:',RBZ,RBZ.stat().st_size,hashlib.sha256(RBZ.read_bytes()).hexdigest())
print('SOURCE:',SRC,SRC.stat().st_size,hashlib.sha256(SRC.read_bytes()).hexdigest())
print('SHA:',SHA)
print('runtime_files',len(runtime))
