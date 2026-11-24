"""LTA R6: cropped PDF graphics must not silently import out-of-crop paths."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
import fitz

ROOT=Path(__file__).resolve().parents[1]
TOOLS=ROOT/'lines_to_arcs_3_vectorp1_round3_geom_test'/'tools'
P0=TOOLS/'pdf_vector_extract.py'
P1=TOOLS/'vector_p1_extract.py'


class R6PdfCropGuardTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder=Path(self.temp.name)

    def sample(self,crops):
        filename=self.folder/'source.pdf'
        doc=fitz.open()
        for cropped in crops:
            page=doc.new_page(width=300,height=300)
            shape=page.new_shape()
            # This upper line is outside the later 100..200 CropBox.
            shape.draw_line(fitz.Point(0,20),fitz.Point(200,20))
            shape.finish(color=(0,0,0))
            shape.commit()
            shape=page.new_shape()
            # This second line partly crosses the visible CropBox.
            shape.draw_line(fitz.Point(120,150),fitz.Point(250,150))
            shape.finish(color=(1,0,0))
            shape.commit()
            if cropped:
                page.set_cropbox(fitz.Rect(100,100,200,200))
        doc.save(filename)
        doc.close()
        return filename

    def run_extractor(self,script,source,*options):
        outfile=self.folder/(script.stem+'.json')
        if outfile.exists():outfile.unlink()
        cmd=[sys.executable,str(script),str(source),str(outfile),*options]
        result=subprocess.run(cmd,capture_output=True,text=True,timeout=35)
        return result,outfile

    def test_generated_fixture_proves_unseen_path_is_still_returned_by_pymupdf(self):
        source=self.sample([True])
        with fitz.open(source) as doc:
            page=doc[0]
            self.assertEqual(page.rect.width,100)
            self.assertNotEqual(page.cropbox,page.mediabox)
            paths=page.get_drawings()
            self.assertGreaterEqual(len(paths),2)
            self.assertTrue(any(
                item[0]=='l' and
                (item[1].y<0 or item[2].y<0 or item[1].x<0 or item[2].x<0)
                for d in paths for item in d.get('items',[])
            ))

    def test_p0_cropped_pdf_refused_before_output(self):
        src=self.sample([True])
        result,out=self.run_extractor(P0,src)
        self.assertNotEqual(result.returncode,0)
        self.assertIn('CropBox different from MediaBox',result.stderr)
        self.assertFalse(out.exists())

    def test_p1_cropped_pdf_refused_before_output(self):
        src=self.sample([True])
        result,out=self.run_extractor(P1,src)
        self.assertNotEqual(result.returncode,0)
        self.assertIn('CropBox different from MediaBox',result.stderr)
        self.assertFalse(out.exists())

    def test_uncropped_control_p0_p1_still_accept(self):
        src=self.sample([False])
        for script in (P0,P1):
            with self.subTest(script=script.name):
                result,out=self.run_extractor(script,src)
                self.assertEqual(result.returncode,0,result.stderr)
                self.assertTrue(out.exists())

    def test_one_cropped_page_rejects_entire_batch(self):
        src=self.sample([False,True])
        clean,out=self.run_extractor(P1,src,'--pages','1')
        self.assertEqual(clean.returncode,0,clean.stderr)
        batch,out=self.run_extractor(P1,src,'--pages','1-2')
        self.assertNotEqual(batch.returncode,0)
        self.assertIn('page 2',batch.stderr)
        self.assertFalse(out.exists())

    def test_rotated_pdf_remains_explicitly_refused(self):
        src=self.sample([False])
        with fitz.open(src) as doc:
            doc[0].set_rotation(90)
            doc.save(self.folder/'rotated.pdf')
        rotated=self.folder/'rotated.pdf'
        for script in (P0,P1):
            result,out=self.run_extractor(script,rotated)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('rotated',result.stderr.lower())
            self.assertFalse(out.exists())


if __name__=='__main__':
    unittest.main()
