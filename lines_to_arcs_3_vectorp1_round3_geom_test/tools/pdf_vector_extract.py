#!/usr/bin/env python3
"""LTA-011 P0, page-scoped stroked-PDF path extraction (not raster OCR).

Requires separately installed PyMuPDF. Does not bundle third-party binaries.
Page.get_drawings() emits already-transformed page coordinates in PDF points.
Unsupported stroked graphics fail closed: no partial conversion on errors.
"""
import argparse
import hashlib
import json
import math
import os
import sys
from pathlib import Path

MAX_PDF_BYTES = 40 * 1024 * 1024
MAX_PATHS = 500
MAX_ITEMS = 30000
MAX_SEGMENTS = 50000


def pair(point):
    xy = [float(point.x), float(point.y)] if hasattr(point, 'x') else [float(point[0]), float(point[1])]
    if len(xy) != 2 or not all(math.isfinite(x) and abs(x) < 1e9 for x in xy):
        raise ValueError('invalid vector coordinate')
    return xy


def eq(a, b, eps=1e-5):
    return math.dist(a, b) <= eps


def parse_drawing(index, drawing):
    typ = drawing.get('type')
    if typ not in ('s', 'fs'):
        return [], 'fill_only'
    if drawing.get('dashes') not in (None, '[] 0', '[] 0.0'):
        # Dash patterns can visually split a single PDF path into separate strokes.
        raise ValueError(f'drawing #{index}: dashed strokes require explicit treatment')
    if float(drawing.get('stroke_opacity', 1.0)) < 0.999:
        raise ValueError(f'drawing #{index}: translucent strokes require review')
    items = drawing.get('items', [])
    subpaths, current = [], []
    prev = None
    count = 0
    for item in items:
        kind = item[0]
        if kind == 'l':
            p, q = pair(item[1]), pair(item[2])
            if eq(p, q):
                raise ValueError(f'drawing #{index}: zero-length line')
            segs = [{'type':'line','p':[p,q]}]
        elif kind == 'c':
            cp = [pair(x) for x in item[1:5]]
            if len(cp) != 4 or eq(cp[0], cp[-1]) and all(eq(cp[0],c) for c in cp[1:-1]):
                raise ValueError(f'drawing #{index}: degenerate cubic')
            p, q = cp[0], cp[-1]
            segs = [{'type':'cubic','p':cp}]
        elif kind == 're':
            r = item[1]
            a, b, c, d = [float(r.x0), float(r.y0)], [float(r.x1), float(r.y0)], [float(r.x1), float(r.y1)], [float(r.x0), float(r.y1)]
            segs = [{'type':'line','p':[p,q]} for p,q in zip([a,b,c,d],[b,c,d,a])]
            p, q = a, a
        elif kind == 'qu':
            quad = item[1]
            poly = [pair(getattr(quad,k)) for k in ('ul','ur','lr','ll')]
            segs = [{'type':'line','p':[p,q]} for p,q in zip(poly,poly[1:]+poly[:1])]
            p, q = poly[0], poly[0]
        else:
            raise ValueError(f'drawing #{index}: unsupported stroked operation {kind!r}')
        if prev is not None and not eq(prev, p):
            if current: subpaths.append(current)
            current = []
        current.extend(segs)
        prev = q
        count += len(segs)
        if count > MAX_SEGMENTS: raise ValueError('too many vector segments on page')
    if current: subpaths.append(current)
    # Some vector producers express one visible LINE as A->B->A,
    # duplicating the exact same stroke. Collapse only this provably
    # geometrically identical immediate two-segment backtrack.
    for j, part in enumerate(subpaths):
        if (len(part)==2 and all(seg['type']=='line' for seg in part)
                and eq(part[0]['p'][0],part[1]['p'][1])
                and eq(part[0]['p'][1],part[1]['p'][0])):
            subpaths[j]=part[:1]
    if drawing.get('closePath'):
        if len(subpaths) != 1:
            raise ValueError(f'drawing #{index}: ambiguous closePath across multiple subpaths')
        part = subpaths[0]
        if not eq(part[-1]['p'][-1], part[0]['p'][0]):
            part.append({'type':'line','p':[part[-1]['p'][-1],part[0]['p'][0]]})
    output = []
    for j, segs in enumerate(subpaths):
        closed = eq(segs[0]['p'][0], segs[-1]['p'][-1])
        output.append({'source_path':index,'subpath':j,'closed':closed,'segments':segs,
          'color': [float(c) for c in drawing.get('color')] if drawing.get('color') is not None else None,
          'line_width_pt':float(drawing.get('width') or 0.0)})
    return output, None



def extractable_pdf_text_character_count(page):
    """Detect digital PDF text before geometry extraction; not OCR and not font reconstruction.

    Count visible and hidden text instructions, including searchable OCR layers.
    No original text or font names are saved to logs. A text-only crop may contain
    characters even if ordinary PDF 'words' extraction would return nothing.
    """
    try:
        document=page.get_text('rawdict')
    except Exception as exc:
        raise ValueError('LTA-012 PDF text preflight failed; geometry import refused') from exc
    count=0
    for block in document.get('blocks',[]):
        if block.get('type')!=0:
            continue
        for line in block.get('lines',[]):
            for span in line.get('spans',[]):
                count+=len(span.get('chars',[]))
                if not span.get('chars') and span.get('text'):
                    count+=len(span['text'])
    return count


def reject_pdf_text_before_import(page,page_num):
    count=extractable_pdf_text_character_count(page)
    if count>0:
        raise ValueError(
            f'LTA-012 editable text A mode pending: PDF page {page_num} has '
            f'{count} extractable text characters; refusing geometry-only import '
            '(no text may be silently omitted)'
        )
    return 0


def reject_cropped_pdf_page_before_import(page,page_num):
    """LTA-011 R6 fail-closed: get_drawings may include content beyond the visible crop.

    PyMuPDF drawing coordinates are in unrotated page space. In a cropped PDF,
    the returned stroke geometry can extend outside Page.rect and therefore be
    invisible to the user. No approximate clipping or hidden line truncation.
    """
    rect=page.cropbox
    media=page.mediabox
    coordinates=(rect.x0,rect.y0,rect.x1,rect.y1,media.x0,media.y0,media.x1,media.y1)
    if any(not math.isfinite(float(value)) for value in coordinates):
        raise ValueError(f'PDF page {page_num} invalid CropBox or MediaBox')
    if any(abs(float(a)-float(b))>1e-5 for a,b in zip(coordinates[:4],coordinates[4:])):
        raise ValueError(
            f'LTA-011 PDF page {page_num} has CropBox different from MediaBox; '
            'visible clipped boundaries cannot yet be reproduced safely. '
            'Geometry-only import refused before model mutation; export a '
            'normalized non-cropped vector PDF or use a future verified clipping mode.'
        )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('pdf')
    parser.add_argument('out_json')
    parser.add_argument('--page',type=int,default=1,help='1-indexed page')
    args = parser.parse_args()
    source = Path(args.pdf).resolve()
    target = Path(args.out_json).resolve()
    if not source.is_file() or source.suffix.lower() != '.pdf':
        raise ValueError('source must be an existing .pdf file')
    if source.stat().st_size > MAX_PDF_BYTES:
        raise ValueError('PDF exceeds 40 MB extraction safety limit')
    if args.page <= 0: raise ValueError('page must be >= 1')
    import fitz
    document = fitz.open(str(source))
    if document.needs_pass: raise ValueError('encrypted PDFs are not supported')
    if args.page > len(document): raise ValueError('page index outside PDF')
    page = document[args.page - 1]
    if page.rotation != 0:
        raise ValueError('rotated pages are not yet supported by LTA-011 P0; normalize PDF page rotation first')
    reject_cropped_pdf_page_before_import(page,args.page)
    reject_pdf_text_before_import(page,args.page)
    drawings = page.get_drawings()
    if len(drawings) > MAX_ITEMS: raise ValueError('too many PDF drawing paths')
    strokes = []
    fill_only = 0
    for index, draw in enumerate(drawings):
        partial, skip = parse_drawing(index,draw)
        if skip == 'fill_only': fill_only += 1
        strokes.extend(partial)
        if len(strokes) > MAX_PATHS: raise ValueError('too many stroked subpaths')
    if not strokes:
        raise ValueError('No stroked vector paths found: scanned/image-only or fill-only PDF cannot be directly vector-imported')
    data = {'schema':'lta-vector-paths-v1','source_filename':source.name,
       'pdf_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),
       'page':args.page,'page_count':len(document),'page_width_pt':float(page.rect.width),
       'page_height_pt':float(page.rect.height),'pdf_paths':len(drawings),
       'skipped_fill_only_paths':fill_only,'strokes':strokes,
       'unit_note':'page-local PDF coordinates in points, +Y downward; actual drawing scale unverified'}
    if not all(math.isfinite(data[k]) and data[k] > 0 for k in ('page_width_pt','page_height_pt')):
        raise ValueError('invalid page dimensions')
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name+'.tmp')
    temp.write_text(json.dumps(data,ensure_ascii=False,separators=(',',':')),encoding='utf-8')
    os.replace(temp,target)
    print(json.dumps({'strokes':len(strokes),'page':args.page,'fill_only_skipped':fill_only}))

if __name__=='__main__':
    try: main()
    except Exception as exc:
        print(f'LTA PDF vector extraction rejected: {type(exc).__name__}: {exc}',file=sys.stderr)
        sys.exit(2)
