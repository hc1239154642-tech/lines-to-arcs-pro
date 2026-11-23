import importlib.util, math, tempfile, json, sys
from pathlib import Path
R=Path('/mnt/data/LTA011_VectorP1_Round2_GeometryFix_TEST')
S=R/'lines_to_arcs_3_vectorp1_logexport_test/tools/vector_p1_extract.py'
spec=importlib.util.spec_from_file_location('extract',S);mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
results=[]
def record(test,status,detail):
    results.append(dict(test=test,status=status,detail=detail))
def extract_svg(s):
    with tempfile.TemporaryDirectory() as d:
      f=Path(d)/'x.svg';f.write_text(s,encoding='utf-8');return mod.svg_extract(f)
def evalarc(s,t):
    a=s['start_rad']+t*s['sweep_rad'];x=s['rx']*math.cos(a);y=s['ry']*math.sin(a);p=s['rotation_rad']
    return [s['center'][0]+math.cos(p)*x-math.sin(p)*y,s['center'][1]+math.sin(p)*x+math.cos(p)*y]
# 1: geometrical invariants for 8x6 transforms, both sweep flags + ellipse orientation
count=0;errors=[]
transforms=['scale(-1 1)','scale(1 -1)','scale(-1 -1)','rotate(45)','rotate(-135)','translate(30 17) rotate(15) scale(-2 2)','matrix(.6 .8 -.8 .6 30 40)','rotate(90) scale(-1 1)']
rotations=[0,13,32,74,150,269]
for tr in transforms:
 for deg in rotations:
  for large in (0,1):
   for sweep in (0,1):
    svg=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="-500 -500 1000 1000"><g transform="{tr}"><path stroke="black" d="M50 40 A27 18 {deg} {large} {sweep} 92 81"/></g></svg>'
    try:
      s=extract_svg(svg)['strokes'][0]['segments'][0]
      err=max(mod.dist(evalarc(s,k),s['p'][k]) for k in (0,1))
      count+=1
      if err>1e-7:errors.append((tr,deg,large,sweep,err))
    except Exception as ex:errors.append((tr,deg,large,sweep,repr(ex)))
record('SVG_ellipse_affine_endpoints', 'PASS' if not errors else 'FAIL', {'cases':count,'failures':errors[:8],'total_failures':len(errors)})
# 2: dangerous SVG transforms zero-length after transformation
for tr in ('scale(0 1)','matrix(1 1 1 1 0 0)','scale(1e-12)'):
  svg=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g transform="{tr}"><line x1="10" y1="10" x2="20" y2="10" stroke="black"/></g></svg>'
  try:
    data=extract_svg(svg);s=data['strokes'][0]['segments'][0];d=mod.dist(*s['p']);record('SVG_degenerate_'+tr,'FAIL' if d<=1e-8 else 'PASS',{'distance':d,'accepted':True})
  except Exception as ex:record('SVG_degenerate_'+tr,'PASS',{'rejected':str(ex)})
# 3: clipping path reference - should fail closed if clip is not supported
svg='''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs><clipPath id="clip"><rect width="10" height="10"/></clipPath></defs><line x1="0" y1="10" x2="100" y2="10" stroke="black" clip-path="url(#clip)"/></svg>'''
try:
 data=extract_svg(svg);record('SVG_ignored_clip_path','FAIL',{'accepted_full_line':data['strokes'][0]['segments'][0]['p']})
except Exception as ex:record('SVG_ignored_clip_path','PASS',{'rejected':str(ex)})
# 4: text in SVG fail-closed
svg='''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><text x="10" y="20">图纸文字</text><line x1="0" y1="0" x2="50" y2="0" stroke="black"/></svg>'''
try:
 data=extract_svg(svg);record('SVG_text_rejected','FAIL',{'accepted':len(data['strokes'])})
except Exception as ex:record('SVG_text_rejected','PASS',{'rejected':str(ex)})
# 5:  DXF arc endpoints and extrema positive, negative bulge
try:
 import ezdxf
 for bulge in (0.001,0.1,0.5,1,2,5,-0.001,-0.1,-0.5,-1,-2,-5):
  with tempfile.TemporaryDirectory() as d:
   f=Path(d)/'test.dxf';dwg=ezdxf.new('R2013');dwg.header['$INSUNITS']=4;dwg.modelspace().add_lwpolyline([(10,20,bulge),(50,20,0)],format='xyb');dwg.saveas(f)
   data=mod.dxf_extract(f);s=data['strokes'][0]['segments'][0]
   err=max(mod.dist(evalarc(s,k),s['p'][k]) for k in (0,1))
   record('DXF_bulge_'+str(bulge),'PASS' if err<1e-7 else 'FAIL',{'max_endpoint_error':err,'sweep':s['sweep_rad']})
except Exception as ex:record('DXF_loop','ERROR',repr(ex))
# 6: DXF TEXT/MTEXT presence is inventoried but silent drop in payload
try:
 import ezdxf
 with tempfile.TemporaryDirectory() as d:
  f=Path(d)/'text.dxf';dwg=ezdxf.new('R2013');m=dwg.modelspace();m.add_line((0,0),(100,0));m.add_text('中文TEXT',dxfattribs={'height':2.5});m.add_mtext('MText');dwg.saveas(f)
  data=mod.dxf_extract(f);record('DXF_text_inventory', 'WARN', {'ignored':data['ignored_non_curve_entities'],'text_objects_in_payload':len(data.get('text_objects',[]))})
except Exception as ex:record('DXF_text_inventory','ERROR',repr(ex))
print(json.dumps(results,indent=2,ensure_ascii=False))
summary={x:sum(r['status']==x for r in results) for x in {'PASS','FAIL','WARN','ERROR'}}
print('SUMMARY',summary)
Path('/mnt/data/LTA011_VectorP1_Round2_GeometryFix_TEST/audit_logs/p1_redteam/ROUND2_AFTER.json').write_text(json.dumps({'summary':summary,'results':results},indent=2,ensure_ascii=False))
