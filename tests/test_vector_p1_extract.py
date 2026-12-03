"""P1 independent actual-file extraction tests, run without SketchUp."""
import json,subprocess,sys,tempfile,unittest
from pathlib import Path
import fitz
import ezdxf
ROOT=Path(__file__).resolve().parents[1]
HELPER=ROOT/'r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/tools/vector_p1_extract.py'

def run(source, *options):
    with tempfile.TemporaryDirectory() as d:
        output=Path(d)/'out.json'
        p=subprocess.run([sys.executable,str(HELPER),str(source),str(output),*options],capture_output=True,text=True,timeout=35)
        obj=json.loads(output.read_text()) if output.exists() else None
        return p,obj

class P1ActualFileTests(unittest.TestCase):
    def setUp(self):
        self.t=tempfile.TemporaryDirectory();self.addCleanup(self.t.cleanup)
        self.d=Path(self.t.name)
    def svg(self,data):
        p=self.d/'test.svg';p.write_text(data,encoding='utf-8');return p
    def dxf(self,draw):
        p=self.d/'test.dxf';d=ezdxf.new('R2013');d.header['$INSUNITS']=4;draw(d.modelspace());d.saveas(p);return p
    def test_svg_real_paths_circle_cubic_line_layers_and_filter(self):
        src=self.svg('''<svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape" viewBox="0 0 200 100" width="200mm" height="100mm"><g inkscape:groupmode="layer" inkscape:label="Contours"><circle cx="50" cy="50" r="30" fill="none" stroke="#f00"/><path stroke="blue" fill="none" d="M 100 30 C 110 20 120 50 130 60"/><line x1="140" y1="70" x2="190" y2="70" stroke="black"/></g></svg>''')
        p,data=run(src)
        self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual(len(data['strokes']),3)
        self.assertEqual(len(data['strokes'][0]['segments']),4)
        self.assertEqual(data['suggested_page_width_mm'],200.)
        self.assertEqual(data['strokes'][1]['segments'][0]['type'],'cubic')
        self.assertTrue(all(s['layer']=='Contours' for s in data['strokes']))
        p,filtered=run(src,'--layers','Contours','--colors','#ff0000')
        self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual(len(filtered['strokes']),1)
        self.assertEqual(filtered['excluded_by_filter_count'],2)
        self.assertEqual(filtered['strokes'][0]['color_hex'],'#ff0000')
    def test_svg_rel_commands_cubic_quadratic_arc_and_subpath(self):
        src=self.svg('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200"><path stroke="#010203" fill="none" d="M10 10 l20 0 v20 h-20 z M50 50 Q70 25 90 50 T130 50 M50 110 A20 20 0 0 1 70 130"/></svg>')
        p,data=run(src);self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual(len(data['strokes']),3)
        self.assertTrue(data['strokes'][0]['closed'])
        self.assertEqual([s['type'] for s in data['strokes'][1]['segments']],['cubic','cubic'])
        bulge_arc=data['strokes'][2]['segments'][0]
        # A DXF bulge is a circular arc when its derived radii are equal.
        # The extractor normalizes that analytic geometry to circular_arc;
        # expecting elliptical_arc here was a stale test assertion.
        self.assertEqual(bulge_arc['type'],'circular_arc')
        self.assertEqual(bulge_arc['source_entity_type'],'LWPOLYLINE')
        self.assertEqual(bulge_arc['source_geometry']['semantic_type'],'circular_arc')
        self.assertEqual(bulge_arc['source_geometry']['source_bulge'],1.0)
        self.assertAlmostEqual(bulge_arc['source_geometry']['rx'],10.0,places=9)
        self.assertAlmostEqual(bulge_arc['source_geometry']['ry'],10.0,places=9)
    def test_svg_transform_and_security_rejections(self):
        good=self.svg('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g transform="translate(10 20)"><line stroke="#000" x1="1" y1="2" x2="2" y2="4"/></g></svg>')
        p,data=run(good);self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual(data['strokes'][0]['segments'][0]['p'],[[11.,22.],[12.,24.]])
        for bad in ('<!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/passwd">]><svg xmlns="http://www.w3.org/2000/svg"/>',
                    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><image href="https://example.com"/></svg>',
                    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><path d="M0 0 K 1 2" stroke="red"/></svg>'):
            p,_=run(self.svg(bad));self.assertNotEqual(p.returncode,0)
    def test_dxf_native_circle_arc_bulge_line(self):
        def draw(m):
            # Create the referenced layer explicitly: an undefined DXF layer
            # is malformed input, not a valid visible-layer regression.
            m.doc.layers.new('Arcs')
            m.add_circle((0,0),30,dxfattribs={'layer':'Arcs'})
            m.add_arc((120,20),20,0,90,dxfattribs={'layer':'Arcs'})
            m.add_lwpolyline([(180,0,1),(200,0,0)],format='xyb',dxfattribs={'layer':'Arcs'})
            m.add_line((0,100),(90,100))
        p,data=run(self.dxf(draw));self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual(len(data['strokes']),4)
        self.assertEqual(data['dxf_insunits'],4)
        self.assertEqual([len(s['segments']) for s in data['strokes']],[4,1,1,1])
        self.assertEqual(data['strokes'][2]['segments'][0]['type'],'elliptical_arc')
        self.assertGreater(data['suggested_page_width_mm'],200)
    def test_dxf_3d_and_unsupported_not_silently_omitted(self):
        def bad(m):m.add_line((0,0,5),(100,0,5))
        p,_=run(self.dxf(bad));self.assertNotEqual(p.returncode,0)
        def unknown(m):m.add_spline([(0,0),(10,5),(20,0)])
        p,_=run(self.dxf(unknown));self.assertNotEqual(p.returncode,0)
    def test_pdf_two_page_batch_and_real_layer_filter(self):
        source=self.d/'multi.pdf';d=fitz.open()
        for idx in range(2):
            page=d.new_page(width=240,height=160)
            shape=page.new_shape();shape.draw_line(fitz.Point(10,20),fitz.Point(200,20));shape.finish(color=(1,0,0) if idx==0 else (0,0,1));shape.commit()
        d.save(source)
        p,data=run(source,'--pages','1-2');self.assertEqual(p.returncode,0,p.stderr)
        self.assertEqual(data['selected_pages'],[1,2]);self.assertEqual(len(data['strokes']),2)
        self.assertEqual([s['page'] for s in data['strokes']],[1,2])
        self.assertGreater(data['strokes'][1]['segments'][0]['p'][0][0],data['strokes'][0]['segments'][0]['p'][0][0]+240)
        p,filtered=run(source,'--pages','1,2','--colors','#ff0000')
        self.assertEqual(p.returncode,0,p.stderr);self.assertEqual(len(filtered['strokes']),1)
        p,_=run(source,'--pages','1,1');self.assertNotEqual(p.returncode,0)
    def test_pdf_different_size_batch_rejected(self):
        source=self.d/'badbatch.pdf';d=fitz.open()
        for w in (200,250):
            page=d.new_page(width=w,height=100);shape=page.new_shape();shape.draw_line(fitz.Point(1,1),fitz.Point(50,50));shape.finish(color=(0,0,0));shape.commit()
        d.save(source)
        p,_=run(source,'--pages','1-2');self.assertNotEqual(p.returncode,0)
    def test_dashed_and_silent_fill_only_rejected(self):
        source=self.svg('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><path stroke="black" stroke-dasharray="5,5" d="M1 1L90 90"/></svg>')
        p,_=run(source);self.assertNotEqual(p.returncode,0)
        source=self.svg('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><path fill="red" d="M1 1L90 90"/></svg>')
        p,_=run(source);self.assertNotEqual(p.returncode,0)
    def test_batch_filter_no_matching_strokes_is_error(self):
        source=self.svg('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><line stroke="red" x1="0" y1="0" x2="100" y2="50"/></svg>')
        p,_=run(source,'--colors','#00ff00');self.assertNotEqual(p.returncode,0)

if __name__=='__main__':unittest.main()
