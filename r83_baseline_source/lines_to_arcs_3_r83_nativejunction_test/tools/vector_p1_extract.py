#!/usr/bin/env python3
"""LTA-011 P1 vector importer: PDF, SVG, DXF -> v1 common path JSON.

No raster fallback. Reject ambiguous, unsupported visible drawing primitives, external SVG
references and nonplanar DXF instead of silently omitting geometry. Coordinates are
source-local +Y down; physical scaling always requires explicit user calibration.
Dependencies: stdlib for SVG, PyMuPDF for PDF, ezdxf for DXF (not bundled).
"""
import argparse
import hashlib
import json
import math
import re
import sys
from pathlib import Path
import xml.etree.ElementTree as ET

MAX_SOURCE_BYTES=40*1024*1024
MAX_STROKES=500
MAX_SEGMENTS=50000
MAX_PAGES=20
MAX_SVG_DEPTH=35
MAX_TOKENS=120000
EPS=1e-8
NUM=r'[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?'
TOKEN_RE=re.compile(r'[AaCcHhLlMmQqSsTtVvZz]|'+NUM)
SVG_NS='{http://www.w3.org/2000/svg}'
INK_LABEL='{http://www.inkscape.org/namespaces/inkscape}label'


def finite(value,where='number'):
    x=float(value)
    if not math.isfinite(x) or abs(x)>1e9: raise ValueError(f'{where}: invalid number')
    return x

def pt(p):return [finite(p[0]),finite(p[1])]
def dist(a,b):return math.hypot(a[0]-b[0],a[1]-b[1])
def line(a,b):
    if dist(a,b)<=EPS:raise ValueError('zero length vector segment')
    return {'type':'line','p':[pt(a),pt(b)]}
def cubic(a,b,c,d):return {'type':'cubic','p':[pt(a),pt(b),pt(c),pt(d)]}
def add(p,q):return [p[0]+q[0],p[1]+q[1]]
def sub(p,q):return [p[0]-q[0],p[1]-q[1]]
def mul(p,t):return [p[0]*t,p[1]*t]
def matrix_mul(a,b):
    # Transform represented as a,b,c,d,e,f, applying to column [x,y,1]
    aa,ab,ac,ad,ae,af=a; ba,bb,bc,bd,be,bf=b
    return (aa*ba+ac*bb,ab*ba+ad*bb,aa*bc+ac*bd,ab*bc+ad*bd,aa*be+ac*bf+ae,ab*be+ad*bf+af)
def transform(m,p):
    x,y=p;return [m[0]*x+m[2]*y+m[4],m[1]*x+m[3]*y+m[5]]
IDENTITY=(1.,0.,0.,1.,0.,0.)

def svg_transform(txt):
    total=IDENTITY;pos=0
    for match in re.finditer(r'([A-Za-z]+)\s*\(([^()]*)\)',txt or ''):
        if re.sub(r'[\s,]+','',(txt or '')[pos:match.start()]):raise ValueError('invalid SVG transform')
        pos=match.end();op=match.group(1)
        raw=match.group(2)
        nums=[finite(x) for x in re.findall(NUM,raw)]
        if re.sub(NUM,'',raw).strip(' ,\n\r\t'):raise ValueError('invalid transform arguments')
        if op=='matrix' and len(nums)==6:m=tuple(nums)
        elif op=='translate' and len(nums) in (1,2):m=(1,0,0,1,nums[0],nums[1] if len(nums)==2 else 0)
        elif op=='scale' and len(nums) in (1,2):m=(nums[0],0,0,nums[1] if len(nums)==2 else nums[0],0,0)
        elif op=='rotate' and len(nums) in (1,3):
            ang=math.radians(nums[0]);c,s=math.cos(ang),math.sin(ang)
            m=(c,s,-s,c,0,0)
            if len(nums)==3:
                x,y=nums[1:];m=matrix_mul(matrix_mul((1,0,0,1,x,y),m),(1,0,0,1,-x,-y))
        elif op=='skewX' and len(nums)==1:m=(1,0,math.tan(math.radians(nums[0])),1,0,0)
        elif op=='skewY' and len(nums)==1:m=(1,math.tan(math.radians(nums[0])),0,1,0,0)
        else:raise ValueError(f'unsupported SVG transform {op}')
        total=matrix_mul(total,m)
    if re.sub(r'[\s,]+','',(txt or '')[pos:]):raise ValueError('invalid tail SVG transform')
    return total

def svg_color(value):
    if value is None:return None
    v=value.strip().lower()
    if v in ('none','transparent'):return None
    names={'black':'#000000','white':'#ffffff','red':'#ff0000','green':'#008000','blue':'#0000ff','gray':'#808080','grey':'#808080','yellow':'#ffff00'}
    v=names.get(v,v)
    if re.fullmatch(r'#[0-9a-f]{3}',v):return '#'+''.join(c*2 for c in v[1:])
    if re.fullmatch(r'#[0-9a-f]{6}',v):return v
    m=re.fullmatch(r'rgb\(\s*(\d{1,3})\s*[, ]\s*(\d{1,3})\s*[, ]\s*(\d{1,3})\s*\)',v)
    if m:
        vals=[int(x) for x in m.groups()]
        if any(x>255 for x in vals):raise ValueError('RGB component out of range')
        return '#'+''.join(f'{x:02x}' for x in vals)
    raise ValueError(f'unsupported SVG stroke color {value!r}')

def ellipse_arc(p0,p1,rx,ry,phi,large,sweep):
    # W3C SVG endpoint-to-center conversion in the original local coordinate system.
    if dist(p0,p1)<EPS:raise ValueError('SVG arc with identical endpoints is ambiguous')
    rx,ry=abs(finite(rx)),abs(finite(ry))
    if rx<EPS or ry<EPS:return line(p0,p1)
    if int(large) not in (0,1) or int(sweep) not in (0,1):raise ValueError('invalid SVG arc flags')
    ph=math.radians(phi);co,si=math.cos(ph),math.sin(ph)
    dx=(p0[0]-p1[0])/2;dy=(p0[1]-p1[1])/2
    xp=co*dx+si*dy;yp=-si*dx+co*dy
    rat=(xp/rx)**2+(yp/ry)**2
    if rat>1:
        fac=math.sqrt(rat);rx*=fac;ry*=fac
    numerator=max(0.,(rx*ry)**2-(rx*yp)**2-(ry*xp)**2)
    denominator=(rx*yp)**2+(ry*xp)**2
    if denominator<=EPS:raise ValueError('degenerate SVG elliptical arc')
    coeff=math.sqrt(numerator/denominator) * (-1 if int(large)==int(sweep) else 1)
    cxp=coeff*(rx*yp/ry);cyp=coeff*(-ry*xp/rx)
    mid=[(p0[0]+p1[0])/2,(p0[1]+p1[1])/2]
    cx=co*cxp-si*cyp+mid[0];cy=si*cxp+co*cyp+mid[1]
    def angle(v):return math.atan2(v[1],v[0])
    u=[(xp-cxp)/rx,(yp-cyp)/ry];v=[(-xp-cxp)/rx,(-yp-cyp)/ry]
    start=angle(u);delta=math.atan2(u[0]*v[1]-u[1]*v[0],u[0]*v[0]+u[1]*v[1])
    if not sweep and delta>0:delta-=2*math.pi
    if sweep and delta<0:delta+=2*math.pi
    if abs(delta)<1e-12:raise ValueError('zero sweep SVG arc')
    return {'type':'elliptical_arc','center':pt([cx,cy]),'rx':rx,'ry':ry,'rotation_rad':ph,
            'start_rad':start,'sweep_rad':delta,'p':[pt(p0),pt(p1)]}

def tokenize_path(d):
    tok=[];cursor=0
    for match in TOKEN_RE.finditer(d):
        if d[cursor:match.start()].strip(' ,\r\n\t'):raise ValueError('unsupported SVG path syntax')
        tok.append(match.group());cursor=match.end()
        if len(tok)>MAX_TOKENS:raise ValueError('SVG path token safety cap')
    if d[cursor:].strip(' ,\r\n\t'):raise ValueError('malformed SVG path')
    return tok

def parse_svg_path(d):
    toks=tokenize_path(d)
    if not toks:return []
    parts=[];segments=[];pos=[0.,0.];initial=None;command=None;i=0;last_c=None;last_q=None
    argc={'M':2,'L':2,'H':1,'V':1,'C':6,'S':4,'Q':4,'T':2,'A':7,'Z':0}
    def flush():
        nonlocal segments
        if segments:parts.append(segments);segments=[]
    def read(n):
        nonlocal i
        if i+n>len(toks) or any(re.fullmatch(NUM,t) is None for t in toks[i:i+n]):
            raise ValueError('missing SVG path numeric arguments')
        result=[finite(x) for x in toks[i:i+n]];i+=n;return result
    while i<len(toks):
        if toks[i].isalpha():
            command=toks[i];i+=1
            if command.upper() not in argc:raise ValueError('unsupported SVG path operation')
        elif command is None:raise ValueError('SVG path must start with command')
        kind=command.upper();rel=command.islower()
        if kind=='Z':
            if initial is None:raise ValueError('SVG Z without M')
            if dist(pos,initial)>EPS:segments.append(line(pos,initial))
            pos=initial[:];flush();initial=None;command=None;last_c=last_q=None
            continue
        v=read(argc[kind]);p0=pos[:]
        def dest(x,y):return [x+p0[0],y+p0[1]] if rel else [x,y]
        if kind=='M':
            flush();pos=dest(*v);initial=pos[:];command='l' if rel else 'L';last_c=last_q=None;continue
        if initial is None:raise ValueError('SVG path without move-to')
        if kind=='L':pos=dest(*v);segments.append(line(p0,pos));last_c=last_q=None
        elif kind=='H':pos=[p0[0]+v[0] if rel else v[0],p0[1]];segments.append(line(p0,pos));last_c=last_q=None
        elif kind=='V':pos=[p0[0],p0[1]+v[0] if rel else v[0]];segments.append(line(p0,pos));last_c=last_q=None
        elif kind=='C':
            c1,c2,pos=dest(*v[:2]),dest(*v[2:4]),dest(*v[4:6]);segments.append(cubic(p0,c1,c2,pos));last_c=c2;last_q=None
        elif kind=='S':
            c1=sub(mul(p0,2),last_c) if last_c else p0[:]
            c2,pos=dest(*v[:2]),dest(*v[2:4]);segments.append(cubic(p0,c1,c2,pos));last_c=c2;last_q=None
        elif kind=='Q':
            q,pos=dest(*v[:2]),dest(*v[2:4]);segments.append(cubic(p0,add(p0,mul(sub(q,p0),2/3)),add(pos,mul(sub(q,pos),2/3)),pos));last_q=q;last_c=None
        elif kind=='T':
            q=sub(mul(p0,2),last_q) if last_q else p0[:]
            pos=dest(*v);segments.append(cubic(p0,add(p0,mul(sub(q,p0),2/3)),add(pos,mul(sub(q,pos),2/3)),pos));last_q=q;last_c=None
        elif kind=='A':
            pos=dest(*v[5:]);segments.append(ellipse_arc(p0,pos,v[0],v[1],v[2],v[3],v[4]));last_q=last_c=None
    flush()
    return parts

def parse_length(value):
    m=re.fullmatch(r'\s*('+NUM+r')\s*(mm|cm|in|pt|px)?\s*',str(value))
    if not m:raise ValueError('unsupported SVG page dimension (percentage etc.)')
    x=finite(m.group(1));units=m.group(2) or 'px'
    if x<=0:raise ValueError('nonpositive SVG page dimension')
    return x*{'mm':1,'cm':10,'in':25.4,'pt':25.4/72,'px':25.4/96}[units]

def svg_extract(source):
    if b'<!DOCTYPE' in source.read_bytes()[:200000].upper() or b'<!ENTITY' in source.read_bytes()[:200000].upper():
        raise ValueError('SVG doctype or entity declarations are not allowed')
    root=ET.parse(source).getroot()
    if root.tag!=SVG_NS+'svg':raise ValueError('not an SVG root')
    view=root.get('viewBox')
    if view:
        dims=[finite(v) for v in re.findall(NUM,view)]
        if len(dims)!=4 or dims[2]<=0 or dims[3]<=0:raise ValueError('invalid SVG viewBox')
        ox,oy,w,h=dims
    else:
        # SVG without viewBox uses CSS px as its user-coordinate system,
        # even when width/height are specified in mm, cm, pt or inches.
        # 96 CSS pixels/inch according to SVG sizing rules.
        ox=oy=0.
        if not root.get('width') or not root.get('height'):
            raise ValueError('SVG needs viewBox or explicit dimensions')
        mm_per_css_px=25.4/96.0
        w=parse_length(root.get('width'))/mm_per_css_px
        h=parse_length(root.get('height'))/mm_per_css_px
        if w<=0 or h<=0:raise ValueError('invalid SVG dimensions')
    default_mm=None
    if root.get('width') and root.get('height'):
        try:
            widthmm=parse_length(root.get('width'));heightmm=parse_length(root.get('height'))
            if abs(widthmm/w-heightmm/h)>1e-6:raise ValueError('SVG physical x/y scale differs; explicit correction required')
            default_mm=widthmm
        except ValueError: raise
    shapes=[];source_index=0;skipped=0
    def walk(node,matrix,inherited,layer,depth,group_opacity=1.0):
        nonlocal source_index,skipped
        if depth>MAX_SVG_DEPTH:raise ValueError('SVG nesting limit exceeded')
        tag=node.tag.split('}')[-1]
        if node.get('class') is not None:raise ValueError('SVG CSS class styling unsupported; convert to inline stroke styles')
        if tag=='style' and (node.text or '').strip():raise ValueError('SVG stylesheet styling unsupported; convert to inline stroke styles')
        # Clipping and masks alter what is actually visible. Ignoring them would
        # import invisible geometry or extend lines beyond their displayed ends.
        # Walk checks every node, including groups, before child shapes are read.
        if any(node.get(k) not in (None,'none','') for k in ('clip-path','mask','filter')):
            raise ValueError('SVG clipping/masking/filter requires manual review')
        if node.get('style'):
            for declaration in node.get('style').split(';'):
                if ':' in declaration:
                    prop,value=(v.strip().lower() for v in declaration.split(':',1))
                    if prop in ('clip-path','mask','filter') and value not in ('none',''):
                        raise ValueError('SVG CSS clipping/masking/filter requires manual review')
        if tag in ('defs','clipPath','mask','marker','symbol','pattern','linearGradient','radialGradient','metadata','title','desc','style'):
            return
        if tag in ('image','text','use','foreignObject','filter','switch'):
            raise ValueError(f'unsupported SVG drawable <{tag}> requires manual review')
        style=inherited.copy()
        # CSS display is not inherited: a display:none ancestor is pruned
        # before visiting children. visibility *is* inherited and can be
        # explicitly reset by a descendant to visible.
        # Opacity applies per group/element and cannot be reset by a child.
        style.pop('opacity',None)
        style.pop('display',None)
        # SVG presentation attributes have lower priority than inline style.
        for key in ('stroke','stroke-opacity','opacity','stroke-width','stroke-dasharray','display','visibility','fill'):
            if node.get(key) is not None:style[key]=node.get(key)
        if node.get('style'):
            for item in node.get('style').split(';'):
                if ':' in item:
                    k,v=item.split(':',1)
                    k=k.strip().lower();v=v.strip()
                    if k in ('stroke','stroke-opacity','opacity','stroke-width','stroke-dasharray','display','visibility','fill'):
                        style[k]=v
        if style.get('display','').strip().lower()=='none':return
        local_opacity=finite(style.get('opacity','1'),'SVG element opacity')
        if not 0<=local_opacity<=1:raise ValueError('invalid SVG opacity')
        combined_opacity=group_opacity*local_opacity
        matrix=matrix_mul(matrix,svg_transform(node.get('transform','')))
        if tag=='g' and (node.get('{http://www.inkscape.org/namespaces/inkscape}groupmode')=='layer' or node.get('data-layer')):
            layer=node.get(INK_LABEL) or node.get('data-layer') or node.get('id') or layer
        if tag=='svg' and node is not root:raise ValueError('nested SVG viewports not yet supported')
        if tag in ('svg','g','a'):
            for child in node:walk(child,matrix,style,layer,depth+1,combined_opacity)
            return
        parts=[]
        if tag=='path':parts=parse_svg_path(node.get('d',''))
        elif tag=='line':
            parts=[[line([finite(node.get('x1','0')),finite(node.get('y1','0'))],
                         [finite(node.get('x2','0')),finite(node.get('y2','0'))])]]
        elif tag in ('polyline','polygon'):
            raw=node.get('points','');nums=[finite(v) for v in re.findall(NUM,raw)]
            if re.sub(NUM,'',raw).strip(' ,\r\n\t') or len(nums)%2:raise ValueError('invalid SVG polyline points')
            pp=[nums[i:i+2] for i in range(0,len(nums),2)]
            if tag=='polygon' and pp and dist(pp[0],pp[-1])>EPS:pp.append(pp[0])
            if len(pp)>1:parts=[[line(a,b) for a,b in zip(pp,pp[1:])]]
        elif tag=='rect':
            if node.get('rx') or node.get('ry'):raise ValueError('SVG rounded rectangle needs explicit path flattening')
            x,y,wi,he=[finite(node.get(k,'0')) for k in ('x','y','width','height')]
            if wi<=0 or he<=0:raise ValueError('invalid SVG rectangle')
            pp=[[x,y],[x+wi,y],[x+wi,y+he],[x,y+he],[x,y]]
            parts=[[line(a,b) for a,b in zip(pp,pp[1:])]]
        elif tag in ('circle','ellipse'):
            cx,cy=[finite(node.get(k,'0')) for k in ('cx','cy')]
            rx=finite(node.get('r','0')) if tag=='circle' else finite(node.get('rx','0'))
            ry=rx if tag=='circle' else finite(node.get('ry','0'))
            if rx<=0 or ry<=0:raise ValueError('invalid SVG circle/ellipse')
            parts=[[{'type':'elliptical_arc','center':[cx,cy],'rx':rx,'ry':ry,'rotation_rad':0.,
                      'start_rad':i*math.pi/2,'sweep_rad':math.pi/2,'p':[[cx+rx*math.cos(i*math.pi/2),cy+ry*math.sin(i*math.pi/2)],
                    [cx+rx*math.cos((i+1)*math.pi/2),cy+ry*math.sin((i+1)*math.pi/2)]]}
                    for i in range(4)]]
        else:raise ValueError(f'unsupported SVG drawing tag <{tag}>')
        if not parts:return
        # Hidden shapes are not drawable, but hidden groups must still be
        # traversed: a child may override inherited visibility.
        if style.get('visibility','visible').strip().lower() in ('hidden','collapse'):
            return
        stroke=style.get('stroke','none')
        if stroke in ('none','transparent'):
            skipped+=sum(len(p) for p in parts)
            return
        if style.get('stroke-dasharray','none') not in ('none',''):
            raise ValueError('dashed SVG strokes require review')
        stroke_opacity=finite(style.get('stroke-opacity','1'),'SVG stroke opacity')
        if not 0<=stroke_opacity<=1:raise ValueError('invalid SVG stroke opacity')
        if combined_opacity*stroke_opacity<.999:
            raise ValueError('translucent SVG stroke requires review')
        stroke_width=style.get('stroke-width','1')
        width_match=re.fullmatch(r'\s*('+NUM+r')\s*(px|pt|mm|cm|in)?\s*',str(stroke_width))
        if not width_match:raise ValueError('unsupported SVG stroke-width requires review')
        if finite(width_match.group(1),'SVG stroke-width')<=0:
            raise ValueError('invisible SVG stroke-width zero or negative')
        color=svg_color(stroke)
        if color is None:raise ValueError('invalid SVG stroke')
        for subpath,segments in enumerate(parts):
            transformed=[]
            for seg in segments:
                if seg['type']=='elliptical_arc':
                    # Non-uniform affine transformations can turn circles into rotated ellipses;
                    # transform arcs to cubic approximation only when matrix is rigid + uniform.
                    a,b,c,d,e,f=matrix
                    norm1=math.hypot(a,b);norm2=math.hypot(c,d)
                    if norm1<=EPS or abs(norm1-norm2)>1e-7 or abs(a*c+b*d)>1e-7:
                        raise ValueError('non-uniform SVG ellipse transform requires geometry review')
                    result=seg.copy();result['center']=pt(transform(matrix,seg['center']))
                    result['rx']=seg['rx']*norm1;result['ry']=seg['ry']*norm1
                    # A reflection reverses the ellipse parameter direction.  The
                    # transformed local x-axis fixes the output ellipse rotation;
                    # simply adding the matrix angle is WRONG for reflections.
                    theta=seg['rotation_rad']
                    ux=math.cos(theta);uy=math.sin(theta)
                    result['rotation_rad']=math.atan2(b*ux+d*uy,a*ux+c*uy)
                    if a*d-b*c<0:
                        result['start_rad']=-seg['start_rad'];result['sweep_rad']=-seg['sweep_rad']
                    result['p']=[pt(transform(matrix,p)) for p in seg['p']]
                    transformed.append(result)
                else:
                    result=dict(seg);result['p']=[pt(transform(matrix,p)) for p in seg['p']]
                    if result['type']=='line' and dist(*result['p'])<=EPS:
                        raise ValueError('SVG affine transform collapsed a visible line segment')
                    if result['type']=='cubic':
                        # A cubic may form a real closed loop with p0 == p3.
                        # Reject only if ALL four transformed controls collapse.
                        span=max(dist(p,q) for p in result['p'] for q in result['p'])
                        if span<=EPS:
                            raise ValueError('SVG affine transform collapsed a visible cubic segment')
                    transformed.append(result)
            if not transformed:continue
            # Shift SVG viewbox top-left to (0,0), preserving distances and orientation.
            for seg in transformed:
                seg['p']=[[p[0]-ox,p[1]-oy] for p in seg['p']]
                if 'center' in seg:seg['center']=[seg['center'][0]-ox,seg['center'][1]-oy]
            closed=dist(transformed[0]['p'][0],transformed[-1]['p'][-1])<1e-5
            shapes.append({'source_path':source_index,'subpath':subpath,'closed':closed,'segments':transformed,
                           'layer':str(layer),'color_hex':color,'source_kind':'svg'})
        source_index+=1
    walk(root,IDENTITY,{},'default',0)
    return {'width':w,'height':h,'strokes':shapes,'skipped_fill_only_paths':skipped,
            'suggested_page_width_mm':default_mm,'source_format':'svg','selected_pages':[1]}

def dxf_extract(source):
    import ezdxf
    d=ezdxf.readfile(str(source))
    msp=d.modelspace();entities=list(msp)
    if len(entities)>MAX_SEGMENTS:raise ValueError('DXF entity safety cap')
    unit=d.header.get('$INSUNITS',0)
    factor={1:25.4,2:304.8,4:1.,5:10.,6:1000.,14:100.,0:None}.get(unit)
    strokes=[];bounds=[];ignored_non_curve={}
    def xy(v):
        if abs(float(v[2]))>1e-8:raise ValueError('nonplanar DXF entity: flatten explicitly in CAD first')
        return [finite(v[0]),finite(v[1])]
    def loop(parts,layer,color,index,source_handle,source_entity_type):
        if not parts:return
        strokes.append({'source_path':index,'source_handle':source_handle,
                        'source_entity_type':source_entity_type,'subpath':0,
                        'closed':dist(parts[0]['p'][0],parts[-1]['p'][-1])<1e-5,
                        'segments':parts,'layer':layer,'color_hex':color,'source_kind':'dxf'})
        for seg in parts:
            bounds.extend(seg['p'])
            if 'center' in seg:
                # Include the true on-arc extrema, not only the center/endpoints.
                # Without this, a 45..135 degree ARC at R10 is normalized to
                # ymax=7.07 even though the geometry reaches y=10.
                center=seg['center'];rx=seg['rx'];ry=seg['ry']
                start=seg['start_rad'];sweep=seg['sweep_rad']
                for k in range(4):
                    theta=k*math.pi/2
                    progress=((theta-start)%(2*math.pi) if sweep>=0
                              else (start-theta)%(2*math.pi))
                    if progress<=abs(sweep)+1e-10:
                        bounds.append([center[0]+rx*math.cos(theta),center[1]+ry*math.sin(theta)])
    def c_hex(ent):
        if ent.dxf.hasattr('true_color'):
            n=int(ent.dxf.true_color);return '#'+format(n&0xffffff,'06x')
        try:
            from ezdxf.colors import DXF_DEFAULT_COLORS
            idx=int(ent.dxf.get('color',256))
            if idx==256:idx=int(d.layers.get(ent.dxf.layer).dxf.get('color',7))
            if idx<1 or idx>=len(DXF_DEFAULT_COLORS):return '#000000'
            return '#'+format(DXF_DEFAULT_COLORS[abs(idx)]&0xffffff,'06x')
        except Exception:return '#000000'
    hidden_counts={'off_or_frozen_layer':0,'invisible_entity':0}
    for index,ent in enumerate(entities):
        kind=ent.dxftype();layer=ent.dxf.get('layer','0')
        try:
            layer_record=d.layers.get(layer)
        except Exception as exc:
            raise ValueError(f'DXF entity references missing layer {layer!r}') from exc
        # Use a single visibility rule for both output and geometric bounds.
        # Negative layer ACI = off; flag bit 1 = frozen. Entity invisible
        # (DXF 60) and negative entity ACI are also non-drawable.
        layer_aci=int(layer_record.dxf.get('color',7))
        layer_flags=int(layer_record.dxf.get('flags',0))
        if layer_aci<0 or (layer_flags&1):
            hidden_counts['off_or_frozen_layer']+=1
            continue
        if int(ent.dxf.get('invisible',0))!=0 or int(ent.dxf.get('color',256))<0:
            hidden_counts['invisible_entity']+=1
            continue
        color=c_hex(ent)
        if kind=='LINE':parts=[line(xy(ent.dxf.start),xy(ent.dxf.end))]
        elif kind in ('ARC','CIRCLE'):
            if tuple(round(float(v),9) for v in ent.dxf.extrusion)!=(0.,0.,1.):raise ValueError('DXF non-WCS arc normal unsupported')
            center=xy(ent.dxf.center);r=finite(ent.dxf.radius)
            if r<=0:raise ValueError('invalid DXF radius')
            start=math.radians(float(ent.dxf.start_angle)) if kind=='ARC' else 0.
            sweep=math.radians((float(ent.dxf.end_angle)-float(ent.dxf.start_angle))%360) if kind=='ARC' else 2*math.pi
            if sweep<EPS:raise ValueError('zero-sweep DXF ARC')
            parts=[];n=max(1,int(math.ceil(sweep/(math.pi/2))))
            for j in range(n):
                a=start+j*sweep/n;b=start+(j+1)*sweep/n
                parts.append({'type':'elliptical_arc','center':center,'rx':r,'ry':r,'rotation_rad':0.,
                              'start_rad':a,'sweep_rad':b-a,
                              'p':[[center[0]+r*math.cos(a),center[1]+r*math.sin(a)],
                                   [center[0]+r*math.cos(b),center[1]+r*math.sin(b)]]})
        elif kind=='LWPOLYLINE':
            if abs(float(ent.dxf.get('elevation',0)))>1e-8 or tuple(round(float(v),9) for v in ent.dxf.extrusion)!=(0.,0.,1.):
                raise ValueError('LWPOLYLINE nonplanar OCS unsupported')
            vertices=list(ent.get_points('xyb'))
            if len(vertices)<2:raise ValueError('DXF polyline has fewer than 2 vertices')
            parts=[];pairs=[(k,(k+1)%len(vertices)) for k in range(len(vertices) if ent.closed else len(vertices)-1)]
            for i,j in pairs:
                x,y,bulge=vertices[i];xx,yy,_=vertices[j];a=[x,y];b=[xx,yy]
                if abs(bulge)<1e-12:
                    part=line(a,b);part['source_vertex_index']=i;part['source_bulge']=0.0
                    parts.append(part);continue
                # Signed bulge, derive exact center and sweep via finite chord geometry.
                chord=dist(a,b);bb=float(bulge);radius=chord*(1+bb*bb)/(4*abs(bb))
                mid=mul(add(a,b),.5);n=[-(b[1]-a[1])/chord,(b[0]-a[0])/chord]
                center=add(mid,mul(n,chord*(1-bb*bb)/(4*bb)))
                start=math.atan2(a[1]-center[1],a[0]-center[0]);delta=4*math.atan(bb)
                part={'type':'elliptical_arc','center':center,'rx':radius,'ry':radius,'rotation_rad':0.,
                      'start_rad':start,'sweep_rad':delta,'p':[a,b]}
                part['source_bulge']=bb;part['source_vertex_index']=i
                parts.append(part)
        elif kind in ('TEXT','MTEXT','DIMENSION'):
            raise ValueError(
                f'LTA-012 editable text A mode pending: visible DXF {kind} '
                f'on layer {layer} (entity index {index}); refusing geometry-only import '
                '(no text may be silently omitted)'
            )
        elif kind=='POINT':
            ignored_non_curve[kind]=ignored_non_curve.get(kind,0)+1
            continue
        else:
            raise ValueError(f'unsupported DXF entity {kind} on layer {layer}')
        source_handle=str(ent.dxf.get('handle',''))
        for part_index,part in enumerate(parts):
            part['source_entity_handle']=source_handle
            part['source_entity_type']=kind
            part['source_entity_segment_index']=part_index
            source_geometry={'source_segment_type':part.get('type'),
                             'p':[list(point) for point in part.get('p',[])]}
            for key in ('center','rx','ry','rotation_rad','start_rad','sweep_rad',
                        'source_bulge','source_vertex_index'):
                if key in part:
                    value=part[key]
                    source_geometry[key]=list(value) if isinstance(value,(list,tuple)) else value
            part['source_geometry']=source_geometry
            if part.get('type')=='elliptical_arc':
                rx=float(part.get('rx',0.0));ry=float(part.get('ry',0.0))
                if rx>0.0 and ry>0.0 and abs(rx-ry)<=max(1.0e-10,max(rx,ry)*1.0e-10):
                    part['type']='circular_arc'
                    source_geometry['semantic_type']='circular_arc'
        loop(parts,layer,color,index,source_handle,kind)
    if not strokes:raise ValueError('DXF has no supported geometric vector paths')
    xmin=min(p[0] for p in bounds);xmax=max(p[0] for p in bounds)
    ymin=min(p[1] for p in bounds);ymax=max(p[1] for p in bounds)
    w=max(xmax-xmin,1.);h=max(ymax-ymin,1.)
    # DXF WCS is y-up, canonical vector payload coordinates are y-down.
    for shape in strokes:
        for seg in shape['segments']:
            seg['p']=[[p[0]-xmin,ymax-p[1]] for p in seg['p']]
            if 'center' in seg:
                seg['center']=[seg['center'][0]-xmin,ymax-seg['center'][1]]
                seg['rotation_rad']=-seg['rotation_rad'];seg['start_rad']=-seg['start_rad'];seg['sweep_rad']=-seg['sweep_rad']
    return {'width':w,'height':h,'strokes':strokes,'source_format':'dxf',
            'suggested_page_width_mm':w*factor if factor else None,
            'skipped_fill_only_paths':0,'selected_pages':[1],
            'ignored_non_curve_entities':ignored_non_curve,'ignored_hidden_entities':hidden_counts,
            'dxf_insunits':unit,'dxf_original_bounds':[xmin,ymin,xmax,ymax],
            'dxf_entity_semantics_preserved':True,'dxf_supported_entity_types':['LINE','ARC','CIRCLE','LWPOLYLINE']}

def page_list(txt,limit):
    # Validate a range BEFORE expanding it; a hostile 1-999999999 would
    # otherwise exhaust memory despite the 20-page safety cap below.
    result=[];seen=set()
    for raw in txt.split(','):
        piece=raw.strip()
        if not piece:raise ValueError('empty page specification')
        if '-' in piece:
            m=re.fullmatch(r'([0-9]+)-([0-9]+)',piece)
            if not m:raise ValueError('invalid page range syntax')
            a,b=map(int,m.groups())
        else:
            if not re.fullmatch(r'[0-9]+',piece):raise ValueError('invalid page number syntax')
            a=b=int(piece)
        if a<1 or b<a or b>limit or len(result)+(b-a+1)>MAX_PAGES:
            raise ValueError('invalid, descending or excessive page range')
        for n in range(a,b+1):
            if n in seen:raise ValueError('duplicate PDF page')
            result.append(n);seen.add(n)
    if not result:raise ValueError('empty page selection')
    return result

def pdf_extract(source,pages):
    import fitz
    from pdf_vector_extract import parse_drawing,MAX_PDF_BYTES,reject_pdf_text_before_import,reject_cropped_pdf_page_before_import
    doc=fitz.open(str(source))
    if doc.needs_pass:raise ValueError('encrypted PDF refused')
    selected=page_list(pages,len(doc))
    w=h=None;strokes=[];skipped=0
    for order,page_num in enumerate(selected):
        page=doc[page_num-1]
        if page.rotation!=0:raise ValueError('rotated PDF page refused')
        # Detect real per-page crop before the generic page-size mismatch gate.
        # Otherwise a cropped second page is rejected with a misleading reason.
        reject_cropped_pdf_page_before_import(page,page_num)
        if w is None:w,h=float(page.rect.width),float(page.rect.height)
        if abs(float(page.rect.width)-w)>1e-5 or abs(float(page.rect.height)-h)>1e-5:
            raise ValueError('PDF batch requires equal page dimensions; select separate pages')
        reject_pdf_text_before_import(page,page_num)
        initial_count=len(strokes)
        for index,drawing in enumerate(page.get_drawings()):
            parsed,skip=parse_drawing(index,drawing)
            if skip=='fill_only':skipped+=1;continue
            color=drawing.get('color');hexc='#'+''.join(f'{min(255,max(0,round(v*255))):02x}' for v in color) if color else '#000000'
            for shape in parsed:
                # Offset each selected page to an independent column, no joins between pages.
                dx=order*(w+w*.05)
                for seg in shape['segments']:
                    seg['p']=[[p[0]+dx,p[1]] for p in seg['p']]
                    # Keep analytic origins co-transformed with endpoints.
                    # Currently PDF shapes are chiefly lines/cubics, but the
                    # common vector schema also permits analytic ellipse arcs.
                    if 'center' in seg:
                        seg['center']=[seg['center'][0]+dx,seg['center'][1]]
                shape.update({'page':page_num,'layer':str(drawing.get('layer') or 'default'),
                              'color_hex':hexc,'source_kind':'pdf'})
            strokes.extend(parsed)
        if len(strokes)==initial_count:raise ValueError(f'PDF page {page_num} has no stroked vectors; batch refused')
    if not strokes:raise ValueError('no stroked vector paths')
    return {'width':w,'height':h,'strokes':strokes,'source_format':'pdf','page_count':len(doc),
            'selected_pages':selected,'skipped_fill_only_paths':skipped,
            'suggested_page_width_mm':w*25.4/72.0}

def main():
    a=argparse.ArgumentParser()
    a.add_argument('source');a.add_argument('out_json');a.add_argument('--pages',default='1');
    a.add_argument('--layers',default='');a.add_argument('--colors',default='')
    args=a.parse_args()
    source=Path(args.source).resolve();target=Path(args.out_json).resolve()
    if not source.is_file() or source.stat().st_size>MAX_SOURCE_BYTES:
        raise ValueError('source missing or exceeds 40MB limit')
    ext=source.suffix.lower()
    if ext=='.svg':data=svg_extract(source)
    elif ext=='.dxf':data=dxf_extract(source)
    elif ext=='.pdf':data=pdf_extract(source,args.pages)
    else:raise ValueError('only PDF/SVG/DXF supported')
    if ext!='.pdf' and args.pages!='1':raise ValueError('page selection only valid for PDF')
    original=list(data['strokes']); layers={v.strip() for v in args.layers.split(',') if v.strip()}; colors={v.strip().lower() for v in args.colors.split(',') if v.strip()}
    if colors and any(not re.fullmatch(r'#[0-9a-f]{6}',c) for c in colors):raise ValueError('colors must use #RRGGBB')
    data['strokes']=[s for s in original if (not layers or s.get('layer','default') in layers) and (not colors or s.get('color_hex','#000000').lower() in colors)]
    if not data['strokes']:raise ValueError('no strokes matched layer/color filters')
    if len(data['strokes'])>MAX_STROKES or sum(len(s['segments']) for s in data['strokes'])>MAX_SEGMENTS:
        raise ValueError('stroke/segment safety limit')
    data.update({'schema':'lta-vector-paths-v1','source_filename':source.name,
                 'pdf_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),
                 'page':1,'page_width_pt':data.pop('width'),'page_height_pt':data.pop('height'),
                 'pdf_paths':len(original),'excluded_by_filter_count':len(original)-len(data['strokes']),
                 'source_sha256_is_general':True})
    for s in data['strokes']:
        for seg in s['segments']:
            for point in seg['p']:
                if not all(math.isfinite(v) and abs(v)<1e9 for v in point):raise ValueError('invalid coordinates')
    target.parent.mkdir(parents=True,exist_ok=True)
    temp=target.with_suffix(target.suffix+'.tmp')
    temp.write_text(json.dumps(data,ensure_ascii=False,separators=(',',':')),encoding='utf-8')
    temp.replace(target)
    print(json.dumps({'format':ext,'strokes':len(data['strokes']),'selected_pages':data['selected_pages'],
                      'filtered_out':data['excluded_by_filter_count']}))
if __name__=='__main__':
    try:main()
    except Exception as exc:
        print(f'LTA-011 P1 extraction refused: {type(exc).__name__}: {exc}',file=sys.stderr)
        sys.exit(2)
