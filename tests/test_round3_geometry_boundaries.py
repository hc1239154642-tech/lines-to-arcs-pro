"""Round-3 adversarial probes: conservative rejection and endpoint integrity.
Run before fixes to retain reproducible regressions.
"""
import sys,unittest,math,tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'r83_baseline_source'/'lines_to_arcs_3_r83_nativejunction_test'/'tools'))
import vector_p1_extract as v

def extract(s):
    with tempfile.TemporaryDirectory() as d:
        f=Path(d)/'geometry.svg';f.write_text(s,encoding='utf-8')
        return v.svg_extract(f)

def svg(node):
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'+node+'</svg>'

class Round3Geometry(unittest.TestCase):
    def test_affine_cubic_all_control_points_collapse(self):
        for transform in ('scale(0 1)','scale(1e-12 1)','matrix(0 0 0 1 0 0)'):
            with self.subTest(transform=transform):
                input_svg=svg(f'<g transform="{transform}"><path stroke="black" fill="none" d="M1 10 C3 10 6 10 9 10"/></g>')
                with self.assertRaisesRegex(ValueError,'collapsed|degenerate'):
                    extract(input_svg)
    def test_nested_opacity_cannot_be_overridden_by_child(self):
        for group,child in (('opacity="0.2"','opacity="1"'),('style="opacity:0.5"','style="opacity:1"'),('opacity="0.5"','opacity="0.5"')):
            with self.subTest(group=group,child=child):
                with self.assertRaisesRegex(ValueError,'translucent'):
                    extract(svg(f'<g {group}><line x1="1" y1="2" x2="90" y2="2" stroke="black" {child}/></g>'))
    def test_stroke_width_zero_is_not_visible_geometry(self):
        for attr in ('stroke-width="0"','style="stroke:black;stroke-width:0"'):
            with self.subTest(attr=attr):
                with self.assertRaisesRegex(ValueError,'stroke.width|invisible'):
                    extract(svg(f'<line x1="1" y1="1" x2="50" y2="10" stroke="black" {attr}/>'))
    def test_cubic_with_equal_endpoints_but_nonzero_loop_is_not_deleted(self):
        result=extract(svg('<path stroke="black" fill="none" d="M10 10 C30 40 40 30 10 10"/>'))
        self.assertEqual(result['strokes'][0]['segments'][0]['type'],'cubic')
    def test_parent_and_child_opaque_is_supported(self):
        out=extract(svg('<g opacity="1"><line x1="1" y1="2" x2="50" y2="2" stroke="black" opacity="1"/></g>'))
        self.assertEqual(len(out['strokes']),1)
    def test_svg_inline_style_wins_and_descendant_visibility_can_override(self):
        cases=[
            ('<line x1="0" y1="0" x2="10" y2="0" stroke="black" style="stroke:none"/>',0),
            ('<line x1="0" y1="0" x2="10" y2="0" stroke="none" style="stroke:black"/>',1),
            ('<g visibility="hidden"><line x1="0" y1="0" x2="10" y2="0" stroke="black" visibility="visible"/></g>',1),
            ('<g visibility="hidden"><line x1="0" y1="0" x2="10" y2="0" stroke="black"/></g>',0),
            ('<g display="none"><line x1="0" y1="0" x2="10" y2="0" stroke="black" visibility="visible"/></g>',0),
            ('<g style="visibility:hidden"><line x1="0" y1="0" x2="10" y2="0" stroke="black" style="visibility:visible"/></g>',1),
            ('<line x1="0" y1="0" x2="10" y2="0" stroke="black" style="visibility:hidden"/>',0),
        ]
        for node,expected in cases:
            with self.subTest(node=node):
                self.assertEqual(len(extract(svg(node))['strokes']),expected)

    def test_dxf_hidden_entities_excluded_from_bounds_and_scale(self):
        import ezdxf
        with tempfile.TemporaryDirectory() as td:
            f=Path(td)/'visible_only.dxf'
            d=ezdxf.new('R2013');d.header['$INSUNITS']=4
            m=d.modelspace()
            m.add_line((0,0),(10,0))
            baseline=None
            d.saveas(f);baseline=v.dxf_extract(f)
            self.assertEqual(len(baseline['strokes']),1)
            d.layers.new('OFF')
            d.layers.get('OFF').off()
            m.add_line((1000,0),(1010,0),dxfattribs={'layer':'OFF'})
            d.layers.new('FROZEN')
            d.layers.get('FROZEN').freeze()
            m.add_line((1500,0),(1510,0),dxfattribs={'layer':'FROZEN'})
            m.add_line((2000,0),(2010,0),dxfattribs={'invisible':1})
            d.saveas(f)
            result=v.dxf_extract(f)
            self.assertEqual(len(result['strokes']),1)
            self.assertEqual(result['dxf_original_bounds'],baseline['dxf_original_bounds'])
            self.assertEqual(result['suggested_page_width_mm'],baseline['suggested_page_width_mm'])
            self.assertEqual(result['ignored_hidden_entities'],
                             {'off_or_frozen_layer':2,'invisible_entity':1})

    def test_svg_cubic_source_threshold_is_not_physical_accuracy_proof(self):
        # The source-coordinate EPS threshold is not a millimetre claim.
        # Actual SketchUp preview/build gates require separate end-to-end tests.
        for scale,allowed in ((1e-9,False),(1.25e-9,False),(2e-9,True)):
            node=f'<g transform="scale({scale} 1)"><path stroke="black" d="M0 0 C2 0 6 0 8 0"/></g>'
            with self.subTest(scale=scale):
                if allowed:
                    self.assertEqual(len(extract(svg(node))['strokes']),1)
                else:
                    with self.assertRaisesRegex(ValueError,'collapsed'):
                        extract(svg(node))

    def test_pdf_multi_page_analytic_center_matches_translated_endpoints(self):
        # Contract test of vector schema: pages move *all* geometric origins,
        # not only the endpoints. Current PyMuPDF usually returns cubics.
        import fitz, pdf_vector_extract as pdf_extractor
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as d:
            f=Path(d)/'pages.pdf';doc=fitz.open()
            for _ in range(2):
                pg=doc.new_page(width=240,height=160)
                sh=pg.new_shape();sh.draw_line(fitz.Point(10,10),fitz.Point(20,20));sh.finish(color=(0,0,0));sh.commit()
            doc.save(f)
            def arc_stub(index,drawing):
                return ([{'segments':[{'type':'elliptical_arc','center':[50,70],
                    'rx':10,'ry':10,'rotation_rad':0.,'start_rad':0.,
                    'sweep_rad':math.pi/2.,'p':[[60,70],[50,80]]}],
                    'closed':False,'subpath':0,'source_path':index}],None)
            with patch.object(pdf_extractor,'parse_drawing',side_effect=arc_stub):
                data=v.pdf_extract(f,'1-2')
            self.assertEqual(len(data['strokes']),2)
            for i,s in enumerate(data['strokes']):
                g=s['segments'][0];shift=i*252.
                self.assertAlmostEqual(g['center'][0],50+shift)
                self.assertAlmostEqual(g['p'][0][0],60+shift)
                self.assertLess(v.dist([g['center'][0]+g['rx'],g['center'][1]],g['p'][0]),1e-9)
    def test_dxf_ocs_and_unitless_scale_not_guessed(self):
        import ezdxf
        with tempfile.TemporaryDirectory() as td:
            f=Path(td)/'unitless.dxf';doc=ezdxf.new('R2013')
            doc.header['$INSUNITS']=0
            doc.modelspace().add_circle((0,0),20)
            doc.saveas(f)
            result=v.dxf_extract(f)
            self.assertIsNone(result['suggested_page_width_mm'])
            doc=ezdxf.new('R2013');doc.header['$INSUNITS']=4
            doc.modelspace().add_arc((0,0),10,start_angle=0,end_angle=90,dxfattribs={'extrusion':(0,1,0)})
            doc.saveas(f)
            with self.assertRaisesRegex(ValueError,'non-WCS'):
                v.dxf_extract(f)
    def test_svg_nonuniform_ellipse_transform_remains_explicitly_refused(self):
        for transform in ('scale(2 1)','matrix(1 0 0.2 1 0 0)','scale(0 1)'):
            with self.subTest(transform=transform):
                with self.assertRaisesRegex(ValueError,'non-uniform.*requires geometry review'):
                    extract(svg(f'<g transform="{transform}"><circle cx="50" cy="50" r="10" stroke="black" fill="none"/></g>'))
    def test_arc_reflection_parameter_invariants(self):
        for a in (0,30,90,180):
            for sweep in (0,1):
                out=extract(svg(f'<g transform="translate(70 60) rotate({a}) scale(-1 1)"><path stroke="black" fill="none" d="M10 20 A10 20 15 0 {sweep} 30 35"/></g>'))
                seg=out['strokes'][0]['segments'][0]
                for t,p in ((0,seg['p'][0]),(1,seg['p'][-1])):
                    th=seg['start_rad']+seg['sweep_rad']*t;r=seg['rotation_rad']
                    got=[seg['center'][0]+seg['rx']*math.cos(r)*math.cos(th)-seg['ry']*math.sin(r)*math.sin(th),seg['center'][1]+seg['rx']*math.sin(r)*math.cos(th)+seg['ry']*math.cos(r)*math.sin(th)]
                    self.assertLess(v.dist(got,p),1e-7)

if __name__=='__main__':unittest.main()
