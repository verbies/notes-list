#!/usr/bin/env python3
"""Rebuild web/vendor/icons.css with only the Tabler icons the app uses.

Run after adding a new `ti-...` icon to web/index.html:
    pip install fonttools brotli
    python3 tools/subset-icons.py
"""
import base64, io, pathlib, re
from fontTools import subset
from fontTools.ttLib import TTFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / 'tools' / 'tabler-src'
html = (ROOT / 'web' / 'index.html').read_text()
css = (SRC / 'tabler-icons-outline.min.css').read_text()

# Icons built from template strings in the script, which a plain search can't see
EXTRA = {'player-pause', 'player-play', 'alert-circle', 'clock', 'arrow-back-up', 'check'}
names = {m for m in re.findall(r'\bti-([a-z0-9-]+)', html) if not m.endswith('-')} | EXTRA

rules, codepoints = [], []
for n in sorted(names):
    m = re.search(r'\.ti-' + re.escape(n) + r':before\{content:"\\([0-9a-f]+)"\}', css)
    if not m:
        raise SystemExit(f'Unknown icon: ti-{n}')
    rules.append(f'.ti-{n}:before{{content:"\\{m.group(1)}"}}')
    codepoints.append(int(m.group(1), 16))

font = TTFont(SRC / 'tabler-icons-outline.woff2')
# The ligature tables in this release don't parse and aren't needed for class-based icons
for tag in ('GSUB', 'GPOS', 'GDEF'):
    if tag in font:
        del font[tag]
opts = subset.Options(); opts.flavor = 'woff2'; opts.layout_features = []; opts.notdef_outline = True
sub = subset.Subsetter(opts); sub.populate(unicodes=codepoints); sub.subset(font)
# This release stores a left side bearing of 0 for every glyph while the outlines start further in,
# so browsers shift each icon left. Match each bearing to its outline so icons sit centered.
glyf, hmtx = font['glyf'], font['hmtx']
for name in font.getGlyphOrder():
    g = glyf[name]
    if g.numberOfContours:
        g.recalcBounds(glyf)
        hmtx[name] = (hmtx[name][0], g.xMin)
buf = io.BytesIO(); font.flavor = 'woff2'; font.save(buf)
b64 = base64.b64encode(buf.getvalue()).decode()

base = re.search(r'\.ti\{[^}]*\}', css).group(0)
out = (f'/* Tabler Icons 3.19.0 (MIT), subset to {len(names)} icons by tools/subset-icons.py */\n'
       f'@font-face{{font-family:"tabler-icons-outline";font-style:normal;font-weight:400;font-display:block;'
       f'src:url(data:font/woff2;base64,{b64}) format("woff2")}}\n{base}\n' + '\n'.join(rules) + '\n')
dst = ROOT / 'web' / 'vendor' / 'icons.css'
dst.parent.mkdir(exist_ok=True); dst.write_text(out)
print(f'{len(names)} icons, {len(out)//1024} KB -> {dst.relative_to(ROOT)}')
