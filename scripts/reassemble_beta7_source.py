#!/usr/bin/env python3
"""Reassemble original beta.7 source ZIP from lossless repository chunks.

Does not modify source chunks; refuses to overwrite output.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--manifest', default='immutable_baselines/source_zip_parts.json')
    p.add_argument('--out', default='Lines_To_Arcs_3.0.0-beta.7_Source.zip')
    a = p.parse_args()
    manifest_path = Path(a.manifest).resolve()
    data = json.loads(manifest_path.read_text(encoding='utf-8'))
    dest = Path(a.out).resolve()
    if dest.exists():
        p.error('Output already exists: ' + str(dest))
    total = 0
    hasher = hashlib.sha256()
    # Read only named pieces relative to immutable_baselines.
    chunks = []
    for item in data['parts']:
        src = manifest_path.parent / item['name']
        if not src.is_file():
            p.error('Missing chunk: ' + str(src))
        b = src.read_bytes()
        if len(b) != item['bytes'] or hashlib.sha256(b).hexdigest() != item['sha256']:
            p.error('Chunk mismatch: ' + str(src))
        chunks.append(b)
        hasher.update(b)
        total += len(b)
    if total != data['bytes'] or hasher.hexdigest() != data['sha256']:
        p.error('Full archive SHA-256 mismatch; output not written')
    dest.write_bytes(b''.join(chunks))
    print(f'Reassembled {dest.name} ({total} bytes); sha256={hasher.hexdigest()}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
