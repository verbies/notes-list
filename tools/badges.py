#!/usr/bin/env python3
"""Draws the flat task badges as SVG symbols (16x16 grid) and writes them
between the <!--BADGES--> markers in web/index.html.

    pip install shapely
    python3 tools/badges.py
"""
import math, pathlib
from shapely.geometry import Polygon, LineString, Point, box
from shapely.ops import unary_union
from shapely import affinity

R = dict(cap_style='round', join_style='round')

def rbox(x0, y0, x1, y1, r):
    return box(x0 + r, y0 + r, x1 - r, y1 - r).buffer(r, resolution=16)

def soften(g, r=0.35):
    return g.buffer(-r, join_style='round').buffer(r, join_style='round', resolution=16)

def drop(x, y, s=1.0):
    tip = Polygon([(x - .62 * s, y + .25 * s), (x, y - 1.05 * s), (x + .62 * s, y + .25 * s)])
    return unary_union([Point(x, y + .45 * s).buffer(.72 * s, resolution=16), tip])

def tile():
    return rbox(0.4, 0.4, 15.6, 15.6, 3.6)

B = {}

# Charge: lightning bolt
B['charge'] = soften(Polygon([(9.6, .7), (3.0, 9.3), (7.3, 9.3), (6.3, 15.3), (13.0, 6.5), (8.7, 6.5)]), .3)

# Shower: head on an arm with water falling
head = Polygon([(1.9 + 12.2 * i / 40, 7.6 - 4.3 * math.sin(math.pi * i / 40)) for i in range(41)])
arm = LineString([(8, 3.6), (8, 1.9), (12.8, 1.9)]).buffer(.85, **R)
drops = [drop(4.3, 11.2, 1.45), drop(8, 12.4, 1.45), drop(11.7, 11.2, 1.45)]
B['shower'] = unary_union([soften(head, .25), arm] + drops)

# Photos: t-shirt on a hanger
hook = LineString([(8 + 1.15 * math.cos(math.radians(a)), 2.5 + 1.15 * math.sin(math.radians(a)))
                   for a in range(160, 400, 10)] + [(8.0, 4.4)]).buffer(.48, **R)
shoulders = LineString([(1.6, 8.0), (8, 4.6), (14.4, 8.0)]).buffer(.55, **R)
shirt = soften(Polygon([(5.3, 7.6), (2.0, 9.3), (3.0, 11.7), (4.5, 11.0), (4.5, 15.3), (11.5, 15.3),
                        (11.5, 11.0), (13.0, 11.7), (14.0, 9.3), (10.7, 7.6), (9.7, 8.7), (8, 9.2), (6.3, 8.7)]), .3)
B['photos'] = unary_union([hook, shoulders, shirt])

# Depop: rounded tile with a hollow geometric "d"
stem = box(9.5, 2.5, 12.7, 13.5)
bowl = unary_union([box(7.2, 5.9, 12.7, 13.5), Point(7.2, 9.7).buffer(3.8, resolution=24)])
counter = unary_union([box(7.2, 8.5, 9.5, 10.9), Point(7.2, 9.7).buffer(1.2, resolution=16)])
d = soften(unary_union([stem, bowl]), .25).difference(counter)
B['depop'] = tile().difference(d)

# Vinted: same tile with a hollow rounded "v" whose right arm curves up like the logo
pts = [(4.2, 4.6), (7.6, 11.6)]
for i in range(1, 13):
    t = i / 12
    pts.append(((1 - t) ** 2 * 7.6 + 2 * (1 - t) * t * 10.6 + t * t * 11.9,
                (1 - t) ** 2 * 11.6 + 2 * (1 - t) * t * 9.2 + t * t * 4.1))
B['vinted'] = tile().difference(LineString(pts).buffer(1.35, **R))

# Shipping: box split into three faces
cube = soften(Polygon([(8, 1.0), (14.6, 4.3), (14.6, 11.7), (8, 15.0), (1.4, 11.7), (1.4, 4.3)]), .45)
seams = unary_union([LineString([(1.2, 4.2), (8, 7.6), (14.8, 4.2)]).buffer(.45, **R),
                     LineString([(8, 7.6), (8, 15.4)]).buffer(.45, **R)])
B['ship'] = cube.difference(seams)

# Listing / pricing: price tag with a hole
tag = soften(Polygon([(1.2, 1.2), (8.3, 1.2), (14.9, 7.8), (7.8, 14.9), (1.2, 8.3)]), .6)
B['listing'] = tag.difference(Point(4.8, 4.8).buffer(1.3, resolution=16))

# Gym: dumbbell
B['gym'] = unary_union([rbox(.6, 5.6, 2.8, 10.4, .6), rbox(3.0, 3.8, 5.6, 12.2, .8),
                        box(5.4, 7.15, 10.6, 8.85), rbox(10.4, 3.8, 13.0, 12.2, .8), rbox(13.2, 5.6, 15.4, 10.4, .6)])

# Groceries: cart
basket = soften(Polygon([(3.6, 3.8), (15.0, 3.8), (13.4, 9.7), (5.0, 9.7)]), .4)
handle = LineString([(.9, 2.2), (2.8, 2.2), (5.1, 11.8), (13.4, 11.8)]).buffer(.62, **R)
B['groceries'] = unary_union([basket, handle, Point(5.9, 14.0).buffer(1.25, resolution=16),
                              Point(12.2, 14.0).buffer(1.25, resolution=16)])

# Bills / payments: card with a stripe
B['bills'] = rbox(.8, 2.8, 15.2, 13.2, 1.9).difference(box(0, 5.2, 16, 7.0)).difference(rbox(2.6, 9.6, 6.4, 11.2, .5))

# Meds: capsule split in two
cap = LineString([(4.6, 11.4), (11.4, 4.6)]).buffer(3.05, **R)
B['meds'] = cap.difference(LineString([(4.0, 4.0), (12.0, 12.0)]).buffer(.5, cap_style='flat'))

def path(g):
    def ring(c):
        c = list(c.coords)
        return 'M' + 'L'.join(f'{x:.2f} {y:.2f}' for x, y in c[:-1]) + 'Z'
    gs = getattr(g, 'geoms', [g])
    return ''.join(ring(p.exterior) + ''.join(ring(i) for i in p.interiors) for p in gs)

out = ['<svg width="0" height="0" style="position:absolute" aria-hidden="true"><defs>']
for k, g in B.items():
    g = g.intersection(box(0, 0, 16, 16)).simplify(0.02)
    out.append(f'<symbol id="bd-{k}" viewBox="0 0 16 16"><path fill-rule="evenodd" d="{path(g)}"/></symbol>')
out.append('</defs></svg>')
svg = '\n'.join(out)
html_path = pathlib.Path(__file__).resolve().parent.parent / 'web' / 'index.html'
html = html_path.read_text()
a, b = '<!--BADGES-->', '<!--/BADGES-->'
start, end = html.index(a) + len(a), html.index(b)
html_path.write_text(html[:start] + '\n' + svg + '\n' + html[end:])
print(f'{len(B)} badges written into web/index.html')
