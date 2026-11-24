"""R8 beta.12 TEST RBZ must be independent, source-identical and reproducible."""
import hashlib
import json
import subprocess
import sys
import unittest
import zipfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
VERSION=json.loads((ROOT/'VERSION.json').read_text(encoding='utf-8'))
PACKAGE=ROOT/'dist'/('Lines_To_Arcs_'+VERSION['version']+'_R83_TEST.rbz')
MANIFEST=Path(str(PACKAGE)+'.manifest.json')
SOURCE='lines_to_arcs_3_vectorp1_round3_geom_test'
OLD=['lines_to_arcs_3_r4_geomscale_test',
     'lines_to_arcs_3_r5_precision_test',
     'lines_to_arcs_3_r6_vectorgate_test',
     'lines_to_arcs_3_r7_hostgate_test',
     'lines_to_arcs_3_r8_topology_test',
     'lines_to_arcs_3_r82_junctions_test']
ID='lines_to_arcs_3_r83_nativejunction_test'

class R7PackageTest(unittest.TestCase):
    def test_strict_install_identity_not_previous_version(self):
        self.assertEqual('3.0.0-beta.12-r8-test.3',VERSION['full_version'])
        self.assertEqual(ID,VERSION['extension_id'])
        with zipfile.ZipFile(PACKAGE) as z:
            names=z.namelist()
            self.assertIn(ID+'.rb',names)
            self.assertIn(ID+'/loader.rb',names)
            self.assertIn(ID+'/lib/lines_to_arcs3/precision_certificate.rb',names)
            self.assertIn(ID+'/lib/lines_to_arcs3/topology_review.rb',names)
            self.assertIn(ID+'/lib/lines_to_arcs3/topology_review_session.rb',names)
            self.assertIn(ID+'/lib/lines_to_arcs3/junction_decisions.rb',names)
            self.assertIn(ID+'/lib/lines_to_arcs3/r83_native_topology.rb',names)
            for previous in [SOURCE]+OLD:
                self.assertNotIn(previous+'.rb',names)
                self.assertFalse(any(name.startswith(previous+'/') for name in names))
            entry=z.read(ID+'.rb').decode('utf-8')
            self.assertIn(VERSION['full_version'],entry)
            self.assertIn(ID+'/loader',entry)
            self.assertIn('Lines To Arcs 3.0 R8.3 Native Junction TEST',entry)
            loader=z.read(ID+'/loader.rb').decode('utf-8')
            self.assertIn('Lines To Arcs 3 R8.3 Native Junction TEST',loader)

    def test_all_runtime_files_match_sha256_and_manifest(self):
        manifest=json.loads(MANIFEST.read_text(encoding='utf-8'))
        self.assertEqual(ID,manifest['installed_extension_id'])
        self.assertEqual(VERSION['full_version'],manifest['installed_version'])
        self.assertEqual('NOT_RUN',manifest['host_acceptance'])
        self.assertEqual('NOT_RUN',manifest['release_gates']['windows_sketchup_2026'])
        self.assertEqual(hashlib.sha256(PACKAGE.read_bytes()).hexdigest(),manifest['rbz_sha256'])
        with zipfile.ZipFile(PACKAGE) as z:
            self.assertIsNone(z.testzip())
            self.assertEqual(set(z.namelist()),{f['installed'] for f in manifest['files']})
            for item in manifest['files']:
                self.assertEqual(item['source_sha256'],hashlib.sha256((ROOT/item['source']).read_bytes()).hexdigest())
                self.assertEqual(item['installed_sha256'],hashlib.sha256(z.read(item['installed'])).hexdigest())
        self.assertGreaterEqual(manifest['total_file_count'],20)

    def test_second_build_has_identical_hash(self):
        before=hashlib.sha256(PACKAGE.read_bytes()).hexdigest()
        result=subprocess.run([sys.executable,str(ROOT/'tools/build_r83_test_rbz.py')],
                              capture_output=True,text=True,timeout=45)
        self.assertEqual(0,result.returncode,result.stderr)
        self.assertEqual(before,hashlib.sha256(PACKAGE.read_bytes()).hexdigest())

if __name__=='__main__':
    unittest.main()
