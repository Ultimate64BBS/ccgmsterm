# Random ANSI art, and a small terminal of its own that says what has to be on the screen after it.
# Cells compare as what one sees: (character, text color, background, blink, underline), or a blank in some color.
import random

COLORS = [0, 2, 5, 9, 6, 4, 3, 15, 11, 10, 13, 7, 14, 4, 3, 1]      # ansi80_colors
W, H = 80, 25


def seen(ch, fg, bg, blink, ul):
    """a cell as the Kawari mode shows it: one color, and a black background under text in any other color than black"""
    if ch in (0, 32, 255) and not ul: return ('blank', bg)
    if fg == 0 and bg: return (ch, 0, bg, blink, ul)
    return (ch, fg, 0, blink, ul)


class Terminal:
    def __init__(s):
        s.sgr([0]); s.clear()

    def clear(s):
        s.x = s.y = 0; s.wrap = False; s.rows = [[s.blank()] * W for _ in range(H)]

    def sgr(s, ps):
        for p in ps:
            if p == 0: s.fg, s.bg, s.bold, s.blink, s.rev, s.ul = 7, 0, 0, 0, 0, 0
            elif p == 1: s.bold = 1
            elif p == 4: s.ul = 1
            elif p == 5: s.blink = 1
            elif p == 7: s.rev = 1
            elif 30 <= p < 38: s.fg = p - 30
            elif 40 <= p < 48: s.bg = p - 40
        fg, bg = COLORS[s.fg + 8 * s.bold], COLORS[s.bg]
        s.f, s.b = (bg, fg) if s.rev else (fg, bg)

    def blank(s): return ('blank', s.b)

    def lf(s):
        s.wrap = False
        if s.y < H - 1: s.y += 1
        else: s.rows = s.rows[1:] + [[s.blank()] * W]

    def put(s, ch):
        if s.wrap: s.x = 0; s.lf()
        s.rows[s.y][s.x] = seen(ch, s.f, s.b, s.blink, s.ul)
        if s.x == W - 1: s.wrap = True
        else: s.x += 1

    def csi(s, k, a, b=1):
        r, y, x = s.rows[s.y], s.y, s.x
        if k in 'H@P': s.wrap = False
        if k == 'H': s.y, s.x = min(a, H) - 1, min(b, W) - 1
        elif k == 'K': lo, hi = ((x, W), (0, x + 1), (0, W))[a]; r[lo:hi] = [s.blank()] * (hi - lo)
        elif k == 'J':
            if a == 2: s.clear(); return
            s.csi('K', a)
            for i in range(*((y + 1, H), (0, y))[a]): s.rows[i] = [s.blank()] * W
        elif k == '@': n = min(a, W - x); s.rows[y] = r[:x] + [s.blank()] * n + r[x:W - n]
        elif k == 'P': n = min(a, W - x); s.rows[y] = r[:x] + r[x + n:] + [s.blank()] * n
        elif k in 'LT':
            at = y if k == 'L' else 0
            for _ in range(a): s.rows[at:] = [[s.blank()] * W] + s.rows[at:-1]
            if k == 'L': s.x = 0; s.wrap = False
        elif k in 'MS':
            at = y if k == 'M' else 0
            for _ in range(a): s.rows[at:] = s.rows[at + 1:] + [[s.blank()] * W]
            if k == 'M': s.x = 0; s.wrap = False


def stream(seed, steps, t=None):
    """(bytes, the terminal after them)"""
    r, t, out = random.Random(seed), t or Terminal(), bytearray()
    for _ in range(steps):
        k = r.choices('tgHKJ@PLMSTn', (50, 30, 25, 6, 1, 4, 4, 2, 2, 2, 2, 8))[0]
        if k == 't':
            for c in r.choices(list(range(32, 255)) + [32] * 60, k=r.randint(1, 60)): out.append(c); t.put(c)
        elif k == 'g':
            ps = r.choices([0, 1, 4, 5, 7] + list(range(30, 38)) + list(range(40, 48)), k=r.randint(1, 4)); out += b'\x1b[%sm' % ';'.join(map(str, ps)).encode(); t.sgr(ps)
        elif k == 'n': out += b'\r\n'; t.x = 0; t.lf()
        elif k == 'H': a, b = r.randint(1, H), r.randint(1, W); out += b'\x1b[%d;%dH' % (a, b); t.csi('H', a, b)
        elif k in 'KJ': a = r.randint(0, 2); out += b'\x1b[%d%s' % (a, k.encode()); t.csi(k, a)
        else: a = r.randint(1, 5 if k in 'LMST' else 90); out += b'\x1b[%d%s' % (a, k.encode()); t.csi(k, a)
    return bytes(out), t


def kawari_cells(vram, text=0x2000, color=0x2800):
    """what the chip shows, from its video memory"""
    rows = []
    for i in range(W * H):
        ch, c = vram[text + i], vram[color + i]; ink, rev, ul, blink = c & 15, c >> 6 & 1, c >> 5 & 1, c >> 4 & 1
        if ch in (0, 32, 255) and not ul: rows.append(('blank', ink if rev else 0))
        else: rows.append((ch, 0, ink, blink, ul) if rev else (ch, ink, 0, blink, ul))
    return [rows[y * W:y * W + W] for y in range(H)]


def compare(got, want):
    return ['row %d column %d: %s instead of %s' % (y, x, got[y][x], want[y][x]) for y in range(H) for x in range(W) if got[y][x] != want[y][x]]
