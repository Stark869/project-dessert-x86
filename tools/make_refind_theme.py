#!/usr/bin/env python3
"""Draw the Project Dessert x86 rEFInd theme (dessert-m3) with no image libraries.

Colours: a dark Material 3 palette from a greyish-blue (slate) seed.
Output: usb/refind-theme/dessert-m3/ (theme.conf, background.png, icons/*.png). Everything is drawn here,
so the theme is ours and can be committed. Run: python3 tools/make_refind_theme.py [outdir]
"""
import math, os, struct, sys, zlib

SURFACE        = (0x11, 0x13, 0x18)
ON_SURFACE     = (0xE1, 0xE2, 0xE8)
ON_SURF_VAR    = (0xC3, 0xC6, 0xCF)
PRIMARY        = (0xB0, 0xC4, 0xDE)
PRIMARY_CONT   = (0x34, 0x44, 0x59)
ON_PRIM_CONT   = (0xD2, 0xE2, 0xF8)
SECONDARY      = (0xBB, 0xC5, 0xD5)
SS = 4  # supersampling per axis


def write_png(path, w, h, px):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            r, g, b, a = px[y * w + x]
            raw += bytes((r, g, b, a))
    def chunk(t, d):
        c = struct.pack('>I', len(d)) + t + d
        return c + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    data = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))
    data += chunk(b'IDAT', zlib.compress(bytes(raw), 9)) + chunk(b'IEND', b'')
    with open(path, 'wb') as f:
        f.write(data)


class Canvas:
    """Premultiplied float RGBA; shapes are signed-distance tests, sampled SSxSS per pixel."""
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [[0.0, 0.0, 0.0, 0.0] for _ in range(w * h)]

    def fill(self, inside, color, alpha=1.0, bbox=None):
        x0, y0, x1, y1 = bbox or (0, 0, self.w, self.h)
        x0, y0 = max(0, int(x0) - 1), max(0, int(y0) - 1)
        x1, y1 = min(self.w, int(math.ceil(x1)) + 1), min(self.h, int(math.ceil(y1)) + 1)
        n = SS * SS
        for y in range(y0, y1):
            for x in range(x0, x1):
                hits = 0
                for sy in range(SS):
                    py = y + (sy + 0.5) / SS
                    for sx in range(SS):
                        if inside(x + (sx + 0.5) / SS, py):
                            hits += 1
                if not hits:
                    continue
                a = alpha * hits / n
                p = self.px[y * self.w + x]
                for i in range(3):
                    p[i] = color[i] / 255.0 * a + p[i] * (1 - a)
                p[3] = a + p[3] * (1 - a)

    def save(self, path):
        out = []
        for r, g, b, a in self.px:
            if a <= 0:
                out.append((0, 0, 0, 0))
            else:
                out.append((round(r / a * 255), round(g / a * 255), round(b / a * 255), round(a * 255)))
        write_png(path, self.w, self.h, out)


# --- shape predicates -------------------------------------------------------------------------
def rrect(x0, y0, x1, y1, r):
    def f(x, y):
        dx = max(x0 + r - x, 0, x - (x1 - r))
        dy = max(y0 + r - y, 0, y - (y1 - r))
        return x0 <= x <= x1 and y0 <= y <= y1 and dx * dx + dy * dy <= r * r
    return f, (x0, y0, x1, y1)

def ring(cx, cy, r, w, a_from=None, a_to=None):
    """Annulus; optional gap: keep only angles (deg, 0 = up, clockwise) outside [a_from, a_to]."""
    def f(x, y):
        d = math.hypot(x - cx, y - cy)
        if not (r - w / 2 <= d <= r + w / 2):
            return False
        if a_from is None:
            return True
        ang = math.degrees(math.atan2(x - cx, cy - y)) % 360
        return not (a_from <= ang <= a_to) if a_from <= a_to else (a_to < ang < a_from)
    return f, (cx - r - w, cy - r - w, cx + r + w, cy + r + w)

def disc(cx, cy, r):
    return (lambda x, y: (x - cx) ** 2 + (y - cy) ** 2 <= r * r), (cx - r, cy - r, cx + r, cy + r)

def capsule(ax, ay, bx, by, w):
    def f(x, y):
        vx, vy = bx - ax, by - ay
        t = max(0, min(1, ((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)))
        return math.hypot(x - ax - t * vx, y - ay - t * vy) <= w / 2
    return f, (min(ax, bx) - w, min(ay, by) - w, max(ax, bx) + w, max(ay, by) + w)

def poly(pts):
    def f(x, y):
        inside = False
        j = len(pts) - 1
        for i in range(len(pts)):
            xi, yi = pts[i]; xj, yj = pts[j]
            if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
                inside = not inside
            j = i
        return inside
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    return f, (min(xs), min(ys), max(xs), max(ys))

def minus(a, b):
    return (lambda x, y: a[0](x, y) and not b[0](x, y)), a[1]

def draw(c, shape, color, alpha=1.0):
    c.fill(shape[0], color, alpha, shape[1])


# --- big icons (128) ----------------------------------------------------------------------------
def os_dessert86(path):
    """Laptop: rounded screen with a tonal 'hills' wallpaper, base bar; echoes the gbOS86 logo."""
    c = Canvas(128, 128)
    screen = rrect(24, 30, 104, 86, 8)
    draw(c, screen, ON_SURFACE)
    inner = rrect(29, 35, 99, 81, 4)
    draw(c, inner, PRIMARY_CONT)
    hill1 = (lambda x, y: inner[0](x, y) and y > 66 - 9 * math.sin((x - 29) / 70 * math.pi * 1.2)), inner[1]
    hill2 = (lambda x, y: inner[0](x, y) and y > 72 - 7 * math.sin((x - 45) / 60 * math.pi)), inner[1]
    draw(c, hill1, PRIMARY, 0.55)
    draw(c, hill2, PRIMARY)
    draw(c, rrect(14, 90, 114, 98, 4), ON_SURFACE)
    draw(c, rrect(54, 90, 74, 93, 1.5), SURFACE, 0.6)
    c.save(path)

def os_win(path):
    """Generic 2x2 tile grid ('another OS'), not a vendor logo."""
    c = Canvas(128, 128)
    for gx in (0, 1):
        for gy in (0, 1):
            x, y = 30 + gx * 36, 30 + gy * 36
            draw(c, rrect(x, y, x + 32, y + 32, 7), SECONDARY)
    c.save(path)


# --- small icons (48) ---------------------------------------------------------------------------
def func_shutdown(path):
    c = Canvas(48, 48)
    draw(c, ring(24, 25, 12, 3.6, 320, 40), ON_SURF_VAR)
    draw(c, capsule(24, 9, 24, 23, 3.6), ON_SURF_VAR)
    c.save(path)

def func_reset(path):
    c = Canvas(48, 48)
    draw(c, ring(24, 25, 12, 3.6, 330, 30), ON_SURF_VAR)
    # arrow head at the gap's right end (angle 30 deg), pointing clockwise
    a = math.radians(30)
    ex, ey = 24 + 12 * math.sin(a), 25 - 12 * math.cos(a)
    draw(c, poly([(ex - 6.5, ey - 5.5), (ex + 3.5, ey - 7), (ex + 1, ey + 3)]), ON_SURF_VAR)
    c.save(path)

def func_firmware(path):
    """Chip: square body with a hollow core and pins."""
    c = Canvas(48, 48)
    draw(c, minus(rrect(13, 13, 35, 35, 4), rrect(19, 19, 29, 29, 2)), ON_SURF_VAR)
    for p in (18, 24, 30):
        draw(c, capsule(p, 7.5, p, 11, 2.6), ON_SURF_VAR)
        draw(c, capsule(p, 37, p, 40.5, 2.6), ON_SURF_VAR)
        draw(c, capsule(7.5, p, 11, p, 2.6), ON_SURF_VAR)
        draw(c, capsule(37, p, 40.5, p, 2.6), ON_SURF_VAR)
    c.save(path)

def arrow(path, left):
    c = Canvas(48, 48)
    s = -1 if left else 1
    draw(c, capsule(24 - 5 * s, 14, 24 + 5 * s, 24, 4), ON_SURF_VAR)
    draw(c, capsule(24 + 5 * s, 24, 24 - 5 * s, 34, 4), ON_SURF_VAR)
    c.save(path)


# --- selection + background ---------------------------------------------------------------------
def selection_big(path):
    """144x144 tonal tile behind the selected 128 icon (M3 'active indicator'), with a primary focus ring."""
    c = Canvas(144, 144)
    draw(c, rrect(4, 4, 140, 140, 36), PRIMARY_CONT)
    draw(c, minus(rrect(0, 0, 144, 144, 40), rrect(3, 3, 141, 141, 37)), PRIMARY)
    c.save(path)

def selection_small(path):
    c = Canvas(64, 64)
    draw(c, disc(32, 32, 31), PRIMARY_CONT)
    c.save(path)

def background(path):
    """Solid surface: rEFInd fills the screen with the banner's top-left pixel around a small banner."""
    write_png(path, 16, 16, [SURFACE + (255,)] * 256)


THEME_CONF = """# Project Dessert x86 rEFInd theme (dessert-m3): drawn by tools/make_refind_theme.py.
# Dark Material 3 palette, greyish-blue (slate) seed. Include it at the top of refind.conf:
#   include themes/dessert-m3/theme.conf

icons_dir themes/dessert-m3/icons
big_icon_size 128
small_icon_size 48
selection_big themes/dessert-m3/icons/selection_big.png
selection_small themes/dessert-m3/icons/selection_small.png
banner themes/dessert-m3/background.png
banner_scale noscale
"""


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, 'usb', 'refind-theme', 'dessert-m3')
    icons = os.path.join(out, 'icons')
    os.makedirs(icons, exist_ok=True)
    os_dessert86(os.path.join(icons, 'os_dessert86.png'))
    os_win(os.path.join(icons, 'os_win.png'))
    func_shutdown(os.path.join(icons, 'func_shutdown.png'))
    func_reset(os.path.join(icons, 'func_reset.png'))
    func_firmware(os.path.join(icons, 'func_firmware.png'))
    arrow(os.path.join(icons, 'arrow_left.png'), True)
    arrow(os.path.join(icons, 'arrow_right.png'), False)
    selection_big(os.path.join(icons, 'selection_big.png'))
    selection_small(os.path.join(icons, 'selection_small.png'))
    background(os.path.join(out, 'background.png'))
    with open(os.path.join(out, 'theme.conf'), 'w', newline='\r\n') as f:
        f.write(THEME_CONF)
    print('wrote', out)


if __name__ == '__main__':
    main()
