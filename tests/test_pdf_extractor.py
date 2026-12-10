import json, subprocess, sys, tempfile, unittest
from pathlib import Path
import fitz

ROOT=Path(__file__).resolve().parents[1]
PYEX=ROOT/'r83_baseline_source/lines_to_arcs_3_r83_nativejunction_test/tools/pdf_vector_extract.py'

class PDFExtractionTests(unittest.TestCase):
    def test_known_circle_and_line(self):
        with tempfile.TemporaryDirectory() as tmp:
            out=Path(tmp)/'out.json'
            p=subprocess.run([sys.executable,str(PYEX),str(ROOT/'fixtures/vector_known_circle.pdf'),str(out)],capture_output=True,text=True)
            self.assertEqual(p.returncode,0,p.stderr)
            data=json.loads(out.read_text())
            self.assertEqual(data['schema'],'lta-vector-paths-v1')
            self.assertEqual(len(data['strokes']),2)
            self.assertEqual([len(s['segments']) for s in data['strokes']],[4,1])
            self.assertEqual([s['closed'] for s in data['strokes']],[True,False])
    def test_fill_only_pdf_explicitly_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'fill.pdf'; out=Path(tmp)/'out.json'
            d=fitz.open();p=d.new_page();s=p.new_shape();s.draw_rect(fitz.Rect(20,20,40,50));s.finish(color=None,fill=(1,0,0));s.commit();d.save(path)
            r=subprocess.run([sys.executable,str(PYEX),str(path),str(out)],capture_output=True,text=True)
            self.assertNotEqual(r.returncode,0)
            self.assertFalse(out.exists())
    def test_raster_pdf_explicitly_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'raster.pdf'; out=Path(tmp)/'out.json'
            d=fitz.open();p=d.new_page(); pix=fitz.Pixmap(fitz.csGRAY,fitz.IRect(0,0,30,30),0); pix.clear_with(255)
            p.insert_image(fitz.Rect(20,20,80,80),pixmap=pix);d.save(path)
            r=subprocess.run([sys.executable,str(PYEX),str(path),str(out)],capture_output=True,text=True)
            self.assertNotEqual(r.returncode,0)
            self.assertIn('No stroked vector',r.stderr)
    def test_out_of_bounds_page_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            out=Path(tmp)/'out.json'
            r=subprocess.run([sys.executable,str(PYEX),str(ROOT/'fixtures/vector_known_circle.pdf'),str(out),'--page','2'],capture_output=True)
            self.assertNotEqual(r.returncode,0)
    def test_dashes_rejected_before_partial_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'dashed.pdf';out=Path(tmp)/'out.json'
            d=fitz.open();p=d.new_page();s=p.new_shape();s.draw_line(fitz.Point(10,10),fitz.Point(100,10));s.finish(color=(0,0,0),dashes='[3 3] 0');s.commit();d.save(path)
            r=subprocess.run([sys.executable,str(PYEX),str(path),str(out)],capture_output=True,text=True)
            self.assertNotEqual(r.returncode,0)
            self.assertFalse(out.exists())
    def test_known_open_quarter_arc_as_single_cubic(self):
        from reportlab.pdfgen import canvas
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/'openarc.pdf';out=Path(tmp)/'out.json'
            c=canvas.Canvas(str(path),pagesize=(566.92913386,566.92913386))
            p=c.beginPath();R=56.692913386;k=.5522847498
            # reportlab coordinates are bottom-left origin, the extracted
            # PDF path uses top-left page coordinates after PDF transforms.
            p.moveTo(280+R,280)
            p.curveTo(280+R,280+k*R,280+k*R,280+R,280,280+R)
            c.drawPath(p,stroke=1,fill=0);c.save()
            r=subprocess.run([sys.executable,str(PYEX),str(path),str(out)],capture_output=True,text=True)
            self.assertEqual(r.returncode,0,r.stderr)
            data=json.loads(out.read_text())
            self.assertEqual(len(data['strokes']),1)
            self.assertFalse(data['strokes'][0]['closed'])
            self.assertEqual(len(data['strokes'][0]['segments']),1)

if __name__=='__main__':unittest.main()
