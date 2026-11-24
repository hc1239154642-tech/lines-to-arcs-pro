"""R4 safety gate: editable text must never disappear during geometry-only vector import."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
import fitz
import ezdxf

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "lines_to_arcs_3_vectorp1_round3_geom_test" / "tools"
P0 = TOOLS / "pdf_vector_extract.py"
P1 = TOOLS / "vector_p1_extract.py"


class TextPreservationGate(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)

    def invoke(self, script, source, *options):
        output = self.base / (script.stem + ".json")
        result = subprocess.run(
            [sys.executable, str(script), str(source), str(output), *options],
            capture_output=True, text=True, timeout=35
        )
        return result, output

    def pdf(self, pages):
        source = self.base / "drawing.pdf"
        document = fitz.open()
        for has_text in pages:
            page = document.new_page(width=240, height=160)
            shape = page.new_shape()
            shape.draw_line(fitz.Point(20, 20), fitz.Point(200, 20))
            shape.finish(color=(0, 0, 0))
            shape.commit()
            if has_text:
                page.insert_text((20, 50), "Door A2", fontsize=12)
        document.save(source)
        document.close()
        return source

    def dxf(self, text_kind=None, hidden=False):
        source = self.base / "drawing.dxf"
        document = ezdxf.new("R2013")
        document.header["$INSUNITS"] = 4
        msp = document.modelspace()
        msp.add_line((0, 0), (100, 0))
        if text_kind:
            layer = "NOT_PRINTED" if hidden else "LABELS"
            document.layers.new(layer)
            if hidden:
                document.layers.get(layer).off()
            if text_kind == "TEXT":
                msp.add_text("Door A2", dxfattribs={"layer": layer})
            elif text_kind == "MTEXT":
                msp.add_mtext("Door A2", dxfattribs={"layer": layer})
            elif text_kind == "DIMENSION":
                msp.add_linear_dim(base=(50, 10), p1=(0, 0), p2=(100, 0), dxfattribs={"layer": layer})
        document.saveas(source)
        return source

    def test_p0_pdf_text_and_stroke_refused_without_output(self):
        result, output = self.invoke(P0, self.pdf([True]))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("LTA-012", result.stderr)
        self.assertIn("extractable text characters", result.stderr)
        self.assertFalse(output.exists())

    def test_p1_pdf_text_and_stroke_refused_without_output(self):
        result, output = self.invoke(P1, self.pdf([True]))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("LTA-012", result.stderr)
        self.assertFalse(output.exists())

    def test_pdf_selected_page_gate_is_not_affected_by_unselected_text(self):
        src = self.pdf([False, True])
        one, output = self.invoke(P1, src, "--pages", "1")
        self.assertEqual(one.returncode, 0, one.stderr)
        self.assertTrue(output.exists())
        output.unlink()
        both, output = self.invoke(P1, src, "--pages", "1-2")
        self.assertNotEqual(both.returncode, 0)
        self.assertIn("page 2", both.stderr)
        self.assertFalse(output.exists())

    def test_p0_pdf_clean_geometry_still_allowed(self):
        result, output = self.invoke(P0, self.pdf([False]))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(output.exists())

    def test_p1_visible_dxf_text_refused(self):
        for kind in ("TEXT", "MTEXT", "DIMENSION"):
            with self.subTest(kind=kind):
                result, output = self.invoke(P1, self.dxf(kind))
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("LTA-012", result.stderr)
                self.assertIn(kind, result.stderr)
                self.assertFalse(output.exists())

    def test_p1_off_layer_text_does_not_block_visible_geometry(self):
        result, output = self.invoke(P1, self.dxf("TEXT", hidden=True))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(output.exists())

    def test_svg_visible_text_is_rejected(self):
        src = self.base / "drawing.svg"
        src.write_text(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
            '<line x1="1" y1="1" x2="90" y2="1" stroke="black"/>'
            '<text x="10" y="20">Door A2</text></svg>', encoding="utf-8"
        )
        result, output = self.invoke(P1, src)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unsupported SVG drawable <text>", result.stderr)
        self.assertFalse(output.exists())


if __name__ == "__main__":
    unittest.main()
