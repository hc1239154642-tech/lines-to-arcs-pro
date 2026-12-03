"""Actual-file regression tests for the R83 nested DXF parser."""
import json
import math
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import ezdxf

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "r83_baseline_source" / "lines_to_arcs_3_r83_nativejunction_test" / "tools" / "vector_p1_extract.py"


class R83DXFAnalyticSemanticsTest(unittest.TestCase):
    def run_dxf(self, draw):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "analytic.dxf"
            output = Path(directory) / "analytic.json"
            doc = ezdxf.new("R2013")
            doc.header["$INSUNITS"] = 4
            model = doc.modelspace()
            draw(model)
            doc.saveas(source)
            process = subprocess.run(
                [sys.executable, str(HELPER), str(source), str(output)],
                capture_output=True, text=True, timeout=35
            )
            data = json.loads(output.read_text(encoding="utf-8")) if output.exists() else None
            return process, data

    def test_arc_circle_and_positive_negative_bulges_keep_analytic_type_and_handle(self):
        handles = {}

        def draw(model):
            handles["circle"] = model.add_circle((0, 0), 30).dxf.handle
            handles["arc"] = model.add_arc((120, 20), 20, 0, 90).dxf.handle
            handles["positive"] = model.add_lwpolyline(
                [(180, 0, 1), (200, 0, 0)], format="xyb"
            ).dxf.handle
            handles["negative"] = model.add_lwpolyline(
                [(230, 0, -1), (250, 0, 0)], format="xyb"
            ).dxf.handle

        process, data = self.run_dxf(draw)
        self.assertEqual(process.returncode, 0, process.stderr)
        by_handle = {stroke["source_handle"]: stroke for stroke in data["strokes"]}
        self.assertEqual(set(by_handle), set(handles.values()))

        circle = by_handle[handles["circle"]]
        self.assertTrue(circle["closed"])
        self.assertEqual(len(circle["segments"]), 4)
        self.assertTrue(all(s["type"] == "circular_arc" for s in circle["segments"]))
        self.assertEqual(circle["source_entity_type"], "CIRCLE")
        self.assertTrue(all(s["source_entity_handle"] == handles["circle"] for s in circle["segments"]))
        self.assertTrue(all(s['source_geometry']['semantic_type'] == 'circular_arc' for s in circle['segments']))
        self.assertAlmostEqual(2 * math.pi, sum(s['source_geometry']['sweep_rad'] for s in circle['segments']), places=9)
        self.assertAlmostEqual(-2 * math.pi, sum(s["sweep_rad"] for s in circle["segments"]), places=9)

        arc = by_handle[handles["arc"]]
        self.assertEqual(arc["source_entity_type"], "ARC")
        self.assertEqual(arc["segments"][0]["type"], "circular_arc")
        self.assertEqual(arc["segments"][0]["source_entity_type"], "ARC")
        self.assertEqual(arc["segments"][0]["source_entity_handle"], handles["arc"])
        self.assertAlmostEqual(-math.pi / 2, arc["segments"][0]["sweep_rad"], places=9)
        self.assertAlmostEqual(math.pi / 2, arc['segments'][0]['source_geometry']['sweep_rad'], places=9)
        self.assertEqual(arc['segments'][0]['source_geometry']['p'], [[140.0, 20.0], [120.0, 40.0]])

        positive = by_handle[handles["positive"]]["segments"][0]
        negative = by_handle[handles["negative"]]["segments"][0]
        self.assertEqual(positive["type"], "circular_arc")
        self.assertEqual(negative["type"], "circular_arc")
        self.assertLess(positive["sweep_rad"], 0)
        self.assertGreater(negative["sweep_rad"], 0)
        self.assertEqual(positive["source_entity_type"], "LWPOLYLINE")
        self.assertEqual(negative["source_entity_type"], "LWPOLYLINE")
        self.assertEqual(positive['source_geometry']['source_bulge'], 1.0)
        self.assertEqual(negative['source_geometry']['source_bulge'], -1.0)

    def test_mixed_lwpolyline_line_and_bulge_keeps_segment_semantics(self):
        handles = {}

        def draw(model):
            handles["mixed"] = model.add_lwpolyline(
                [(0, 0, 0), (10, 0, 1), (20, 10, 0)], format="xyb"
            ).dxf.handle

        process, data = self.run_dxf(draw)
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(len(data["strokes"]), 1)
        stroke = data["strokes"][0]
        self.assertEqual(stroke["source_handle"], handles["mixed"])
        self.assertEqual(
            [segment["type"] for segment in stroke["segments"]],
            ["line", "circular_arc"],
        )
        self.assertEqual(
            [segment["source_entity_segment_index"] for segment in stroke["segments"]],
            [0, 1],
        )
        self.assertEqual(stroke["segments"][1]["source_geometry"]["source_bulge"], 1.0)
        self.assertTrue(all(
            segment["source_entity_handle"] == handles["mixed"]
            for segment in stroke["segments"]
        ))

    def test_existing_unsupported_visible_entity_still_fails_closed(self):
        def draw(model):
            model.add_spline([(0, 0), (10, 5), (20, 0)])

        process, _ = self.run_dxf(draw)
        self.assertNotEqual(process.returncode, 0)
        self.assertIn("unsupported DXF entity SPLINE", process.stderr)


if __name__ == "__main__":
    unittest.main()
