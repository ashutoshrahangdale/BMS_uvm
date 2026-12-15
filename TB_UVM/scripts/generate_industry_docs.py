#!/usr/bin/env python3
"""Build the source-audited BMS design/verification specifications as PDFs.

Inputs are the checked-in RTL, UVM sources, audit notes in docs/01..08, and
validation evidence. Run from any directory: python3 scripts/generate_industry_docs.py
Requires ReportLab (the generated PDFs are checked in; no simulator is needed).
"""
from __future__ import annotations
import html, re, sys
from pathlib import Path
from xml.sax.saxutils import escape

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
OUT = DOCS
try:
    from reportlab.lib import colors
    from reportlab.lib.enums import TA_CENTER, TA_LEFT
    from reportlab.lib.pagesizes import A4, landscape
    from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
    from reportlab.lib.units import mm
    from reportlab.platypus import (BaseDocTemplate, PageTemplate, Frame, Paragraph,
        Spacer, PageBreak, Table, TableStyle, Preformatted, KeepTogether,
        NextPageTemplate, HRFlowable)
    from reportlab.platypus.tableofcontents import TableOfContents
    from reportlab.pdfbase import pdfmetrics
    from reportlab.pdfbase.ttfonts import TTFont
except ImportError as e:
    sys.exit("ReportLab required: python3 -m pip install reportlab (or use an isolated venv): " + str(e))

PAGE = landscape(A4)
W, H = PAGE
MARGIN = 14 * mm
BLUE = colors.HexColor('#12345A')
TEAL = colors.HexColor('#087E8B')
LIGHT = colors.HexColor('#EAF1F7')
PALE = colors.HexColor('#F4F7FA')
MID = colors.HexColor('#52718C')
INK = colors.HexColor('#1F2933')
ORANGE = colors.HexColor('#D97706')
GREEN = colors.HexColor('#157347')
RED = colors.HexColor('#B42318')

font_dir = Path('/usr/share/fonts/truetype/dejavu')
if (font_dir / 'DejaVuSans.ttf').exists():
    pdfmetrics.registerFont(TTFont('DV', str(font_dir/'DejaVuSans.ttf')))
    pdfmetrics.registerFont(TTFont('DVB', str(font_dir/'DejaVuSans-Bold.ttf')))
    pdfmetrics.registerFont(TTFont('DVM', str(font_dir/'DejaVuSansMono.ttf')))
    FONT, BOLD, MONO = 'DV', 'DVB', 'DVM'
else:
    FONT, BOLD, MONO = 'Helvetica', 'Helvetica-Bold', 'Courier'

styles = getSampleStyleSheet()
styles.add(ParagraphStyle(name='DocTitle', fontName=BOLD, fontSize=26, leading=32,
    textColor=BLUE, alignment=TA_LEFT, spaceAfter=10))
styles.add(ParagraphStyle(name='Subtitle', fontName=FONT, fontSize=13, leading=19,
    textColor=MID, spaceAfter=12))
styles.add(ParagraphStyle(name='H1x', fontName=BOLD, fontSize=17, leading=21,
    textColor=BLUE, spaceBefore=12, spaceAfter=7, keepWithNext=True))
styles.add(ParagraphStyle(name='H2x', fontName=BOLD, fontSize=13, leading=17,
    textColor=TEAL, spaceBefore=9, spaceAfter=5, keepWithNext=True))
styles.add(ParagraphStyle(name='H3x', fontName=BOLD, fontSize=10.5, leading=14,
    textColor=BLUE, spaceBefore=7, spaceAfter=4, keepWithNext=True))
styles.add(ParagraphStyle(name='Bodyx', fontName=FONT, fontSize=8.7, leading=12.2,
    textColor=INK, spaceAfter=5, splitLongWords=1))
styles.add(ParagraphStyle(name='Smallx', fontName=FONT, fontSize=7.4, leading=9.5,
    textColor=INK, spaceAfter=3, splitLongWords=1))
styles.add(ParagraphStyle(name='Cellx', fontName=FONT, fontSize=7.2, leading=9.1,
    textColor=INK, splitLongWords=1))
styles.add(ParagraphStyle(name='CellHeadx', fontName=BOLD, fontSize=7.4, leading=9.3,
    textColor=colors.white, splitLongWords=1))
styles.add(ParagraphStyle(name='CodeX', fontName=MONO, fontSize=6.8, leading=8.4,
    textColor=INK, backColor=PALE, borderColor=colors.HexColor('#D5DEE7'),
    borderWidth=.4, borderPadding=6, leftIndent=4, rightIndent=4, spaceBefore=3, spaceAfter=6))
styles.add(ParagraphStyle(name='QuoteX', fontName=FONT, fontSize=8.7, leading=12.5,
    textColor=MID, leftIndent=14, rightIndent=10, borderColor=TEAL,
    borderWidth=1, borderPadding=6, spaceBefore=4, spaceAfter=7))
styles.add(ParagraphStyle(name='TOC1x', fontName=BOLD, fontSize=10, leading=14,
    leftIndent=0, firstLineIndent=0, spaceBefore=2, textColor=BLUE))
styles.add(ParagraphStyle(name='TOC2x', fontName=FONT, fontSize=8.5, leading=11,
    leftIndent=14, firstLineIndent=0, textColor=INK))


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding='utf-8')


def inline_md(s: str) -> str:
    s = s.strip()
    # Remove Markdown link syntax but retain its destination for traceability.
    s = re.sub(r'\[([^\]]+)\]\(([^)]+)\)', r'\1 (\2)', s)
    s = html.escape(s, quote=False)
    s = re.sub(r'`([^`]+)`', lambda m: '<font name="%s" color="#12345A">%s</font>' % (MONO, m.group(1)), s)
    s = re.sub(r'\*\*(.+?)\*\*', r'<b>\1</b>', s)
    s = s.replace('  ', ' ')
    return s


def make_para(text: str, style='Bodyx') -> Paragraph:
    return Paragraph(inline_md(text), styles[style])


def parse_md_table(lines: list[str], width: float):
    parsed = []
    for ln in lines:
        raw = ln.strip().strip('|')
        cells = [c.strip() for c in raw.split('|')]
        if cells and all(re.fullmatch(r':?-{2,}:?', c.replace(' ', '')) for c in cells):
            continue
        parsed.append(cells)
    if not parsed:
        return None
    if len(parsed[0]) >= 5 and parsed[0][0].lower() == 'offset' and parsed[0][1].lower() == 'name':
        parsed[0].insert(2, 'Width')
        for r in parsed[1:]: r.insert(2, '32-bit APB word')
    ncol = max(len(r) for r in parsed)
    for r in parsed:
        r += [''] * (ncol-len(r))
    # Tables are landscape. Keep identifier columns compact; allocate remaining width evenly.
    if ncol == 2:
        widths = [width * .25, width * .75]
    elif ncol == 3:
        widths = [width*.20, width*.38, width*.42]
    elif ncol >= 4:
        widths = [width * .13] + [width*.87/(ncol-1)]*(ncol-1)
    else:
        widths = [width]
    data = []
    for ri, row in enumerate(parsed):
        data.append([Paragraph(inline_md(c), styles['CellHeadx' if ri == 0 else 'Cellx']) for c in row])
    tab = Table(data, colWidths=widths, repeatRows=1, hAlign='LEFT', splitByRow=1)
    tab.setStyle(TableStyle([
        ('BACKGROUND',(0,0),(-1,0),BLUE), ('TEXTCOLOR',(0,0),(-1,0),colors.white),
        ('GRID',(0,0),(-1,-1),.35,colors.HexColor('#C7D2DE')),
        ('VALIGN',(0,0),(-1,-1),'TOP'), ('LEFTPADDING',(0,0),(-1,-1),4),
        ('RIGHTPADDING',(0,0),(-1,-1),4), ('TOPPADDING',(0,0),(-1,-1),3),
        ('BOTTOMPADDING',(0,0),(-1,-1),3), ('ROWBACKGROUNDS',(0,1),(-1,-1),[colors.white,PALE]),
    ]))
    return tab


def add_markdown(story, text: str, width: float, *, skip_mermaid=True):
    lines = text.splitlines()
    i = 0
    para_buf = []
    def flush():
        nonlocal para_buf
        if para_buf:
            joined = ' '.join(x.strip() for x in para_buf).strip()
            if joined:
                story.append(make_para(joined))
            para_buf = []
    while i < len(lines):
        ln = lines[i]
        if ln.startswith('```'):
            flush()
            kind = ln[3:].strip().lower()
            block=[]; i+=1
            while i < len(lines) and not lines[i].startswith('```'):
                block.append(lines[i]); i+=1
            if kind == 'mermaid' and skip_mermaid:
                story.append(make_para('*Architecture/flow diagram is rendered separately from the source topology; see diagram above.*', 'Smallx'))
            elif block:
                story.append(Preformatted('\n'.join(block), styles['CodeX'], maxLineLength=150, splitChars=' \t,;'))
            i+=1; continue
        if ln.strip().startswith('|'):
            flush(); tbl=[]
            while i < len(lines) and lines[i].strip().startswith('|'):
                tbl.append(lines[i]); i+=1
            t = parse_md_table(tbl, width)
            if t: story.extend([Spacer(1,3), t, Spacer(1,5)])
            continue
        if not ln.strip():
            flush(); i+=1; continue
        hm = re.match(r'^(#{1,4})\s+(.*)$', ln)
        if hm:
            flush()
            level=len(hm.group(1)); title=hm.group(2).strip()
            if level==1: # source title repeated after professional cover
                story.append(make_para(title,'H1x'))
            elif level==2: story.append(make_para(title,'H1x'))
            elif level==3: story.append(make_para(title,'H2x'))
            else: story.append(make_para(title,'H3x'))
            i+=1; continue
        if ln.startswith('>'):
            flush(); story.append(make_para(ln.lstrip('> ').strip(),'QuoteX')); i+=1; continue
        if re.match(r'^\s*([-*+] |\d+\. )', ln):
            flush()
            m=re.match(r'^\s*([-*+] |\d+\. )(.*)$',ln)
            prefix='• ' if m.group(1).strip() in ('-','*','+') else m.group(1).strip()+' '
            story.append(Paragraph(inline_md(prefix+m.group(2)), styles['Bodyx']))
            i+=1; continue
        if ln.strip() in ('---','***'):
            flush(); story.append(HRFlowable(width='100%', thickness=.5, color=colors.HexColor('#D7E0E8'), spaceBefore=4, spaceAfter=4)); i+=1; continue
        para_buf.append(ln); i+=1
    flush()


class IndustryDoc(BaseDocTemplate):
    def __init__(self, filename, short_name, title, **kw):
        super().__init__(filename, pagesize=PAGE, leftMargin=MARGIN, rightMargin=MARGIN,
                         topMargin=17*mm, bottomMargin=15*mm, title=title,
                         author='BMS_uvm source audit', **kw)
        self.short_name=short_name
        frame=Frame(MARGIN,15*mm,W-2*MARGIN,H-32*mm,id='normal',leftPadding=0,rightPadding=0,topPadding=0,bottomPadding=0)
        self.addPageTemplates(PageTemplate(id='main',frames=[frame],onPage=self.decorate))
    def decorate(self, canv, doc):
        canv.saveState()
        if doc.page > 1:
            canv.setStrokeColor(colors.HexColor('#CBD6E2')); canv.setLineWidth(.5)
            canv.line(MARGIN,H-11*mm,W-MARGIN,H-11*mm)
            canv.setFont(FONT,7); canv.setFillColor(MID)
            canv.drawString(MARGIN,H-8.5*mm,'BMS I2C IP  |  '+self.short_name)
            canv.drawRightString(W-MARGIN,H-8.5*mm,'Source baseline 8d7efdb  |  Rev 1.0  |  13 Dec 2026')
        canv.setStrokeColor(colors.HexColor('#CBD6E2')); canv.setLineWidth(.4)
        canv.line(MARGIN,10*mm,W-MARGIN,10*mm)
        canv.setFont(FONT,7); canv.setFillColor(MID)
        canv.drawString(MARGIN,6.5*mm,'Source-driven engineering document — implementation facts vs. verification status are distinguished.')
        canv.drawRightString(W-MARGIN,6.5*mm,f'{doc.page}')
        canv.restoreState()
    def afterFlowable(self, flowable):
        if isinstance(flowable, Paragraph) and flowable.style.name in ('H1x','H2x'):
            text=flowable.getPlainText()
            level=0
            key=f'h{level}-{self.page}-{abs(hash(text))%1000000}'
            self.canv.bookmarkPage(key)
            self.canv.addOutlineEntry(text,key,level=level,closed=False)
            self.notify('TOCEntry',(level,text,self.page,key))


def toc_story():
    toc=TableOfContents()
    toc.levelStyles=[styles['TOC1x'],styles['TOC2x']]
    return [make_para('Contents','H1x'), toc, PageBreak()]


def cover_story(story, title, subtitle, doc_id, scope, status):
    story.extend([Spacer(1,22*mm), make_para('BMS / I2C IP','H3x'),
      make_para(title,'DocTitle'), make_para(subtitle,'Subtitle'),
      HRFlowable(width='100%',thickness=2,color=TEAL,spaceBefore=2,spaceAfter=12),
      make_para(f'**Document ID:** {doc_id} | **Revision:** 1.0 | **Date:** 13 December 2026','Bodyx'),
      make_para('**Repository baseline:** source at commit 8d7efdb, current session branch derived from main. The design is documented from checked-in RTL and testbench sources, not from folder names or expected feature claims.','Bodyx'),
      make_para(f'**Scope:** {scope}','Bodyx'),
      make_para(f'**Validation status:** {status}','QuoteX'),
      Spacer(1,8*mm), make_para('Document control','H2x'),
      parse_md_table(['| Rev | Date | Change | Evidence |','|---|---|---|---|',
        '| 1.0 | 2026-12-13 | Initial source-audited industry documentation; includes latest merged ACQ retention and 10-bit START correction | RTL/UVM source review; static consistency checks; project-owner Questa logs |'], W-2*MARGIN),
      PageBreak()])


def source_sections(path, start_heading=None):
    text=read(path)
    # Preserve the complete source analysis, except its front-matter preamble.
    if start_heading:
        pos=text.find(start_heading)
        if pos>=0: text=text[pos:]
    return text

# ----- programmatic source inventories -----
def module_io_inventory():
    out=[]
    for path in sorted((ROOT/'rtl').glob('*.v')):
        txt=path.read_text()
        mm=re.search(r'\bmodule\s+(\w+)\s*(?:#\s*\([\s\S]*?\)\s*)?\((.*?)\);',txt,re.S)
        if not mm: continue
        name, head=mm.group(1),mm.group(2)
        ports=[]
        for m in re.finditer(r'\b(input|output|inout)\s+(?:(?:wire|reg|logic)\s+)?(\[[^\]]+\]\s*)?(\w+)',head):
            ports.append((m.group(1), re.sub(r'\s+','',m.group(2) or '1'),m.group(3)))
        regs=sorted(set(re.findall(r'\breg\s+(?:\[[^\]]+\]\s*)?(\w+)\s*;',txt)))
        params=re.findall(r'\bparameter\s+(\w+)\s*=\s*([^,\)\n]+)',txt[:mm.start(2)])
        states=re.findall(r'localparam\s+\[[^\]]+\]\s*(\w+)\s*=\s*([^;]+);',txt)
        out.append((name,path.relative_to(ROOT).as_posix(),ports,regs,params,states))
    return out


def class_inventory():
    rows=[]
    for folder in ('env','seq','test'):
        for path in sorted((ROOT/folder).glob('*.svh')):
            txt=path.read_text()
            for m in re.finditer(r'\bclass\s+(\w+)\s+extends\s+(\w+)',txt):
                rows.append((m.group(1),m.group(2),path.relative_to(ROOT).as_posix()))
    return rows


def test_rows():
    md=read('docs/07_closure.md').splitlines()
    rows=[]; inside=False
    for ln in md:
        if ln.startswith('## 2. The 37 tests'): inside=True; continue
        if inside and ln.startswith('## '): break
        if inside and ln.strip().startswith('|') and re.match(r'^\|\s*\d+\s*\|',ln):
            c=[x.strip() for x in ln.strip().strip('|').split('|')]
            if len(c)>=5:
                rows.append({'id':int(c[0]),'test':c[1].strip('`'),'topology':c[2],
                  'intent':c[3],'deviation':c[4]})
    # source class bodies and line numbers, for precise sequence names and config evidence
    src=read('test/i2c_tests.svh')
    starts=list(re.finditer(r'\bclass\s+(\w+)\s+extends\s+i2c_base_test\s*;',src))
    cmap={}
    for ix,m in enumerate(starts):
        end=starts[ix+1].start() if ix+1<len(starts) else src.find('`endif',m.end())
        body=src[m.start():end if end>=0 else len(src)]
        cls=m.group(1)
        line=src.count('\n',0,m.start())+1
        creates=re.findall(r'\b([A-Za-z_]\w*)::type_id::create\(',body)
        seqs=[]
        for s in creates:
            if s not in seqs and (s.endswith('_seq') or s.endswith('_vseq')): seqs.append(s)
        cfg=[]
        for method in re.findall(r'\b(?:dut_write|ral_wr|program_timing|program_target_id|enable_controller|enable_target|set_loopback|apb_write_raw|apb_read_raw)\s*\([^;\n]*',body):
            if method not in cfg: cfg.append(method[:150])
        cmap[cls]=(line,seqs,cfg,body)
    for r in rows:
        cls=r['test']; line,seqs,cfg,body=cmap.get(cls,(0,[],[],''))
        r.update(line=line,seqs=seqs,setup=cfg,body=body)
    return rows


def design_diagram():
    from reportlab.graphics.shapes import Drawing, Rect, String, Line
    d=Drawing(760,220)
    def box(x,y,w,h,label,sub='',fill=LIGHT):
        d.add(Rect(x,y,w,h,rx=5,ry=5,fillColor=fill,strokeColor=BLUE,strokeWidth=1))
        d.add(String(x+w/2,y+h/2+(4 if sub else -3),label,textAnchor='middle',fontName=BOLD,fontSize=9,fillColor=BLUE))
        if sub:d.add(String(x+w/2,y+h/2-10,sub,textAnchor='middle',fontName=FONT,fontSize=7,fillColor=INK))
    box(20,82,135,70,'i2c_apb_top','APB4 / I2C / IRQ / DMA',colors.HexColor('#D9EAF7'))
    box(220,142,150,50,'i2c_reg_top','36 CSRs + APB decode')
    box(220,52,150,60,'i2c_core','FIFO / pad mux / control')
    box(440,152,135,42,'Controller FSM','I2C master')
    box(440,103,135,42,'Target FSM','I2C slave')
    box(440,54,135,42,'Bus monitor','bus-free / stuck-low')
    box(440,5,135,42,'Bus recovery','9-pulse clear')
    box(635,120,105,55,'I2C pads','SCL / SDA')
    box(635,45,105,55,'4 FIFOs','FMT / RX / TX / ACQ')
    for a,b,c,e in [(155,118,220,166),(155,110,220,82),(370,82,440,173),(370,82,440,124),(370,82,440,75),(370,82,440,26),(575,173,635,146),(575,124,635,146),(575,75,635,72)]:
        d.add(Line(a,b,c,e,strokeColor=MID,strokeWidth=1.2,endArrow='classic'))
    d.add(String(380,210,'Single pclk_i domain; active-low asynchronous reset presetn_i/rst_ni',textAnchor='middle',fontName=FONT,fontSize=8,fillColor=MID))
    return d


def apb_i2c_timing_diagrams():
    from reportlab.graphics.shapes import Drawing, Line, String, Rect
    d=Drawing(760,245)
    x0=115; x1=720
    d.add(String(380,229,'APB access cycle: PREADY is permanently high; no wait-state extension',textAnchor='middle',fontName=BOLD,fontSize=9,fillColor=BLUE))
    d.add(Line(x0,204,x1,204,strokeColor=MID)); d.add(Line(360,194,360,213,strokeColor=TEAL,strokeWidth=1.3))
    for lab,y in [('PCLK',190),('PSEL',162),('PENABLE',134),('PADDR / PWRITE / PWDATA',106),('PREADY',78),('PSLVERR / PRDATA',50)]:
        d.add(String(6,y+3,lab,fontName=FONT,fontSize=8,fillColor=INK))
    # clock two periods
    for x in (x0,x0+80,x0+160,x0+240,x0+320,x0+400,x0+480,x0+560):
        d.add(Line(x,184,x,196 if (x-x0)%160<80 else 184,strokeColor=BLUE,strokeWidth=1.2))
    def level(y, seq):
        prev=x0
        for x,val in seq:
            d.add(Line(prev,y+(8 if val else 0),x,y+(8 if val else 0),strokeColor=BLUE,strokeWidth=1.4))
            d.add(Line(x,y+(8 if val else 0),x,y+(8 if not val else 0),strokeColor=BLUE,strokeWidth=1.2))
            prev=x
        d.add(Line(prev,y+(8 if seq[-1][1] else 0),x1,y+(8 if seq[-1][1] else 0),strokeColor=BLUE,strokeWidth=1.4))
    level(158,[(x0,0),(360,1),(520,0)])
    level(130,[(x0,0),(360,1),(520,0)])
    d.add(Rect(360,96,160,22,fillColor=LIGHT,strokeColor=TEAL,strokeWidth=.7))
    d.add(String(440,105,'Address/control stable',textAnchor='middle',fontName=FONT,fontSize=7,fillColor=BLUE))
    level(74,[(x0,1),(x1,1)])
    d.add(Rect(360,42,160,22,fillColor=colors.HexColor('#FFF2CC'),strokeColor=ORANGE,strokeWidth=.7))
    d.add(String(440,51,'Access result / decode error',textAnchor='middle',fontName=FONT,fontSize=7,fillColor=INK))
    d.add(String(240,18,'SETUP',textAnchor='middle',fontName=BOLD,fontSize=8,fillColor=TEAL))
    d.add(String(440,18,'ACCESS (one cycle minimum)',textAnchor='middle',fontName=BOLD,fontSize=8,fillColor=TEAL))
    d.add(String(620,18,'IDLE / next transfer',textAnchor='middle',fontName=BOLD,fontSize=8,fillColor=TEAL))
    i=Drawing(760,180)
    i.add(String(380,165,'I2C transaction structure (conceptual; timing is programmed in PCLK counts)',textAnchor='middle',fontName=BOLD,fontSize=9,fillColor=BLUE))
    # SCL repeated low/high pulses; SDA line is schematic with start/address/ack/data/stop regions.
    i.add(String(12,121,'SCL',fontName=FONT,fontSize=8,fillColor=INK))
    i.add(String(12,80,'SDA',fontName=FONT,fontSize=8,fillColor=INK))
    xs=[100,150,200,250,300,350,400,450,500,550,600,650]
    ylo,yhi=116,136
    cur=xs[0]
    i.add(Line(xs[0],ylo,xs[-1],ylo,strokeColor=BLUE,strokeWidth=1))
    for k in range(1,9):
        x=xs[k]
        i.add(Line(x,ylo,x,yhi,strokeColor=BLUE,strokeWidth=1.2))
        i.add(Line(x+25,yhi,x+25,ylo,strokeColor=BLUE,strokeWidth=1.2))
    i.add(Line(xs[0],80,xs[1],80,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[1],80,xs[1],62,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[1],62,xs[2],62,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[2],62,xs[2],80,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[2],80,xs[6],80,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[6],80,xs[6],62,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[6],62,xs[7],62,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[7],62,xs[7],80,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[7],80,xs[9],80,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[9],80,xs[9],62,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[9],62,xs[10],62,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[10],62,xs[10],80,strokeColor=BLUE,strokeWidth=1.5))
    i.add(Line(xs[10],80,xs[-1],80,strokeColor=BLUE,strokeWidth=1.5))
    for x,lab in [(105,'START'),(210,'Address + R/W'),(408,'ACK/NACK'),(510,'Data byte(s)'),(615,'ACK/NACK'),(670,'STOP')]:
        i.add(String(x,35,lab,textAnchor='middle',fontName=FONT,fontSize=6.8,fillColor=MID))
    i.add(String(220,14,'SDA falling while SCL high = START; SDA rising while SCL high = STOP. DUT outputs are release/drive-low controls, never push-pull high.',textAnchor='middle',fontName=FONT,fontSize=6.7,fillColor=INK))
    return d,i


def fsm_flow_diagrams():
    from reportlab.graphics.shapes import Drawing, Rect, String, Line
    def draw(title,nodes,edges,subtitle=''):
        d=Drawing(760,205)
        d.add(String(380,190,title,textAnchor='middle',fontName=BOLD,fontSize=9,fillColor=BLUE))
        # laid out in 4 columns x 4 rows, ordered by state declaration; edges are actual source transitions.
        cols=4; bw=160; bh=29; gapx=27; gapy=13; left=17; top=150
        pos={}
        for idx,(label,desc) in enumerate(nodes):
            col=idx%cols; row=idx//cols
            x=left+col*(bw+gapx); y=top-row*(bh+gapy)
            pos[label]=(x,y)
            d.add(Rect(x,y,bw,bh,rx=4,ry=4,fillColor=LIGHT,strokeColor=TEAL,strokeWidth=.7))
            d.add(String(x+bw/2,y+16,label,textAnchor='middle',fontName=BOLD,fontSize=7.2,fillColor=BLUE))
            d.add(String(x+bw/2,y+5,desc[:38],textAnchor='middle',fontName=FONT,fontSize=5.8,fillColor=INK))
        for a,b in edges:
            if a not in pos or b not in pos: continue
            xa,ya=pos[a]; xb,yb=pos[b]
            # Connect center to center; direction arrowheads are modest, labeled only by caption conditions.
            x1=xa+bw/2; y1=ya+bh/2; x2=xb+bw/2; y2=yb+bh/2
            if abs(x2-x1)>abs(y2-y1):
                x1=xa+bw if x2>x1 else xa; x2=xb if x2>x1 else xb+bw
            else:
                y1=ya if y2<y1 else ya+bh; y2=yb+bh if y2<y1 else yb
            d.add(Line(x1,y1,x2,y2,strokeColor=MID,strokeWidth=.55,endArrow='classic'))
        d.add(String(380,7,subtitle,textAnchor='middle',fontName=FONT,fontSize=6.7,fillColor=MID))
        return d
    ctrl=[('ST_IDLE','wait bus/FMT'),('ST_SETUP_START','tSU;STA'),('ST_HOLD_START','tHD;STA'),('ST_CLOCK_LOW','place bit'),('ST_WAIT_HIGH','stretch wait'),('ST_CLOCK_HIGH','sample / tHIGH'),('ST_BIT_END','bit/byte branch'),('ST_ACTIVE','between commands'),('ST_RSTART_LOW','repeat START low'),('ST_RSTART_WAIT','await SCL high'),('ST_STOP_LOW','STOP setup'),('ST_STOP_WAIT','await SCL high'),('ST_STOP_HIGH','tSU;STO'),('ST_STOP_DONE','tBUF'),('ST_NACK_HOLD','unexpected NACK'),('ST_NACK_RECOVERY_LOW','await low')]
    cedges=[('ST_IDLE','ST_SETUP_START'),('ST_SETUP_START','ST_HOLD_START'),('ST_HOLD_START','ST_CLOCK_LOW'),('ST_CLOCK_LOW','ST_WAIT_HIGH'),('ST_WAIT_HIGH','ST_CLOCK_HIGH'),('ST_CLOCK_HIGH','ST_BIT_END'),('ST_BIT_END','ST_CLOCK_LOW'),('ST_BIT_END','ST_ACTIVE'),('ST_BIT_END','ST_STOP_LOW'),('ST_ACTIVE','ST_RSTART_LOW'),('ST_ACTIVE','ST_CLOCK_LOW'),('ST_RSTART_LOW','ST_RSTART_WAIT'),('ST_RSTART_WAIT','ST_SETUP_START'),('ST_STOP_LOW','ST_STOP_WAIT'),('ST_STOP_WAIT','ST_STOP_HIGH'),('ST_STOP_HIGH','ST_STOP_DONE'),('ST_STOP_DONE','ST_IDLE'),('ST_NACK_HOLD','ST_STOP_LOW'),('ST_NACK_HOLD','ST_NACK_RECOVERY_LOW'),('ST_NACK_RECOVERY_LOW','ST_CLOCK_LOW')]
    tgt=[('TI_IDLE','wait START'),('TI_ADDR','shift address'),('TI_AACK','address ACK / reserve'),('TI_A10_LSB','10-bit second byte'),('TI_A10_ACK','10-bit ACK / enqueue'),('TI_WDATA','receive write byte'),('TI_WACK','ACK/backpressure'),('TI_RLOAD','fetch TX / stretch'),('TI_RDATA','shift TX byte'),('TI_RACK','sample host ACK'),('TI_WAIT_STOP','release / await bus')]
    tedges=[('TI_IDLE','TI_ADDR'),('TI_ADDR','TI_AACK'),('TI_AACK','TI_A10_LSB'),('TI_A10_LSB','TI_A10_ACK'),('TI_A10_ACK','TI_WDATA'),('TI_AACK','TI_WDATA'),('TI_AACK','TI_RLOAD'),('TI_WDATA','TI_WACK'),('TI_WACK','TI_WDATA'),('TI_RLOAD','TI_RDATA'),('TI_RDATA','TI_RACK'),('TI_RACK','TI_RLOAD'),('TI_RACK','TI_WAIT_STOP'),('TI_ADDR','TI_WAIT_STOP')]
    rec=[('R_IDLE','wait trigger'),('R_CLK_L','drive SCL low'),('R_CLK_H','release / count'),('R_STOP_L','SCL low, SDA low'),('R_STOP_H','SCL high / STOP'),('R_DONE','pulse done')]
    redges=[('R_IDLE','R_CLK_L'),('R_CLK_L','R_CLK_H'),('R_CLK_H','R_CLK_L'),('R_CLK_H','R_STOP_L'),('R_STOP_L','R_STOP_H'),('R_STOP_H','R_DONE'),('R_DONE','R_IDLE')]
    return [draw('Controller FSM — principal transitions (branch conditions are defined by RTL)',ctrl,cedges,'Full state names/encodings and branch conditions: i2c_controller_fsm.v; timeout/arbitration may exit paths.'),
            draw('Target FSM — address, write and read paths',tgt,tedges,'Global START routes to TI_ADDR; global STOP returns to TI_IDLE; stretching/backpressure holds the relevant ACK/load state.'),
            draw('Bus recovery FSM — clock pulses then STOP',rec,redges,'R_CLK_L/R_CLK_H repeat up to the RTL pulse limit; may leave early when SDA is released.')]


def uvm_diagram():
    from reportlab.graphics.shapes import Drawing, Rect, String, Line
    d=Drawing(760,300)
    def box(x,y,w,h,label,sub='',fill=LIGHT):
        d.add(Rect(x,y,w,h,rx=5,ry=5,fillColor=fill,strokeColor=BLUE,strokeWidth=.9))
        d.add(String(x+w/2,y+h/2+(4 if sub else -3),label,textAnchor='middle',fontName=BOLD,fontSize=8.3,fillColor=BLUE))
        if sub:d.add(String(x+w/2,y+h/2-9,sub,textAnchor='middle',fontName=FONT,fontSize=6.6,fillColor=INK))
    box(10,225,110,48,'i2c_tb_top','interfaces + clock/reset')
    box(160,235,110,40,'APB agent','seqr / driver / monitor')
    box(160,170,110,40,'Controller agent','external I2C master')
    box(160,105,110,40,'Target agent','external I2C slave')
    box(160,40,110,40,'Bus / probe monitors','passive analysis')
    box(320,230,115,45,'i2c_env','build + connect')
    box(320,165,115,45,'Virtual sequencer','APB / ctrl / tgt / RAL')
    box(490,235,120,40,'RAL + predictor','APB monitor -> mirror')
    box(490,170,120,40,'Scoreboard','APB / bus / probe')
    box(490,105,120,40,'Reference models','FIFO / controller / target')
    box(490,40,120,40,'Coverage','APB / bus / probe / feature')
    box(655,168,95,54,'Bound SVA','APB / pad / FIFO state')
    for x1,y1,x2,y2 in [(120,250,160,255),(120,245,160,190),(120,240,160,125),(120,235,160,60),
        (270,255,320,250),(270,190,320,185),(270,125,320,185),(270,60,320,185),
        (435,250,490,255),(435,245,490,190),(435,185,490,125),(435,180,490,60),(610,190,655,195)]:
        d.add(Line(x1,y1,x2,y2,strokeColor=MID,strokeWidth=1,endArrow='classic'))
    d.add(String(380,12,'Stimulus: UVM sequences -> sequencer/driver -> pins; observations: monitors -> analysis ports -> checks/coverage',textAnchor='middle',fontName=FONT,fontSize=7.5,fillColor=MID))
    return d


def state_summary_tables(story, width):
    for filename,module,prefix in [('rtl/i2c_controller_fsm.v','Controller FSM','ST_'),('rtl/i2c_target_fsm.v','Target FSM','TI_'),('rtl/i2c_bus_recovery.v','Bus recovery FSM','R_')]:
        txt=read(filename)
        vals=re.findall(r'localparam\s+\[[^\]]+\]\s*(%s\w+)\s*=\s*([^;]+);'%prefix,txt)
        if not vals: continue
        story.append(make_para(module+' state encodings (from RTL localparams)','H2x'))
        rows=[['State','Encoding','Source meaning']]
        for name,val in vals:
            comment=''
            # Pick same-line trailing comment, if any.
            m=re.search(r'localparam[^;]*\b'+re.escape(name)+r'\b[^;]*;\s*//\s*(.*)',txt)
            if m: comment=m.group(1)
            rows.append([name,val.strip(),comment or 'State name/encoding in RTL; transition behavior described in the source-derived FSM section.'])
        story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],width))


def module_port_section(story,width):
    story.append(make_para('RTL module inventory and interface signatures','H1x'))
    story.append(make_para('The list below is extracted from each Verilog module declaration in `rtl/`. Width `1` denotes a scalar; directions and signal identifiers are source-exact. The separate module summaries describe architectural role, state, parameters, and reset/clock behavior.','Bodyx'))
    for name,path,ports,regs,params,states in module_io_inventory():
        story.append(make_para(f'{name} — {path}','H2x'))
        ins=', '.join(f'{n}[{w}]' for d,w,n in ports if d=='input') or '—'
        outs=', '.join(f'{n}[{w}]' for d,w,n in ports if d=='output') or '—'
        story.append(parse_md_table([
          '| Direction | Ports (signal[width]) |','|---|---|',
          '| Inputs | '+ins+' |','| Outputs | '+outs+' |'],width))
        if params: story.append(make_para('**Parameters:** '+', '.join(f'{k}={v.strip()}' for k,v in params),'Smallx'))
        state_list=[n+'='+v.strip() for n,v in states if n.startswith(('ST_','TI_','R_'))]
        if state_list: story.append(make_para('**State localparams:** '+'; '.join(state_list),'Smallx'))
        if regs: story.append(make_para('**Declared state/data registers (selected inventory):** '+', '.join(regs[:45])+(' …' if len(regs)>45 else ''),'Smallx'))


def transaction_and_sequence_inventory(story,width):
    story.append(make_para('Transaction item definitions and constraints','H1x'))
    item_rows=[['Item','Source','Random/request fields and constraints','Response/observation fields'],
      ['apb_seq_item','env/apb_seq_item.svh','dir, addr[11:0], data[31:0], strb[3:0], prot[2:0], pre_idle; alignment/window/map constraints can be relaxed by flags; reads force strb=0; writes normally require nonzero strobe unless zero_strb enabled.','rdata[31:0], slverr, access_delay; computed misaligned/high_addr/unmapped flags.'],
      ['i2c_xfer','env/i2c_item.svh','dir, addr[9:0], addr10, wdata queue (size 0..8), num_rd (0..256), rstart_before, stop_after, nack_last, pre_idle, inter_byte_gap; direction/address constraints.','rdata queue, addr_acked, completed, stretch_cycles_observed.'],
      ['i2c_tgt_cmd','env/i2c_item.svh','cmd enum LOAD_TX/SET_POLICY/SET_STRETCH/CLEAR; tx_data queue size 0..32, ACK bits, stretch enable/cycles, addr0/mask0.','Command consumed by reactive external-target driver; no separate DUT response fields.'],
      ['i2c_item','env/i2c_item.svh','Not a randomized stimulus item; decoded symbol, direction, address/10-bit flag, data, ACK, byte index, source/time metadata.','Bus-monitor and BFM observation transaction; carries symbol/transfer observations.']]
    story.append(parse_md_table(['| '+' | '.join(item_rows[0])+' |','|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in item_rows[1:]],width))
    story.append(make_para('Sequence inventory — all sequence classes in `seq/*.svh`','H1x'))
    purposes={
      'apb_base_seq':'Shared APB item generation/access helpers.','apb_write_seq':'One APB write; drives request fields and returns transfer status.','apb_read_seq':'One APB read; captures PRDATA/PSLVERR.','apb_random_seq':'Constrained randomized APB transactions.','apb_backtoback_seq':'APB transfers with no idle gap.','apb_idle_gap_seq':'APB transfers with configured/random idle gap.','apb_strb_sweep_seq':'Walks PSTRB values for register effects.','apb_unmapped_seq':'Unmapped APB addresses and decode error.','apb_misaligned_seq':'Misaligned aliases.','apb_high_addr_seq':'High PADDR bits / PSLVERR cases.','apb_zero_strb_seq':'Zero-strobe write cases.',
      'i2c_ral_wr_seq':'RAL frontdoor register write on APB sequencer.','i2c_ral_rd_seq':'RAL frontdoor register read on APB sequencer.','i2c_base_vseq':'Virtual sequence base: RAL/raw APB access, polling, timing and FMT/TX helpers.','i2c_ral_base_seq':'Shared RAL utility and register-map context.','i2c_ral_model_check_seq':'Compares register-model access/prediction behavior.','i2c_ral_reset_seq':'Checks modeled reset values for readable registers.','i2c_ral_mirror_seq':'Reads back register mirror/hardware values.','i2c_ral_bit_bash_seq':'Writes/readbacks eligible fields for bit-level checking.','i2c_ral_strobe_seq':'Exercises PSTRB through raw APB accesses and reconciles predictor mirror.','i2c_ral_w1c_seq':'Exercises W1C interrupt/event semantics.','i2c_ral_access_policy_seq':'Checks RO/WO and special access policy behavior.','i2c_ral_backdoor_seq':'Checks allowed HDL-path field peek/poke behavior.',
      'i2c_ctrl_base_seq':'Base external-controller transfer request sequence.','i2c_ctrl_write_seq':'External-controller I2C write transfer.','i2c_ctrl_read_seq':'External-controller I2C read transfer.','i2c_ctrl_write_read_seq':'Write followed by read transaction.','i2c_ctrl_rstart_seq':'Repeated-START controller scenario.','i2c_ctrl_abandon_seq':'Leaves a transfer without STOP for negative/recovery scenarios.','i2c_ctrl_addr_nack_seq':'Address NACK stimulus.','i2c_ctrl_10bit_seq':'External-controller 10-bit-address transfer.','i2c_ctrl_random_seq':'Randomized controller transfers.','i2c_tgt_base_seq':'Base command sequence for the reactive target BFM.','i2c_tgt_provide_read_data_seq':'Loads TX bytes for DUT-target read traffic.','i2c_tgt_nack_all_seq':'Configures target BFM to NACK traffic.','i2c_tgt_stretch_seq':'Requests target-side SCL stretching.','i2c_ext_wr_seq':'Controller-agent write wrapper used by scenario vseqs.','i2c_ext_rd_seq':'Controller-agent read wrapper used by scenario vseqs.',
      'i2c_ctrl_write_vseq':'Programs DUT controller and launches controller write transaction.','i2c_ctrl_read_vseq':'Programs controller read and checks RX data.','i2c_ctrl_rdwr_vseq':'Orchestrates combined write/repeated-start/read.','i2c_read_256_vseq':'Tests FBYTE=0 read-count encoding (256).','i2c_fmt_illegal_vseq':'Exercises documented malformed FMT encoding and reset recovery.','i2c_tgt_respond_vseq':'Coordinates DUT target responses and checks received/captured data.','i2c_loopback_vseq':'Runs DUT controller-to-DUT target transactions and checks RX/ACQ values.','i2c_fifo_vseq':'FIFO setup, status, operations and flush checks.','i2c_intr_vseq':'Interrupt test/configuration and status/W1C checks.','i2c_ovrd_vseq':'Drives pad override and restores normal mode.','i2c_reg_vseq':'Runs register-oriented virtual sequence set.'}
    rows=[['Sequence class','Base class','Source','Purpose / operation']]
    for name,base,path in class_inventory():
      if path.startswith('seq/') and name!='i2c_virtual_sequencer':
        rows.append([name,base,path,purposes.get(name,'Scenario/helper sequence; consult the named class body for exact fields, body(), and completion checks.')])
    story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],width))
    story.append(make_para('Sequence execution mechanics','H2x'))
    story.append(make_para('APB driver sequences run on `apb_sqr`; controller transfer requests run on `ctrl_sqr`; target commands run on `tgt_sqr`; virtual scenarios run on `i2c_virtual_sequencer`. The environment creates sequencers only for enabled/active agents; `require_apb/ctrl/tgt/ral` guards protect topology-dependent sequence paths. The APB monitor publishes `apb_seq_item`; I2C BFMs and passive bus monitor publish `i2c_item`; the scoreboard consumes analysis streams and the RAL predictor observes APB monitor transactions.','Bodyx'))


def assertion_inventory(story,width):
    story.append(make_para('Existing assertion inventory (actual source properties)','H1x'))
    story.append(make_para('Every assertion is bound externally, uses a reset disable where shown in source, and is not a new recommendation. Predicate snippets are copied from the property body; applicable triggers and complete antecedents remain authoritative in the referenced SVA source. Presence does not imply the property fired in a simulation.','Bodyx'))
    for path in sorted((ROOT/'sva').glob('*_sva.sv')):
        txt=path.read_text()
        props=[]
        for m in re.finditer(r'\b(\w+)\s*:\s*(assert|cover)\s+property\s*\((.*?)\)\s*(?:else\s*\$error\s*\("([^"]*)"\))?',txt,re.S):
            name,kind,expr,msg=m.groups()
            expr=re.sub(r'\s+',' ',expr).strip()
            props.append([name,kind.upper(),(expr[:230]+'…') if len(expr)>230 else expr,msg or 'Cover event; no failure action.'])
        if not props: continue
        story.append(make_para(path.name,'H2x'))
        rows=[['Label','Kind','Property/trigger expression (excerpt)','Failure/report behavior']]+props
        data=[]
        for ri,row in enumerate(rows):
            data.append([Paragraph(inline_md(c),styles['CellHeadx' if ri==0 else 'Cellx']) for c in row])
        t=Table(data,colWidths=[width*.25,width*.07,width*.44,width*.24],repeatRows=1,splitByRow=1)
        t.setStyle(TableStyle([('BACKGROUND',(0,0),(-1,0),BLUE),('GRID',(0,0),(-1,-1),.3,colors.HexColor('#C7D2DE')),('VALIGN',(0,0),(-1,-1),'TOP'),('ROWBACKGROUNDS',(0,1),(-1,-1),[colors.white,PALE]),('LEFTPADDING',(0,0),(-1,-1),3),('RIGHTPADDING',(0,0),(-1,-1),3),('TOPPADDING',(0,0),(-1,-1),3),('BOTTOMPADDING',(0,0),(-1,-1),3)]))
        story.append(t)


def coverage_inventory(story,width):
    story.append(make_para('Existing functional coverage inventory','H1x'))
    path=ROOT/'env/i2c_coverage.svh'; txt=path.read_text()
    for m in re.finditer(r'covergroup\s+(\w+)([\s\S]*?)endgroup',txt):
        name,body=m.groups()
        cps=re.findall(r'(?:(\w+)\s*:\s*)?coverpoint\s+([^;{]+)',body)
        crosses=re.findall(r'(?:(\w+)\s*:\s*)?cross\s+([^;{]+)',body)
        story.append(make_para(name+' — sampled from '+('APB monitor' if 'apb' in name else 'bus monitor' if 'bus' in name else 'probe/feature observation'), 'H2x'))
        rows=[['Kind','Identifier / expression']]
        rows += [['Coverpoint',f'{n or "(unnamed)"}: {expr.strip()}'] for n,expr in cps]
        rows += [['Cross',f'{n or "(unnamed)"}: {expr.strip()}'] for n,expr in crosses]
        if len(rows)==1: rows.append(['Inventory','Inspect source for bins'])
        story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],width))
    story.append(make_para('Coverage closure status: No aggregate coverage report for the current source baseline was supplied. Bins are present in code; achieved/closed status remains unconfirmed.','QuoteX'))


def test_sequence_names(row):
    return ', '.join(row['seqs']) if row['seqs'] else 'No sequence object created in this test class; direct helper/raw APB or interface stimulus is used.'


def test_cards(story,width):
    rows=test_rows()
    story.append(make_para('Executable test case inventory — 37 source tests','H1x'))
    story.append(make_para('Test IDs TP-001…TP-037 are assigned in the order of `tests.list`/`docs/07_closure.md`. Each case exists as a test class in `test/i2c_tests.svh`. The sequence list is extracted from each class body; the objective and topology are transcribed from the checked-in test inventory. All tests share the base reset/configure/scenario/drain flow unless the test overrides it. SVA and coverage items are applicable candidates, not claimed hits.','Bodyx'))
    idmap={r['test']:f"TP-{r['id']:03d}" for r in rows}
    for r in rows:
        tid=idmap[r['test']]
        story.append(make_para(f"{tid} — {r['test']}",'H2x'))
        category='APB/register' if ('apb' in r['test'] or 'reg_test' in r['test'] or 'reset_test' in r['test'] or 'intr' in r['test']) else 'I2C/controller-target' if ('host' in r['test'] or 'target' in r['test'] or 'nack' in r['test'] or '10bit' in r['test'] or 'timeout' in r['test'] or 'stretch' in r['test'] or 'arb' in r['test'] or 'filter' in r['test'] or 'recovery' in r['test']) else 'FIFO / integration / stress'
        priority='P1 — core function / protocol' if r['test'] in {'i2c_smoke_test','i2c_reg_test','i2c_host_wr_test','i2c_host_rd_test','i2c_target_test','i2c_gc_10bit_test','i2c_fifo_test','i2c_recovery_test'} else 'P2 — feature / negative / corner'
        setup='; '.join(r['setup'][:6]) if r['setup'] else 'Uses base-test reset and settle; any test-specific setup is in configure_dut()/run_scenario() in the cited source.'
        flow='Source-created sequence(s): '+test_sequence_names(r)
        if not r['seqs'] and r['setup']: flow += '. Direct setup/helper calls: '+setup
        relevant=('A_PREADY_ALWAYS_HIGH, A_PSLVERR_DECODE, A_MISALIGNED_NO_ERROR, A_FMT_PUSH, A_TX_PUSH, A_RDATA_POP, A_ACQ_POP, A_W1C_CLEARS' if category=='APB/register' else 'A_PADS_NEVER_X, A_PADS_NEVER_Z, A_WIRED_AND_LOW, A_OVRD_WINS, A_RECOVERY_TAKEOVER, A_BUSY_WHILE_SCL_LOW' if 'bus' in r['test'] or 'recovery' in r['test'] or 'arb' in r['test'] else 'A_FMT_DEPTH, A_RX_DEPTH, A_TX_DEPTH, A_ACQ_DEPTH, A_*_FLAGS, A_FILTER_DEFINED (plus applicable bus properties)')
        cov='cg_apb' if category=='APB/register' else 'cg_bus, cg_probe, cg_feature; cg_intr when an interrupt is observed' if category.startswith('I2C') else 'cg_probe, cg_feature; cg_bus for bus activity'
        deviation=r['deviation'] if r['deviation'] not in ('—','-','') else 'No test-specific deviation noted in the repository test matrix.'
        items=[
          ['Field','Source-grounded plan detail'],
          ['Priority / category',priority+'; '+category+'; topology '+r['topology']],
          ['Design feature / RTL modules',r['intent']+'; see `rtl/i2c_apb_top.v`, `rtl/i2c_reg_top.v`, `rtl/i2c_core.v`, and the matching engine/FIFO module as applicable.'],
          ['Objective / rationale',r['intent']+' The test exists to make this behavior independently observable and reproducible.'],
          ['Preconditions / configuration','Base test asserts reset for 8 PCLK cycles, waits 20 settle cycles, calls configure_dut, runs scenario, then drains for 500 PCLK cycles. Mode-specific agents are selected by `dut_mode()`; details are in `test/i2c_base_test.svh` and `env/i2c_env_cfg.svh`.'],
          ['Stimulus / transaction flow',flow],
          ['Expected DUT behavior / result',r['intent']+'. The detailed expected values and edge conditions are the checks implemented by the sequence/test body; do not substitute protocol expectations that conflict with the documented RTL deviations.'],
          ['Scoreboard / pass criteria','Run must emit the base-test `: PASS (0 UVM_ERROR, 0 UVM_FATAL)` line; APB/FIFO/bus model discrepancies or test-local `uvm_error` fail the test. Applicable scoreboard stages depend on enabled environment agents and topology.'],
          ['Applicable assertion inventory (not a hit claim)',relevant+'. Full property and trigger expressions are in the VS assertion inventory and the source file.'],
          ['Coverage to observe (not a closure claim)',cov+'. Coverage is sampled from monitor transactions or explicit observed feature calls; this item must be confirmed in a coverage report.'],
          ['Known caveat / corner',deviation],
          ['Source / sequence implementation',f"`test/i2c_tests.svh` line {r['line']}; `tests.list`; sequence sources in `seq/`."],
        ]
        story.append(parse_md_table(['| '+' | '.join(items[0])+' |','|---|---|']+['| '+' | '.join(x)+' |' for x in items[1:]],width))


def candidate_scenarios(story,width):
    story.append(make_para('Candidate scenarios: applicability checked against RTL','H1x'))
    rows=[['Scenario','RTL applicability','Existing evidence / test','Remaining gap'],
      ['APB wait states','Not supported by this RTL: `PREADY` is tied high; there is no slave wait-state controller.','A_PREADY_ALWAYS_HIGH; APB SVA.','Do not create a wait-state DUT test unless RTL changes.'],
      ['Invalid / unmapped APB address','Applicable; unmapped offsets and high address bits set `PSLVERR`; high-address low-offset side effect still occurs.','TP-004 / APB SVA.','Ensure both error and side effect observed.'],
      ['Misaligned APB address','Applicable but aliased; PADDR[1:0] ignored.','TP-004 / APB SVA.','Coverage bin has unknown-bit warning; sanitize.'],
      ['Reset during APB access','Applicable; asynchronous reset and test exists.','TP-008.','Confirm setup vs access phase and post-reset access.'],
      ['Reset during active I2C transaction','Applicable; reset asynchronously clears FSMs/FIFOs/register state.','No dedicated test identified.','Gap G-11; add phase-specific injection.'],
      ['Controller read/write / repeated START','Applicable; FMT-driven controller supports data operations and repeated START.','TP-011–TP-015.','Full regression pending.'],
      ['Target address mismatch / ACK / NACK','Applicable; target supports 7-bit masks, general call, 10-bit, ACK control.','TP-017–TP-019, TP-034.','Expand mismatch/10-bit ACQ expected-content matrix.'],
      ['ACQ FIFO saturation','Applicable; target reserves STOP capacity and backpressures before ACKing data.','TP-018 saturation subscenario; owner logs pass seeds 1–5.','Retain as critical regression.'],
      ['Maximum transfer length','Controller read count zero encodes 256 bytes; supported by source.','TP-015; RX overflow TP-030.','Regression evidence pending.'],
      ['Simultaneous APB/I2C operations','Technically possible on independent APB and I2C activity in same `pclk` domain.','Random test has mixed activity; no explicit cross closure evidence supplied.','Gap G-12; deterministic overlap test recommended.'],
      ['Two-controller arbitration','Monitor/controller inputs expose arbitration/interference paths.','TP-032 checks conflict/recoverability; does not assert winner.','Confirm intended winner/policy with design owner.'],
      ['Electrical timing / pull-up / analog rise time','Not modeled by RTL behavioral logic.','Digital wired-AND bus BFM only.','Requires pad/board/system model; outside current block-level verification.']]
    story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],width))


def traceability(story,width):
    story.append(make_para('Cross-document traceability matrices','H1x'))
    reqs=[
      ('VR-01','APB access/decode/response, aliasing, error side effect','i2c_apb_err_test; i2c_apb_back2back_test'),
      ('VR-02','Register reset/access/W1C/read-only and write-only semantics','i2c_reset_test; i2c_reg_test; i2c_intr_map_test'),
      ('VR-03','PSTRB semantics and PPROT behavior','i2c_apb_strobe_test; i2c_apb_prot_test'),
      ('VR-04','Controller START/STOP, data TX/RX, restart and FMT command rules','i2c_host_wr_test; i2c_host_rd_test; i2c_rep_start_test; i2c_read_256_test'),
      ('VR-05','Target 7-bit/general-call/10-bit address, ACK, receive capture','i2c_target_test; i2c_gc_10bit_test'),
      ('VR-06','ACQ STOP retention/reservation under backpressure','i2c_gc_10bit_test (directed saturation subscenario)'),
      ('VR-07','FIFO flags/depth/flush/overflow and data ordering','i2c_fifo_test; i2c_rx_overflow_test'),
      ('VR-08','Interrupt map, masking, W1C and count behavior','i2c_intr_test; i2c_intr_map_test; i2c_nack_test'),
      ('VR-09','Stretch, timeout and ACK-control behavior','i2c_stretch_test; i2c_bus_timeout_test; i2c_host_timeout_test; i2c_tgt_timeout_test; i2c_ack_ctrl_test; i2c_tx_stretch_ctrl_test'),
      ('VR-10','Bus faults, arbitration, filter, override and recovery','i2c_arb_test; i2c_sda_unstable_test; i2c_filter_test; i2c_ovrd_llpbk_test; i2c_recovery_test'),
      ('VR-11','DMA request threshold and enable semantics end-to-end','No dedicated DMA consumer/scoreboard test identified; DMA output coverage exists, closure gap'),
      ('VR-12','Long randomized and concurrent interactions','i2c_random_test; current run coverage not reported'),
    ]
    drows=[['Design feature','RTL implementation','Verification requirement','Test ID / status','Assertion / coverage']]
    mapping={
      'APB':('rtl/i2c_reg_top.v','A_PSLVERR_DECODE / cg_apb'),
      'Register':('rtl/i2c_reg_top.v','A_W1C_CLEARS / cg_apb'),
      'PSTRB':('rtl/i2c_reg_top.v','A_FMT_PUSH / cg_apb'),
      'Controller':('rtl/i2c_controller_fsm.v','A_PADS_NEVER_X / cg_bus'),
      'Target':('rtl/i2c_target_fsm.v','A_WIRED_AND_LOW / cg_bus'),
      'ACQ':('rtl/i2c_target_fsm.v','A_ACQ_DEPTH / cg_probe'),
      'FIFO':('rtl/i2c_fifo.v','A_*_DEPTH / cg_probe'),
      'Interrupt':('rtl/i2c_reg_top.v','A_INTR_IS_MASKED / cg_intr'),
      'Stretch':('rtl/i2c_target_fsm.v','A_BUSY_WHILE_SCL_LOW / cg_bus'),
      'Bus':('rtl/i2c_bus_monitor.v','A_RECOVERY_TAKEOVER / cg_feature'),
      'DMA':('rtl/i2c_core.v','No dedicated assertion / cg_feature'),
      'Random':('rtl/i2c_core.v','all monitors / all groups'),
    }
    for rid,desc,tests in reqs:
      key=next((k for k in mapping if k.lower() in desc.lower()),'APB')
      module,assertcov=mapping[key]
      test_ids=', '.join(idmap for idmap,name in ((f"TP-{r['id']:03d}",r['test']) for r in test_rows()) if name in tests)
      if not test_ids:test_ids='Gap / no executable test identified'
      drows.append([desc,module,rid+': '+desc,test_ids+'; sim status: target five-seed evidence only for TP-018, otherwise not supplied post-fix',assertcov])
    story.append(parse_md_table(['| '+' | '.join(drows[0])+' |','|---|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in drows[1:]],width))
    story.append(make_para('Requirement-to-test traceability','H2x'))
    rows=[['Requirement ID','Requirement','Test IDs','Expected result','Status']]
    for rid,desc,tests in reqs:
      ids=', '.join(f"TP-{r['id']:03d}" for r in test_rows() if r['test'] in tests)
      status='Implemented test present' if ids else 'Verification gap'
      if rid=='VR-06': status='Targeted test present; user log passes seeds 1–5'
      if rid=='VR-11': status='Gap — request pin coverage only; end-to-end behavior not shown'
      rows.append([rid,desc,ids or '—','Expected result is documented in test card/source checks; no unreported simulation results are inferred.',status])
    story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],width))
    story.append(make_para('Verification gap matrix','H2x'))
    gaps=[
      ['G-01','Full post-fix regression not supplied','Residual cross-test regression risk','Run current 37-test/58-run matrix on Questa and archive summary','High'],
      ['G-02','DMA request source/data-flow not end-to-end checked with consumer','Enable/threshold or simultaneous-host-target routing may regress','Add DMA pin scoreboard plus enable/threshold/both-engine tests','High'],
      ['G-03','10-bit target model / general bus monitor may not provide independent transaction-level decode','10-bit checks rely on directed test and register/FIFO observations','Extend monitor/reference model for 10-bit header + repeated-start phases','Medium'],
      ['G-04','ACQ contents outside directed normal/selected cases lack broad independent model coverage','Marker ordering/drop behavior may escape general scoreboard','Extend ACQ expected queue model for NACK/RESTART/timeout and stress modes','High'],
      ['G-05','Coverage closure report/waivers absent','Cannot prove bins or code coverage closure','Run COVER regression, inspect unreachable bins, approve documented waivers','High'],
      ['G-06','Reset release is asynchronous in RTL; no internal deassert synchronizer','Integration metastability/reset-release risk is outside digital simulation proof','Confirm SoC reset strategy or add synchronized deassertion if required','Medium'],
      ['G-07','Several event details intentionally test recoverability rather than exact value','Uncertain event condition may be under-specified','Clarify expected semantics with design owner and add exact checks','Medium'],
      ['G-08','APB high-address access can have side effect while PSLVERR is asserted; PSTRB masking clears unstrobed fields','Potential software/system integration surprises','Confirm intended contract or change RTL/spec; retain regression tests','High'],
      ['G-09','UVM monitor/test race and simulator portability beyond reported Questa version','No cross-simulator evidence','Run VCS/other supported flow and review sampling regions on failures','Low'],
      ['G-10','Coverage model has an `any_misaligned` bin warning when tuple includes X/Z','Coverage bin is dropped; not a functional failure','Sanitize/ignore X in the coverpoint and rerun coverage','Low'],
      ['G-11','No dedicated reset-during-active-I2C-transaction case identified','Mid-transaction reset recovery and FIFO/event cleanup may be unverified','Add controller- and target-side reset injection at address/data/stretch phases','Medium'],
      ['G-12','No explicit APB/I2C overlap coverage closure evidence','CSR updates concurrent with bus activity may expose ordering issues','Add deterministic concurrent sequence and cross APB CSR operation with I2C FSM/state','Medium'],
    ]
    story.append(parse_md_table(['| Gap ID | Missing / incomplete capability | Risk | Recommended action | Priority |','|---|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in gaps],width))


def add_module_hierarchy(story):
    story.extend([make_para('Source-derived hierarchy diagram','H2x'),design_diagram(),Spacer(1,5)])


def build_design():
    path=OUT/'BMS_Design_Specification.pdf'
    doc=IndustryDoc(str(path),'DESIGN SPECIFICATION','BMS Design Specification')
    story=[]
    cover_story(story,'Design Specification','APB-programmed I2C controller/target IP — source-of-truth architecture and behavior','BMS-DS-001','Synthesizable RTL under `TB_UVM/rtl/`, its interfaces, registers, timing, FSMs, dataflow, limitations and risks.','RTL behavior is documented from source; broader simulation sign-off remains pending. Current targeted Questa evidence is reported separately in the validation section.')
    story.extend(toc_story())
    story.append(make_para('Audit summary and feature inventory','H1x'))
    story.append(make_para('Repository audit covered the tracked hierarchy (97 files under TB_UVM excluding stored logs), all nine synthesizable Verilog modules, top/testbench connectivity, CSR decode, UVM/sequence/test sources, assertions, coverage, filelists, scripts and CI configuration. The DUT is a single-clock APB4-programmed I2C block with controller and target engines, 4 × 64-entry FIFOs, filter, bus monitor/recovery, interrupts and DMA request outputs. Source evidence does not imply all functions have full verification closure.','Bodyx'))
    story.append(parse_md_table(['| Inventory item | Source-grounded finding |','|---|---|',
      '| Implemented | Controller/master, target/slave, APB register file, four FIFOs, programmable timing, glitch filter, open-drain output convention, stretch/timeout paths, bus monitor/recovery, interrupt outputs, DMA request outputs. |',
      '| Source-verifiable but incompletely verified | DMA request policy, some interrupt event conditions, selected bus arbitration/recovery corners, broad ACQ annotation matrix. |',
      '| Known limitation / stub | ALERT_TEST has no functional sender/effect; PPROT is unused; FIFO memories are uninitialized; FMT/TX overflows have no dedicated interrupt; no reset synchronizer. |',
      '| Not confirmed | System-level pad-cell electrical implementation, external pullups, target DMA integration/ownership, required timing/frequency envelope, intended semantics for documented RTL deviations. |'],W-2*MARGIN))
    add_module_hierarchy(story)
    apb_d,i2c_d=apb_i2c_timing_diagrams()
    story.extend([make_para('APB and I2C interface timing/transaction diagrams','H1x'),apb_d,Spacer(1,6),i2c_d,PageBreak()])
    for flow in fsm_flow_diagrams():
        story.extend([flow,Spacer(1,7)])
    add_markdown(story,source_sections('docs/01_rtl_analysis.md','## 1. RTL hierarchy and connectivity'),W-2*MARGIN)
    ral_text=read('docs/05_ral.md')
    ral_start=ral_text.find('## 2. Register map as modelled')
    ral_end=ral_text.find('## 3. Field access semantics used')
    if ral_start >= 0 and ral_end > ral_start:
        story.append(make_para('Complete RAL field layout — 107 named fields','H1x'))
        add_markdown(story,ral_text[ral_start:ral_end],W-2*MARGIN)
    module_port_section(story,W-2*MARGIN)
    state_summary_tables(story,W-2*MARGIN)
    story.append(make_para('Design-to-verification source traceability','H1x'))
    rows=[['Feature','RTL module(s)','Key source evidence','Verification component / tests']]
    feats=[('APB decode + 36 CSRs','i2c_reg_top','i2c_reg_top.v: APB decode, CSR always blocks','APB agent, RAL, APB SVA; i2c_reg_test / i2c_apb_err_test'),('Controller transactions','i2c_controller_fsm','state_q and FMT FIFO control','i2c_ctrl_ref_model; host read/write/restart tests'),('Target receive + ACQ annotations','i2c_target_fsm','target FSM; ACQ reservation and STOP path','target model/scoreboard, i2c_gc_10bit_test'),('FIFO storage + flags','i2c_fifo / i2c_core','four FIFO instances, levels/status','i2c_fifo_ref_model and state SVA'),('Filtering','i2c_input_filter / i2c_core','2FF synchronizer + selectable stable-cycle threshold','i2c_filter_test; filter-related coverage/SVA'),('Bus ownership + recovery','i2c_bus_monitor / i2c_bus_recovery','bus-free state; 9-pulse state machine','i2c_recovery_test; bus/state SVA'),('Interrupt + DMA outputs','i2c_reg_top / i2c_core','intr mask/combined and threshold enables','intr tests; DMA request coverage (end-to-end gap)')]
    rows += [list(r) for r in feats]
    story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],W-2*MARGIN))
    story.append(make_para('Update to older audit notes: this document reflects the current merged ACQ behavior. The target reserves capacity for the transaction STOP, defers the 10-bit START/RESTART enqueue until address ACK/capacity approval, and omits only the optional NACK-byte annotation when it would consume the reserved STOP slot. This supersedes earlier notes in the repository that described STOP/NACK markers as generically droppable.','QuoteX'))
    story.append(make_para('Validation evidence and status','H1x'))
    story.append(parse_md_table(['| Evidence | Result | Scope / qualification |','|---|---|---|','| Source audit | Nine RTL modules, top-level ports/connectivity, 36 CSRs/107 fields, three primary RTL FSMs, UVM hierarchy and scripts inspected. | Source review only; claims tied to RTL or TB file references. |','| Static consistency | 252 checks pass in current workspace. | Script: `TB_UVM/scripts/check_consistency.py`. |','| Questa 2024.1 compile | Owner-provided log: UVM 1.2, RTL and testbench compile with zero errors and zero compiler warnings. | User-run Windows environment. |','| Targeted behavior | `i2c_gc_10bit_test` seeds 1–5 pass; each has 0 UVM_ERROR and 0 UVM_FATAL. | User-provided logs; covers 10-bit START and ACQ saturation/retained STOP directed checks. |','| Coverage warnings | Two Questa coverage warnings: unknown bits in `any_misaligned` bin; UVM report warning count 0. | Coverage bin omitted; not evidence of functional error. |','| Full regression / coverage closure | Not supplied. | Must not be claimed. |'],W-2*MARGIN))
    story.append(make_para('Acronyms and terminology','H1x'))
    story.append(parse_md_table(['| Term | Meaning |','|---|---|','| APB | Advanced Peripheral Bus, register-programming interface. |','| I2C | Two-wire serial interface using SCL and SDA. |','| CSR / RAL | Control/status register / UVM register abstraction layer. |','| FMT / ACQ | Controller command FIFO / target annotation FIFO. |','| FWFT | First-word-fall-through FIFO. |','| PCLK | APB and core functional clock (`pclk_i`). |','| STOP reserve | ACQ capacity held for the target transaction terminal marker. |'],W-2*MARGIN))
    doc.multiBuild(story)
    return path


def build_vs():
    path=OUT/'BMS_Verification_Specification.pdf'
    doc=IndustryDoc(str(path),'VERIFICATION SPECIFICATION','BMS Verification Specification')
    story=[]
    cover_story(story,'Verification Specification','UVM 1.2 environment, checking architecture, assertion inventory and coverage model','BMS-VS-001','Existing verification environment in `TB_UVM/if`, `env`, `seq`, `test`, `sva`, `pkg`, `top` and simulator scripts. Recommendations are labeled as gaps.','Questa compile and the targeted general-call/10-bit test are verified from user-provided logs for seeds 1–5. Full-regression and coverage closure are not established.')
    story.extend(toc_story())
    story.append(make_para('Verification objectives and scope','H1x'))
    story.append(make_para('The environment applies UVM 1.2 with active APB stimulus, selectable external I2C controller/target partner BFMs, a resolved wired-AND bus monitor, optional internal probe monitor, RAL/predictor, three-stage scoreboard, functional coverage and externally bound SVA. The objective is transaction-level checking of CSR behavior, FIFO effects, controller/target bus behavior, and selected pin/FSM invariants.','Bodyx'))
    story.append(make_para('The source tree includes 37 test classes, but test existence is not closure. The current user-provided Questa logs demonstrate compile success and five targeted passes for `i2c_gc_10bit_test`; the other tests, assertion coverage, functional-coverage closure, and code coverage are unconfirmed for this baseline.','QuoteX'))
    story.append(make_para('Testbench architecture','H1x')); story.append(uvm_diagram()); story.append(Spacer(1,5))
    add_markdown(story,source_sections('docs/02_verification_plan.md','## 2. Signal-level connection map'),W-2*MARGIN)
    add_markdown(story,source_sections('docs/06_env.md','## 1. Files'),W-2*MARGIN)
    story.append(make_para('Component and type inventory from source','H1x'))
    inv=class_inventory()
    story.append(make_para(f"Parsed {len(inv)} UVM class declarations in env/seq/test sources. The list is source inventory, not an assertion that every component is instantiated in every topology.",'Bodyx'))
    rows=[['Class','Extends','Source file']]+[list(r) for r in inv]
    story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],W-2*MARGIN))
    transaction_and_sequence_inventory(story,W-2*MARGIN)
    story.append(make_para('Existing assertion inventory','H1x')); assertion_inventory(story,W-2*MARGIN)
    story.append(make_para('Existing functional coverage inventory','H1x')); coverage_inventory(story,W-2*MARGIN)
    story.append(make_para('Recommended additions — explicitly not implemented assertions','H1x'))
    rec_assert=[['Recommendation','Proposed property intent','Rationale'],['APB_SETUP_STABLE','After setup, PSEL/PADDR/PWRITE/PWDATA/PSTRB remain stable through access completion.','Protocol stability; current implementation has fixed PREADY but no general stability property.'],['RESET_CLEAN','After reset assertion and release, state/output/FIFO levels take the specified idle values with safe release synchronization at integration boundary.','No internal reset synchronizer; reset outputs are asynchronous at the RTL.'],['FSM_LEGAL','Controller and target state_q remain in enumerated legal encodings.','Current state SVA constrains recovery FSM only.'],['VALID_READY_STABLE','FIFO request/data payload remains stable while backpressured; accepted request retires exactly once.','Protects target ACQ reserve and all FIFO handshakes.'],['ACQ_STOP_RESERVE','Accepted target transaction retains capacity for STOP; no ACKed byte can consume terminal reserve.','Direct invariant for O5 behavior.'],['TIMEOUT_PROGRESS','If configured timeout elapses under stated hold condition, timeout event occurs and engine returns to a terminal/recoverable state.','Detects deadlock and off-by-one timeouts.'],['DATA_INTEGRITY','For each acknowledged byte, bus/expected queue and FIFO payload preserve the same byte and ordering.','Strengthens data-path assertion closure.']]
    story.append(parse_md_table(['| '+' | '.join(rec_assert[0])+' |','|---|---|---|']+['| '+' | '.join(r)+' |' for r in rec_assert[1:]],W-2*MARGIN))
    story.append(make_para('Recommended functional coverage — not currently claimed closed','H1x'))
    rec_cov=[['Coverage item','Suggested bins/cross','Reason / closure evidence'],['APB register semantics','All decoded addresses × read/write × access class; RW/RO/WO/W1C/RC × operation; high address × side effect.','Prove all CSR operation classes; obtain UCDB hit report.'],['I2C transfer lengths','0/1/2/boundary/maximum (256) bytes × direction × STOP/RCONT.','Boundary and transfer-continuation coverage.'],['Target addressing','7-bit exact/masked/mismatch, general call, 10-bit write/read/repeated-start × ACK/NACK.','Address match and 10-bit sequencing closure.'],['Protocol markers','START/RESTART/STOP × direction × data count × ACK outcome.','Marker/transaction termination completeness.'],['Error and timeout','NACK address/data × timeout type × timeout enabled/value class × recovery path.','Separate expected errors and recovery behavior.'],['Reset and concurrency','Reset phase (idle/address/data/stretched/APB setup/access) × active role; APB activity × I2C state.','Explicit reset and overlap closure; sample from monitors.'],['FSM transitions','Every legal state edge for controller/target/recovery; transition crosses with success/error branch.','State bin reachability does not establish transition coverage.'],['FIFO boundary','Level 0/1/62/63/64 × push/pop/flush/backpressure/marker kind.','Boundary closure, especially ACQ STOP reservation.']]
    story.append(parse_md_table(['| '+' | '.join(rec_cov[0])+' |','|---|---|---|']+['| '+' | '.join(r)+' |' for r in rec_cov[1:]],W-2*MARGIN))
    story.append(make_para('Verification gaps and recommendations','H1x'))
    gaps=[['V-G1','Full regression not run after merged ACQ/10-bit correction','High','Run `questa\\win\\regress.bat`; archive `logs\\regress_summary.csv` and per-test logs.'],['V-G2','No end-to-end DMA receiver/sink checker','High','Drive and check DMA requests versus enable/threshold/FIFO level and host/target mode.'],['V-G3','ACQ reference-model coverage is partial; marker content is checked in directed sequences, not uniformly modeled','High','Extend queue-based expected ACQ model for RESTART, NACK, NACK_STOP, timeout, saturation.'],['V-G4','No current coverage database/closure report','High','Run `compile.bat COVER`, regression, `coverage.bat`; triage unreachable bins.'],['V-G5','No SoC-level electrical pad/pull-up model or analog rise-time model','Medium','Keep digital bus model open-drain; integrate pad/RC assumptions at system level.'],['V-G6','Some event tests assert recoverability or log observations rather than exact event semantics','Medium','Resolve ambiguous design contracts and strengthen expected-value checks.'],['V-G7','Coverage warning on unknown-valued `any_misaligned` class bin','Low','Sanitize four-state classification or explicitly ignore unknowns and review coverage semantics.']]
    story.append(parse_md_table(['| Gap ID | Limitation | Priority | Recommended action |','|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in gaps],W-2*MARGIN))
    story.append(make_para('Acronyms and terminology','H1x'))
    story.append(parse_md_table(['| Term | Meaning |','|---|---|','| APB | Advanced Peripheral Bus, programmed CSR interface. |','| I2C | Two-wire serial bus; open-drain SCL/SDA. |','| UVM / RAL | Universal Verification Methodology / Register Abstraction Layer. |','| BFM | Bus functional model. |','| ACQ / FMT | Target receive-annotation FIFO / controller format-command FIFO. |','| SVA | SystemVerilog Assertions. |','| FWFT | First-word fall-through FIFO read data. |','| O5 | ACQ FIFO STOP-retention/reservation behavior addressed by current RTL and tests. |'],W-2*MARGIN))
    doc.multiBuild(story)
    return path


def build_tp():
    path=OUT/'BMS_Verification_Test_Plan.pdf'
    doc=IndustryDoc(str(path),'VERIFICATION TEST PLAN','BMS Verification Test Plan')
    story=[]
    cover_story(story,'Verification Test Plan','Feature-based executable test inventory, traceability, regression and closure criteria','BMS-TP-001','Existing 37 UVM test classes plus explicit candidate gaps. Each test card refers to the source implementation and distinguishes present tests from demonstrated runs.','TP-018 (`i2c_gc_10bit_test`) passes seeds 1–5 per owner-provided Questa 2024.1 logs; all other current-baseline tests and full regression remain unverified.')
    story.extend(toc_story())
    story.append(make_para('Verification strategy and execution model','H1x'))
    story.append(make_para('Use layered testing: (1) static/source consistency, (2) RTL-only directed prechecks where an Icarus tool is available, (3) UVM directed tests, (4) negative/boundary tests, (5) seeded randomized regression and clock sweeps, and (6) coverage/assertion closure. The testbench base test applies reset, settles, configures registers, runs its scenario, then drains for scoreboard resolution.','Bodyx'))
    story.append(parse_md_table(['| Regression tier | Existing command / method | Pass criterion | Status in evidence supplied |','|---|---|---|---|','| Static | `python3 scripts/check_consistency.py` | zero checker failures | 252 checks pass in current workspace. |','| Single smoke | `questa\\win\\run.bat i2c_smoke_test 1` | `: PASS (0 UVM_ERROR, 0 UVM_FATAL)` | Compile succeeded in provided logs; no current smoke log supplied. |','| Feature directed | `run.bat <test> <seed>` | PASS line plus no errors/fatals | `i2c_gc_10bit_test` seeds 1–5 pass. |','| Full standard matrix | `questa\\win\\regress.bat` | all 58 configured runs pass | Pending after this baseline. |','| Coverage | `compile.bat COVER`, run COVER-enabled regression, `coverage.bat` | reviewed closure report/waivers | No aggregate report supplied. |'],W-2*MARGIN))
    story.append(make_para('Feature verification matrix','H1x'))
    feature=[['Feature ID','Feature','Design module','Verification method','Test ID(s)','Assertion / coverage']]
    fmap=[('F-01','APB protocol/decode, waits/errors','i2c_reg_top','APB transactions, invalid/high/misaligned address, W1C/side effect','TP-004, TP-007','APB SVA / cg_apb'),('F-02','CSR access/reset and field semantics','i2c_reg_top','RAL reset, mirror, access-policy, bit-bash','TP-002, TP-003','A_PRDATA_KNOWN / cg_apb'),('F-03','PSTRB and PPROT behavior','i2c_reg_top','all strobes and all PPROT values; actual implementation is tested','TP-005, TP-006','A_FMT_PUSH / cg_apb'),('F-04','Controller FMT -> bus TX/RX, START/STOP','i2c_controller_fsm','peer target, bus monitor, FMT reference model','TP-011, TP-012, TP-015','bus SVA / cg_bus'),('F-05','Repeated START/NACK recovery','i2c_controller_fsm','directed sequences with expected completion/halt behavior','TP-013, TP-014, TP-020','bus SVA / cg_bus + cg_feature'),('F-06','Target match, GC, 10-bit and ACQ markers','i2c_target_fsm','external controller and directed ACQDATA checks','TP-017, TP-018','pad/state SVA / cg_bus + cg_probe'),('F-07','ACQ STOP capacity reservation/backpressure','i2c_target_fsm + i2c_fifo','directed saturation and retained STOP checks','TP-018','A_ACQ_DEPTH / probe state/level; pass seeds 1–5 supplied'),('F-08','TX/RX/FMT/ACQ FIFO flags and overflow','i2c_fifo + i2c_core','FIFO operations, full, reset/flush, 66-byte RX overflow','TP-029, TP-030','FIFO SVA / cg_probe'),('F-09','Interrupt source/mask/W1C','i2c_reg_top + i2c_core','map all 15 sources, mask, clear and count','TP-009, TP-010, TP-019','A_INTR_IS_MASKED, A_INTR_COMBINED / cg_intr'),('F-10','Timeout/stretch/ACK control','controller/target FSMs','stretch peers, held-low, NACK/timeout and credit tests','TP-019, TP-022–TP-028','bus SVA / cg_feature'),('F-11','Override, arbitration, filter and recovery','i2c_core + monitor/recovery/filter','fault injection and state recovery','TP-031–TP-036','bus/state SVA / cg_bus + cg_feature'),('F-12','DMA request outputs','i2c_core','monitor/request observation; no sink/reference end-to-end test found','Gap; no dedicated test class','cg_feature only; closure gap'),('F-13','Random integration','all active modules','seeded loopback plus APB traffic','TP-037','all monitor coverage; regression pending')]
    feature += [list(x) for x in fmap]
    story.append(parse_md_table(['| '+' | '.join(feature[0])+' |','|---|---|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in feature[1:]],W-2*MARGIN))
    test_cards(story,W-2*MARGIN)
    candidate_scenarios(story,W-2*MARGIN)
    traceability(story,W-2*MARGIN)
    story.append(make_para('Sequence implementation guide and actual API example','H1x'))
    story.append(make_para('Sequence APIs present in the repository are the APB sequences in `seq/apb_sequences.svh`, controller transfer sequences in `seq/i2c_controller_sequences.svh`, reactive-target commands in `seq/i2c_target_sequences.svh`, RAL sequences in `seq/i2c_reg_sequences.svh`, reusable virtual-sequence helpers in `seq/i2c_base_vseq.svh`, and scenario sequences in `seq/i2c_vseqs.svh`. The virtual sequencer exposes `apb_sqr`, `ctrl_sqr`, `tgt_sqr`, `ral`, `cfg`, `sb` and `apb_vif`; a sequence must use only handles valid in its selected topology.','Bodyx'))
    story.append(Preformatted('''// Exact call pattern used by i2c_smoke_test in test/i2c_tests.svh:
lb = i2c_loopback_vseq::type_id::create("loopback");
lb.num_bytes = 2;
lb.start(vsqr);

// Actual i2c_loopback_vseq actions include:
program_timing();
flush_all_fifos();
program_target_id(my_addr, 7'h7F);
set_loopback(1);
enable_controller(1);
enable_target(1);
cmd_start_read(my_addr);
cmd_read_bytes(num_bytes, .stop(1'b1), .nakok(1'b1));
wait_controller_idle(poll_cycles, ok);''',styles['CodeX'],maxLineLength=120,splitChars=' \t,;'))
    story.append(make_para('This example is source-copied from the class/test flow. It illustrates the actual virtual sequence and helper names; do not use invented APIs. The transaction item `i2c_xfer` fields and constraints are in `env/i2c_item.svh`; `apb_seq_item` fields/constraints are in `env/apb_seq_item.svh`; `i2c_tgt_cmd` is in `env/i2c_item.svh`.','Bodyx'))
    story.append(make_para('Test-to-coverage mapping','H1x'))
    rows=[['Test family','APB coverage','I2C bus coverage','FSM/probe coverage','Error / feature coverage','Cross coverage']]
    rows += [
      ['TP-001–008 register/reset','cg_apb: direction, register, strobe, decode, PSLVERR','— except loopback smoke','cg_probe: levels/flags if sampled','cg_feature for selected observed actions','cg_apb crosses direction × class and register × direction'],
      ['TP-009–010 interrupt','cg_apb for RAL/APB writes','loopback bus only when transaction occurs','probe state/levels','cg_intr; cg_feature event','SVA covers for intr live/all-source'],
      ['TP-011–016 controller','APB config/FMT writes','cg_bus: START/STOP/ADDR/DATA/ACK/NACK/stretch','controller state and FIFO levels','cg_feature for timeout/illegal cases','cg_bus symbol × ACK and symbol × direction'],
      ['TP-017–028 target/timeout','APB setup and TXDATA/ACQDATA','cg_bus from resolved bus monitor','target FSM state, TX/ACQ flags','cg_feature for GC/10-bit/timeout/ACK control','cg_probe state × state and level crosses'],
      ['TP-029–030 FIFO','APB FIFO access/strobes','bus events for overflow transfer','FIFO levels/full/empty','cg_feature FIFO_FULL/overflow','cg_probe state/level crosses'],
      ['TP-031–036 bus/filter/recovery','APB controls','resolved bus symbols/stretch','filtered pin and recovery state','cg_feature override/recovery/arbitration','SVA cover events; no claim of closure'],
      ['TP-037 random','random APB subset','loopback symbols','probe states/levels','sampled feature/error IDs','all defined legal crosses']]
    story.append(parse_md_table(['| '+' | '.join(rows[0])+' |','|---|---|---|---|---|---|']+['| '+' | '.join(r)+' |' for r in rows[1:]],W-2*MARGIN))
    story.append(make_para('Regression ordering, seeds, and closure','H1x'))
    story.append(make_para('Recommended sequence: static consistency → compile → smoke → reset/register/APB → controller/target directed → FIFO/interrupt/timeout/error recovery → random seeds → configured clock sweep → coverage merge/report. Run individual failures by the exact test and seed; preserve each log and the summary CSV. Repository scripts use the current test list and base-test PASS line rather than trusting only simulator exit status.','Bodyx'))
    story.append(Preformatted(''':: Windows Command Prompt, from TB_UVM\\questa\\win
compile.bat
run.bat i2c_smoke_test 1
run.bat i2c_gc_10bit_test 1
regress.bat

:: PowerShell, run the targeted test for five reproducible seeds
1..5 | ForEach-Object {
    .\\run.bat i2c_gc_10bit_test $_
    if ($LASTEXITCODE -ne 0) { throw "Test failed for seed $_" }
}

:: Coverage flow documented by the repository
compile.bat COVER
run.bat i2c_reg_test 1 BATCH 100 COVER
coverage.bat''',styles['CodeX'],maxLineLength=120,splitChars=' \t,;'))
    story.append(parse_md_table(['| Closure item | Acceptance criterion | Current state |','|---|---|---|','| Static source checks | no consistency checker failures | 252 checks pass in authoring workspace. |','| Compile | UVM 1.2 package, RTL and TB compile without errors | Owner log: pass, zero errors/warnings. |','| Mandatory targeted function | 10-bit/GC and ACQ STOP reservation work | `i2c_gc_10bit_test` seeds 1–5 pass per owner logs. |','| Full regression | all tests in `tests.list` and configured matrix pass | Pending. |','| Assertion closure | no unexpected assertion failures; relevant covers reviewed | No aggregate assertion/cover report provided. |','| Functional/code coverage | targets agreed, unreachable bins waived and reviewed | No closure report provided; do not claim percentage. |','| Traceability | every important feature has a requirement and test or explicit gap | Matrices included above; DMA and other gaps identified. |'],W-2*MARGIN))
    story.append(make_para('Acronyms and terminology','H1x'))
    story.append(parse_md_table(['| Term | Meaning |','|---|---|','| DUT | Design under test (`i2c_apb_top`). |','| APB / CSR | Advanced Peripheral Bus / control-status register. |','| I2C | Two-wire serial bus using SCL/SDA. |','| UVM / RAL | Universal Verification Methodology / Register Abstraction Layer. |','| BFM | Bus functional model. |','| FMT / ACQ | Controller format-command FIFO / target receive-annotation FIFO. |','| SVA / UCDB | SystemVerilog Assertions / Questa coverage database. |','| P1/P2 | Recommended verification priority labels in this plan, not existing project severity codes. |'],W-2*MARGIN))
    doc.multiBuild(story)
    return path


def main():
    outputs=[build_design(),build_vs(),build_tp()]
    for p in outputs:
        print(f'{p} ({p.stat().st_size} bytes)')

if __name__=='__main__': main()
