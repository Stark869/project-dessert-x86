#!/usr/bin/env python3
"""make_assets.py OUT.h: the pictures and glyphs dessert-splash draws (tools/bootsplash/dessert_splash.c), as a C header.

Rendered with cairo through ctypes (libcairo2 and the DejaVu Sans font, no Python modules), at three scales so the screen looks the
same on 1080p, 1440p-ish and 4K panels. Nothing generated is committed: tools/build_splash.sh runs this, then compiles.
The cupcake is website/static/icon.svg's, in the dark Dessert palette (docs/bootscreen-preview.html). DejaVu Sans's licence
(Bitstream Vera / public domain changes) allows embedding its glyphs."""
import ctypes, ctypes.util, math, sys

cairo = ctypes.CDLL(ctypes.util.find_library('cairo') or 'libcairo.so.2')
P, D, I = ctypes.c_void_p, ctypes.c_double, ctypes.c_int
for name, res, args in [
    ('cairo_image_surface_create', P, [I, I, I]), ('cairo_create', P, [P]), ('cairo_destroy', None, [P]),
    ('cairo_surface_destroy', None, [P]), ('cairo_surface_flush', None, [P]), ('cairo_image_surface_get_data', P, [P]),
    ('cairo_image_surface_get_stride', I, [P]), ('cairo_select_font_face', None, [P, ctypes.c_char_p, I, I]),
    ('cairo_set_font_size', None, [P, D]), ('cairo_text_extents', None, [P, ctypes.c_char_p, P]),
    ('cairo_font_extents', None, [P, P]), ('cairo_move_to', None, [P, D, D]), ('cairo_line_to', None, [P, D, D]),
    ('cairo_curve_to', None, [P, D, D, D, D, D, D]), ('cairo_close_path', None, [P]), ('cairo_new_path', None, [P]),
    ('cairo_show_text', None, [P, ctypes.c_char_p]), ('cairo_set_source_rgba', None, [P, D, D, D, D]),
    ('cairo_fill', None, [P]), ('cairo_fill_preserve', None, [P]), ('cairo_stroke', None, [P]),
    ('cairo_set_line_width', None, [P, D]), ('cairo_set_line_cap', None, [P, I]), ('cairo_set_line_join', None, [P, I]),
    ('cairo_arc', None, [P, D, D, D, D, D]), ('cairo_translate', None, [P, D, D]), ('cairo_scale', None, [P, D, D]),
    ('cairo_font_options_create', P, []), ('cairo_font_options_set_antialias', None, [P, I]),
    ('cairo_font_options_set_hint_style', None, [P, I]), ('cairo_font_options_set_hint_metrics', None, [P, I]),
    ('cairo_set_font_options', None, [P, P])]:
    f = getattr(cairo, name); f.restype = res; f.argtypes = args

ARGB32, A8 = 0, 2
FAMILY = b'DejaVu Sans'
SCALES = (1.0, 1.5, 2.0)
# font slots (dessert_splash.c F_*): base pixel size at scale 1, weight (0 normal, 1 bold)
FONTS = ((28, 0), (14, 0), (13, 0), (11, 0))
CHARS = [chr(c) for c in range(32, 127)]

def hexrgb(h, a=1.0):
    return (int(h[1:3], 16) / 255, int(h[3:5], 16) / 255, int(h[5:7], 16) / 255, a)

def surface(fmt, w, h):
    s = cairo.cairo_image_surface_create(fmt, w, h)
    return s, cairo.cairo_create(s)

def pixels(s, w, h, fmt):
    cairo.cairo_surface_flush(s)
    data, stride = cairo.cairo_image_surface_get_data(s), cairo.cairo_image_surface_get_stride(s)
    raw = ctypes.string_at(data, stride * h)
    if fmt == A8:
        return b''.join(raw[y * stride:y * stride + w] for y in range(h))
    out = []
    for y in range(h):
        row = raw[y * stride:y * stride + w * 4]
        out += [int.from_bytes(row[x * 4:x * 4 + 4], 'little') for x in range(w)]
    return out   # premultiplied 0xAARRGGBB

class TE(ctypes.Structure):
    _fields_ = [(n, D) for n in ('x_bearing', 'y_bearing', 'width', 'height', 'x_advance', 'y_advance')]
class FE(ctypes.Structure):
    _fields_ = [(n, D) for n in ('ascent', 'descent', 'height', 'max_x_advance', 'max_y_advance')]

def font_setup(cr, px, weight):
    cairo.cairo_select_font_face(cr, FAMILY, 0, weight)
    cairo.cairo_set_font_size(cr, px)
    o = cairo.cairo_font_options_create()
    cairo.cairo_font_options_set_antialias(o, 2)      # gray
    cairo.cairo_font_options_set_hint_style(o, 2)     # slight
    cairo.cairo_font_options_set_hint_metrics(o, 2)   # off: fractional advances
    cairo.cairo_set_font_options(cr, o)

def render_font(px, weight, pool):
    s, cr = surface(A8, 4, 4); font_setup(cr, px, weight)
    fe = FE(); cairo.cairo_font_extents(cr, ctypes.byref(fe))
    cairo.cairo_destroy(cr); cairo.cairo_surface_destroy(s)
    glyphs = []
    for ch in CHARS:
        s, cr = surface(A8, 4, 4); font_setup(cr, px, weight)
        te = TE(); cairo.cairo_text_extents(cr, ch.encode(), ctypes.byref(te))
        cairo.cairo_destroy(cr); cairo.cairo_surface_destroy(s)
        left, top = math.floor(te.x_bearing) - 1, math.floor(te.y_bearing) - 1
        w = 0 if te.width == 0 else math.ceil(te.x_bearing + te.width) + 1 - left
        h = 0 if te.height == 0 else math.ceil(te.y_bearing + te.height) + 1 - top
        off = len(pool)
        if w and h:
            s, cr = surface(A8, w, h); font_setup(cr, px, weight)
            cairo.cairo_set_source_rgba(cr, 1, 1, 1, 1)
            cairo.cairo_move_to(cr, -left, -top); cairo.cairo_show_text(cr, ch.encode())
            pool += pixels(s, w, h, A8)
            cairo.cairo_destroy(cr); cairo.cairo_surface_destroy(s)
        glyphs.append((left, top, w, h, round(te.x_advance * 64), off))
    return round(fe.ascent), round(fe.descent), glyphs

def picture(size, units, draw):
    """size px square, `units` user units across it, centred on 0,0."""
    s, cr = surface(ARGB32, size, size)
    cairo.cairo_translate(cr, size / 2, size / 2); cairo.cairo_scale(cr, size / units, size / units)
    draw(cr)
    px = pixels(s, size, size, ARGB32)
    cairo.cairo_destroy(cr); cairo.cairo_surface_destroy(s)
    return px

def fill_stroke(cr, fill, stroke, width):
    if fill: cairo.cairo_set_source_rgba(cr, *fill); cairo.cairo_fill_preserve(cr)
    cairo.cairo_set_source_rgba(cr, *stroke); cairo.cairo_set_line_width(cr, width); cairo.cairo_stroke(cr)

def cupcake(cr):
    cairo.cairo_translate(cr, 0, -2)
    cairo.cairo_set_line_cap(cr, 1); cairo.cairo_set_line_join(cr, 1)
    green = hexrgb('#a3d0be')
    m, l, c = cairo.cairo_move_to, cairo.cairo_line_to, cairo.cairo_curve_to
    m(cr, -36, 4); l(cr, 36, 4); l(cr, 27, 50); l(cr, -27, 50); cairo.cairo_close_path(cr)
    fill_stroke(cr, hexrgb('#1d2622'), green, 5)
    for a, b, x, y in ((-17, 6, -13, 48), (0, 6, 0, 48), (17, 6, 13, 48)):
        m(cr, a, b); l(cr, x, y)
    fill_stroke(cr, None, green, 5)
    m(cr, -42, 4); c(cr, -52, -12, -34, -26, -22, -20); c(cr, -22, -40, 2, -46, 10, -30)
    c(cr, 22, -42, 44, -30, 36, -14); c(cr, 50, -10, 48, 6, 36, 4); cairo.cairo_close_path(cr)
    fill_stroke(cr, hexrgb('#2c4238'), green, 5)
    cairo.cairo_arc(cr, 6, -44, 9, 0, 2 * math.pi)
    fill_stroke(cr, hexrgb('#e8838a'), hexrgb('#b5525a'), 4)

def badge(color, mark):
    def draw(cr):   # 80 units across: a 40-radius circle, its mark in a 34-unit box (Gemini's 24-unit icon at 34 px)
        cairo.cairo_arc(cr, 0, 0, 39.5, 0, 2 * math.pi)
        fill_stroke(cr, hexrgb(color, 0.10), hexrgb(color, 0.35), 1)
        k = 34 / 24
        cairo.cairo_set_line_cap(cr, 1); cairo.cairo_set_line_join(cr, 1)
        for i, (x, y) in enumerate(mark):
            (cairo.cairo_move_to if i == 0 else cairo.cairo_line_to)(cr, x * k - 17, y * k - 17)
        fill_stroke(cr, None, hexrgb('#e6ece9'), 2 * k)
    return draw

def bang(cr):
    cairo.cairo_arc(cr, 0, 0, 39.5, 0, 2 * math.pi)
    fill_stroke(cr, hexrgb('#e8838a', 0.10), hexrgb('#e8838a', 0.45), 1)
    cairo.cairo_set_line_cap(cr, 1)
    cairo.cairo_move_to(cr, 0, -13); cairo.cairo_line_to(cr, 0, 4)
    fill_stroke(cr, None, hexrgb('#e6ece9'), 2.8)
    cairo.cairo_arc(cr, 0, 12, 1.9, 0, 2 * math.pi); cairo.cairo_set_source_rgba(cr, *hexrgb('#e6ece9')); cairo.cairo_fill(cr)

def main(out):
    gpool, ipool, scales = bytearray(), [], []
    for sc in SCALES:
        imgs = []
        for size, units, draw in ((round(96 * sc), 120, cupcake), (round(80 * sc), 80, badge('#a3d0be', [(20, 6), (9, 17), (4, 12)])),
                                  (round(80 * sc), 80, bang)):
            imgs.append((size, size, len(ipool))); ipool += picture(size, units, draw)
        fonts = [render_font(px * sc, wt, gpool) for px, wt in FONTS]
        scales.append((sc, imgs, fonts))
    o = ['/* generated by tools/bootsplash/make_assets.py: do not edit */',
         f'#define NSCALES {len(SCALES)}', f'#define NFONTS {len(FONTS)}', f'#define NGLYPHS {len(CHARS)}',
         'typedef struct { short left, top; unsigned short w, h; int adv64; unsigned off; } glyph_t;',
         'typedef struct { short ascent, descent; glyph_t g[NGLYPHS]; } font_t;',
         'typedef struct { unsigned short w, h; unsigned off; } img_t;',
         'typedef struct { float scale; img_t logo, ok, bad; font_t font[NFONTS]; } scale_t;']
    o.append('static const unsigned char glyph_pool[] = {')
    o += [','.join(str(b) for b in gpool[i:i + 40]) + ',' for i in range(0, len(gpool), 40)]
    o.append('0};')
    o.append('static const unsigned img_pool[] = {')
    o += [','.join('0x%08x' % v for v in ipool[i:i + 12]) + ',' for i in range(0, len(ipool), 12)]
    o.append('0};')
    o.append('static const scale_t scales[NSCALES] = {')
    for sc, imgs, fonts in scales:
        o.append('{%.2ff,' % sc + ','.join('{%d,%d,%d}' % i for i in imgs) + ',{')
        for asc, desc, gl in fonts:
            o.append('{%d,%d,{' % (asc, desc) + ','.join('{%d,%d,%d,%d,%d,%d}' % g for g in gl) + '}},')
        o.append('}},')
    o.append('};')
    open(out, 'w').write('\n'.join(o) + '\n')

main(sys.argv[1])
