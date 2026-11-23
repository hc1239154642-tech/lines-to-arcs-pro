import json, re, subprocess, sys, time
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
TESTS=[
 ('PDF extracted real files','python',[sys.executable,'-m','unittest','discover','-s','tests','-p','test_pdf_extractor.py','-v']),
 ('Vector mathematics','ruby',['ruby','tests/test_vector_paths.rb']),
 ('PDF command adapter mock','mock',['ruby','tests/test_vector_pdf_command_mock.rb']),
 ('SketchUp transaction mock','mock',['ruby','tests/test_vector_pdf_transaction_mock.rb']),
 ('SketchUp extension loader mock','mock',['ruby','tests/test_vector_loader.rb']),
]
BASE=ROOT/'baseline_regression/Lines_To_Arcs_beta7_GateAlpha_TEST/tests'
for item in ('test_alpha_polarity.rb','test_image_trace.rb','test_total_error_budget.rb','test_native_arc_guard.rb','test_spatial_engine.rb','test_host_arc_gate_strict.rb'):
 TESTS.append(('Baseline '+item,'baseline',['ruby',str(BASE/item)]))
results=[]
for name,kind,cmd in TESTS:
 start=time.monotonic()
 try:
  r=subprocess.run(cmd,cwd=ROOT,capture_output=True,text=True,timeout=100)
  exit_code=r.returncode
  output=r.stdout+'\n'+r.stderr
 except subprocess.TimeoutExpired as exc:
  exit_code=124;output='TIMEOUT\n'+str(exc)
 match=re.search(r'(\d+) runs?, (\d+) assertions?, (\d+) failures?, (\d+) errors?',output)
 if kind=='python':
  matchpy=re.search(r'Ran (\d+) tests?',output)
  cases=int(matchpy.group(1)) if matchpy else None
  assertions=None
 else:
  cases=int(match.group(1)) if match else None
  assertions=int(match.group(2)) if match else None
 results.append(dict(name=name,kind=kind,cases=cases,assertions=assertions,exit=exit_code,duration_s=round(time.monotonic()-start,3)))
 (ROOT/'audit_logs'/(name.replace(' ','_')+'.log')).write_text('$ '+' '.join(cmd)+'\n'+output,encoding='utf-8')
 print(name,'EXIT',exit_code,'cases',cases,'assertions',assertions)
summary={'environment':'Linux Ruby 3.3.8 / PyMuPDF 1.26.7; NOT SketchUp 2026 Windows',
 'tests':results, 'test_executions':sum(r['cases'] or 0 for r in results),
 'ruby_assertions':sum(r['assertions'] or 0 for r in results),
 'all_completed':all(r['exit']==0 for r in results),
 'windows_sketchup_host':'NOT RUN','independent_second_agent':'NOT RUN'}
(ROOT/'audit_logs/VALIDATION_SUMMARY.json').write_text(json.dumps(summary,indent=2,ensure_ascii=False),encoding='utf-8')
print('SUMMARY',summary['test_executions'],'tests;',summary['ruby_assertions'],'ruby assertions; complete',summary['all_completed'])
sys.exit(0 if summary['all_completed'] else 1)
