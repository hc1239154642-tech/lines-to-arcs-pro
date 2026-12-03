"""Round-2 independent geometry adversarial tests against the P1 extractor."""
import importlib.util, math, tempfile, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
EXTRACT=ROOT/'r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/tools/vector_p1_extract.py'
spec=importlib.util.spec_from_file_location('vector_p1_round2',EXTRACT)
v=importlib.util.module_from_spec(spec);spec.loader.exec_module(v)

def svg_extract(text):
    with tempfile.TemporaryDirectory() as d:
        p=Path(d)/'input.svg';p.write_text(text,encoding='utf-8')
        return v.svg_extract(p)

def sample(s,t):
    theta=s['start_rad']+s['sweep_rad']*t
    x=s['rx']*math.cos(theta);y=s['ry']*math.sin(theta)
    phi=s['rotation_rad']
    return [s['center'][0]+math.cos(phi)*x-math.sin(phi)*y,s['center'][1]+math.sin(phi)*x+math.cos(phi)*y]

class Round2(unittest.TestCase):
    def test_192_mirror_rotate_ellipse_endpoints(self):
        count=0
        transforms=['scale(-1 1)','scale(1 -1)','scale(-1 -1)','rotate(45)','rotate(-135)',
                    'translate(30 17) rotate(15) scale(-2 2)',
                    'matrix(.6 .8 -.8 .6 30 40)','rotate(90) scale(-1 1)']
        for tr in transforms:
            for angle in (0,13,32,74,150,269):
                for large in (0,1):
                    for sweep in (0,1):
                        svg=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="-500 -500 1000 1000"><g transform="{tr}"><path stroke="black" d="M50 40 A27 18 {angle} {large} {sweep} 92 81"/></g></svg>'
                        seg=svg_extract(svg)['strokes'][0]['segments'][0]
                        for i in (0,1):self.assertLess(v.dist(sample(seg,i),seg['p'][i]),1e-7,(tr,angle,large,sweep,i))
                        # Interior points are the real affine-geometry test; checking endpoints
                        # alone would miss arcs with the right endpoints but wrong interior.
                        original=v.ellipse_arc([50,40],[92,81],27,18,angle,large,sweep)
                        matrix=v.svg_transform(tr)
                        for t in (0.0,0.1,0.3,0.5,0.7,0.9,1.0):
                            mapped=v.transform(matrix,sample(original,t))
                            mapped=[mapped[0]+500,mapped[1]+500]
                            self.assertLess(v.dist(sample(seg,t),mapped),1e-7,(tr,angle,large,sweep,t))
                        count+=1
        self.assertEqual(count,192)
    def test_affine_collapse_fails_closed(self):
        for tr in ('scale(0 1)','scale(1e-12)'):
            svg=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g transform="{tr}"><line x1="10" y1="10" x2="20" y2="10" stroke="black"/></g></svg>'
            with self.assertRaisesRegex(ValueError,'collapsed'):
                svg_extract(svg)
    def test_clipping_mask_and_filter_fail_closed_10_cases(self):
        for typ in ('clip-path','mask','filter'):
            for style in (False,True):
                attr=f'style="{typ}:url(#c)"' if style else f'{typ}="url(#c)"'
                for elem in ('g','line'):
                    if elem=='g':node=f'<g {attr}><line x1="0" y1="10" x2="100" y2="10" stroke="black"/></g>'
                    else:node=f'<line {attr} x1="0" y1="10" x2="100" y2="10" stroke="black"/>'
                    svg=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{node}</svg>'
                    with self.assertRaisesRegex(ValueError,'requires manual review'):svg_extract(svg)
    def test_svg_text_is_explicitly_rejected_until_text_mode(self):
        svg='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><text x="0" y="10">测试</text></svg>'
        with self.assertRaisesRegex(ValueError,'text'):svg_extract(svg)
    def test_scale_binary_boundary_40_steps(self):
        def accepts(x):
            s=f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><g transform="scale({x} 1)"><line x1="10" y1="10" x2="20" y2="10" stroke="black"/></g></svg>'
            try:svg_extract(s);return True
            except ValueError:return False
        lo,hi=0.0,1e-7
        self.assertFalse(accepts(lo));self.assertTrue(accepts(hi))
        for _ in range(40):
            mid=(lo+hi)/2
            if accepts(mid):hi=mid
            else:lo=mid
        self.assertAlmostEqual(hi,1e-9,delta=1e-15)
        self.assertFalse(accepts(lo));self.assertTrue(accepts(hi))
if __name__=='__main__':unittest.main()
