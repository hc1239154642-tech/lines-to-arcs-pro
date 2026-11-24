"""Versioned beta.10 TEST RBZ must not overwrite Round3/R4/R5 installations."""
import hashlib
import json
import subprocess
import sys
import unittest
import zipfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
VERSION=json.loads((ROOT/'VERSION.json').read_text(encoding='utf-8'))
PACKAGE=ROOT/'dist'/('Lines_To_Arcs_'+VERSION['version']+'_R6_TEST.rbz')
MANIFEST=Path(str(PACKAGE)+'.manifest.json')
SOURCE_ID='lines_to_arcs_3_vectorp1_round3_geom_test'
R4_ID='lines_to_arcs_3_r4_geomscale_test'
R5_ID='lines_to_arcs_3_r5_precision_test'
R6_ID='lines_to_arcs_3_r6_vectorgate_test'

class R6PackageTest(unittest.TestCase):
    def test_install_identity_and_no_older_extension_files(self):
        self.assertEqual(VERSION['full_version'],'3.0.0-beta.10-r6-test.1')
        with zipfile.ZipFile(PACKAGE) as archive:
            names=archive.namelist()
            self.assertIn(R6_ID+'.rb',names)
            self.assertIn(R6_ID+'/loader.rb',names)
            self.assertIn(R6_ID+'/lib/lines_to_arcs3/precision_certificate.rb',names)
            for old in (SOURCE_ID,R4_ID,R5_ID):
                self.assertNotIn(old+'.rb',names)
                self.assertFalse(any(item.startswith(old+'/') for item in names))
            entry=archive.read(R6_ID+'.rb').decode('utf-8')
            self.assertIn(VERSION['full_version'],entry)
            self.assertIn(R6_ID+'/loader',entry)
            self.assertIn("Lines To Arcs 3.0 R6 Vector Geometry TEST",entry)
            loader=archive.read(R6_ID+'/loader.rb').decode('utf-8')
            self.assertIn('Lines To Arcs 3 R6 Vector Geometry TEST',loader)

    def test_source_hashes_and_readback(self):
        report=json.loads(MANIFEST.read_text(encoding='utf-8'))
        self.assertEqual(report['installed_extension_id'],R6_ID)
        self.assertEqual(report['installed_version'],VERSION['full_version'])
        self.assertEqual(report['core_version'],VERSION['version'])
        self.assertEqual(report['host_acceptance'],'NOT_RUN')
        self.assertEqual(report['rbz_sha256'],hashlib.sha256(PACKAGE.read_bytes()).hexdigest())
        with zipfile.ZipFile(PACKAGE) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual(set(archive.namelist()),{item['installed'] for item in report['files']})
            for item in report['files']:
                content=archive.read(item['installed'])
                original=(ROOT/item['source']).read_bytes()
                self.assertEqual(item['source_sha256'],hashlib.sha256(original).hexdigest())
                self.assertEqual(item['installed_sha256'],hashlib.sha256(content).hexdigest())
        self.assertGreaterEqual(report['total_file_count'],20)

    def test_deterministic_build(self):
        original=hashlib.sha256(PACKAGE.read_bytes()).hexdigest()
        result=subprocess.run([sys.executable,str(ROOT/'tools/build_r6_test_rbz.py')],
                              capture_output=True,text=True,timeout=35)
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(original,hashlib.sha256(PACKAGE.read_bytes()).hexdigest())

if __name__=='__main__':
    unittest.main()
