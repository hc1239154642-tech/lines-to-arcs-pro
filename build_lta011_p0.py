from pathlib import Path
import zipfile,hashlib,shutil,difflib,json,subprocess,sys,tempfile
ROOT=Path(__file__).resolve().parent
DATA=ROOT.parent
NAME='Lines_To_Arcs_3.0.0-beta.7_LTA011_VectorPDF_P0_TEST'
RBZ=DATA/(NAME+'.rbz')
ZIP=DATA/(NAME+'_Source_Evidence.zip')
SHA=DATA/(NAME+'_SHA256SUMS.txt')
BASE=DATA/'Lines_To_Arcs_3.0.0-beta.7_AuditFix_GateAlpha_TEST.rbz'
BASE_SOURCE=DATA/'Lines_To_Arcs_3.0.0-beta.7_Source.zip'
BASE_RBZ=DATA/'Lines_To_Arcs_3.0.0-beta.7.rbz'
ROUND3=DATA/'_lta7_received/Lines_To_Arcs_beta7_Round3_PartialFix_TEST.rbz'
DIR='lines_to_arcs_3_vectorp1_logexport_test'

# Immutable baseline hashes, original files not overwritten.
source_baselines={'beta7_rbz':BASE_RBZ,'beta7_source_zip':BASE_SOURCE,
 'gatealpha_rbz':BASE,'round3_localfix_test':ROUND3}
for key,p in source_baselines.items():
 if not p.is_file():raise SystemExit('MISSING IMMUTABLE BASELINE '+str(p))
( ROOT/'audit_logs/BASELINE_HASHES.json').write_text(json.dumps({k:{'file':p.name,'sha256':hashlib.sha256(p.read_bytes()).hexdigest(),'bytes':p.stat().st_size} for k,p in source_baselines.items()},indent=2),encoding='utf-8')

# Trace runtime changes relative to latest Gate+Alpha test, not claim to change math.
with zipfile.ZipFile(BASE) as archive:
 old={name.split('/',1)[1]:archive.read(name) for name in archive.namelist() if name.startswith('lines_to_arcs_3_gatealpha_test/') and not name.endswith('/')}
new={str(f.relative_to(ROOT/DIR)):f.read_bytes() for f in (ROOT/DIR).rglob('*') if f.is_file()}
changes=[]
for rel in sorted(set(old)|set(new)):
 a,b=old.get(rel),new.get(rel)
 if a is None: changes.append('ADDED '+rel)
 elif b is None: changes.append('REMOVED '+rel)
 elif a!=b: changes.append('CHANGED '+rel)
(ROOT/'audit_logs/RUNTIME_FILE_DIFF_SUMMARY.txt').write_text('\n'.join(changes)+'\n',encoding='utf-8')
for rel in ('loader.rb','lib/lines_to_arcs3.rb'):
 a=old[rel].decode('utf-8').splitlines(True)
 b=new[rel].decode('utf-8').splitlines(True)
 (ROOT/'audit_logs'/('DIFF_'+rel.replace('/','_')+'.patch')).write_text(''.join(difflib.unified_diff(a,b,fromfile='GateAlpha/'+rel,tofile='VectorP0/'+rel)),encoding='utf-8')

# Exactly source code + one new root loader; no evidence docs installed into SketchUp.
with zipfile.ZipFile(RBZ,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as archive:
 f=ROOT/(DIR+'.rb')
 archive.write(f,f.name)
 for f in sorted((ROOT/DIR).rglob('*')):
  if f.is_file():archive.write(f,str(f.relative_to(ROOT)))
with zipfile.ZipFile(RBZ) as archive:
 assert archive.testzip() is None
 files=archive.namelist()
 for essential in (DIR+'.rb',DIR+'/loader.rb',DIR+'/integration/vector_pdf_command.rb',DIR+'/lib/lines_to_arcs3/vector_paths.rb',DIR+'/tools/pdf_vector_extract.py',DIR+'/assets/vector_pdf_24.png'):
  assert essential in files,essential
 for filename in files:
  if filename.startswith(DIR+'/'):
   assert archive.read(filename)==(ROOT/filename).read_bytes(),filename

# Re-extract and simulate SketchUp loader in a new directory, no reused local files.
with tempfile.TemporaryDirectory(prefix='lta011-packaged-loader-') as tmp:
 out=Path(tmp)
 with zipfile.ZipFile(RBZ) as archive:archive.extractall(out)
 (out/'tests').mkdir()
 shutil.copy2(ROOT/'tests/test_vector_loader.rb',out/'tests/test_vector_loader.rb')
 r=subprocess.run(['ruby',str(out/'tests/test_vector_loader.rb')],capture_output=True,text=True,timeout=25)
 (ROOT/'audit_logs/PACKAGED_RBZ_LOADER_TEST.txt').write_text(r.stdout+'\n'+r.stderr,encoding='utf-8')
 if r.returncode:raise SystemExit('PACKAGED RBZ LOAD TEST FAILED: '+r.stdout+r.stderr)
 assert '0 failures, 0 errors' in r.stdout

# Source+fixtures+logs+immutable originals, reproducible audit record.
with zipfile.ZipFile(ZIP,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as archive:
 for sub in ('lines_to_arcs_3_vectorp1_logexport_test','tests','fixtures','docs','audit_logs'):
  for f in sorted((ROOT/sub).rglob('*')):
   if f.is_file() and '__pycache__' not in str(f):archive.write(f,'LTA011_VectorPDF_P0_TEST/'+str(f.relative_to(ROOT)))
 for f in ('lines_to_arcs_3_vectorp1_logexport_test.rb','README_LTA011_P0.md','build_lta011_p0.py'):
  archive.write(ROOT/f,'LTA011_VectorPDF_P0_TEST/'+f)
 for key,path in source_baselines.items():
  archive.write(path,'LTA011_VectorPDF_P0_TEST/immutable_baselines/'+path.name)
with zipfile.ZipFile(ZIP) as archive:assert archive.testzip() is None

manifest=''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n' for p in [RBZ,ZIP])
SHA.write_text(manifest,encoding='utf-8')
print('RUNTIME CHANGES:\n'+'\n'.join(changes))
print('RBZ',RBZ.name,RBZ.stat().st_size,hashlib.sha256(RBZ.read_bytes()).hexdigest())
print('SOURCE',ZIP.name,ZIP.stat().st_size,hashlib.sha256(ZIP.read_bytes()).hexdigest())
print('SAVED',SHA.name)
