# The Kawari modes, 80 column text and the 320x200 bitmap (src/kawari.s), against a model of the chip: detection, font, drawing, and who shows it when.
# usage: python3 test/kawari/test_kawari.py    after make; needs py65
import os, sys
from py65.devices.mpu6502 import MPU
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ansistream import Terminal, bitmap_errors, color_cells, compare, kawari_cells, stream
build = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'build') + os.sep
sym = {p[2].lstrip('.'): int(p[1], 16) for p in (l.split() for l in open(build + 'ccgmsterm.sym')) if len(p) == 3}
prg = open(build + 'ccgmsterm.prg', 'rb').read()[2:]
CHARGEN = bytes((a * 7 + (a >> 8) * 31 + 5) & 255 for a in range(4096))     # any bytes do: what counts is where they go


class Machine:
    """a C64's memory with a VIC-II, or a Kawari (chip='kawari', 'nohires', 'old': misses the first key after a lock)"""
    def __init__(s, chip):
        s.ram = bytearray(65536); s.ram[0x801:0x801 + len(prg)] = prg; s.ram[1] = 0x37
        s.chip, s.on, s.key, s.vic, s.vram, s.missed, s.dma = chip, False, b'', bytearray(64), bytearray(65536), chip != 'old', 0
        s.vic[0x21] = 6; s.cpu = MPU(memory=s)

    def __len__(s): return 65536

    def __getitem__(s, a):
        if isinstance(a, slice): return s.ram[a]
        bank = s.ram[1] & 7
        if 0xd000 <= a < 0xe000 and bank & 3:
            if not bank & 4: return CHARGEN[a - 0xd000]
            if a < 0xd400: return s.reg(a & 63)
        assert not (0xa000 <= a < 0xc000 and bank & 3 == 3 and s.cpu.pc == a), 'code under the BASIC ROM'
        return s.ram[a]

    def __setitem__(s, a, v):
        if 0xd000 <= a < 0xd400 and s.ram[1] & 3 and s.ram[1] & 4: s.store(a & 63, v)
        else: s.ram[a] = v

    def reg(s, r):
        if r < 0x2f: return s.vic[r] | (0xf0 if r >= 0x20 else 0)
        if not s.on: return 255
        if r in (0x3b, 0x3e): return s.port(r, None)
        return s.vic[r]

    def store(s, r, v):
        if r >= 0x2f and s.chip == 'vic': return
        if r == 0x3f and not s.on:
            s.key = (s.key + bytes((v,)))[-4:]
            if s.key == b'VIC2':
                if s.missed: s.on = True
                s.missed = True
            return
        if r >= 0x2f and not s.on: return
        if r == 0x3b and s.vic[0x3f] & 15 == 15: return s.transfer(v)
        if r in (0x3b, 0x3e): return s.port(r, v)
        s.vic[r] = v & 0x6f if r == 0x3f else v
        if r == 0x3f and v & 128: s.on = False

    def port(s, r, v):
        two = r == 0x3e; lo = 0x3c if two else 0x39; at = s.vic[lo] | s.vic[lo + 1] << 8
        if s.vic[0x3f] & 0x20:
            assert v is None, 'an extra register is written'
            return {0x87: 0 if s.chip == 'nohires' else 0x80}.get(at & 255, 0)
        assert s.vic[0x35] == s.vic[0x36] == 0
        if v is None: v = s.vram[at]
        else: s.vram[at] = v
        step = (0, 1, -1, 0)[s.vic[0x3f] >> (2 if two else 0) & 3]; at = at + step & 65535
        s.vic[lo], s.vic[lo + 1] = at & 255, at >> 8
        return v

    def transfer(s, op):
        n, to, fro = s.vic[0x35] | s.vic[0x36] << 8, s.vic[0x39] | s.vic[0x3a] << 8, s.vic[0x3c] | s.vic[0x3d] << 8
        assert n and op in (1, 2, 4), (n, op)
        s.dma += n
        for i in range(n) if op != 2 else range(n - 1, -1, -1): s.vram[to + i] = s.vic[0x3c] if op == 4 else s.vram[fro + i]
        s.vic[0x35] = s.vic[0x36] = 0

    def call(s, name, a=0, x=0, y=0):
        c = s.cpu; c.sp = 0xfd; s.ram[0x1fe:0x200] = b'\xfe\xff'; c.pc, c.a, c.x, c.y = sym[name], a, x, y
        for n in range(3000000):
            if c.pc == 0xffff: return n
            c.step()
        raise AssertionError(name + ' does not return')

    def put(s, data):
        for b in data: s.call('ansi80_putc', b)

    def get(s, name): return s.ram[sym[name]]

    def enter(s, option=1, shown=0x80):
        s.ram[sym['kawari_opt']] = option; s.ram[sym['col80_active']] = s.ram[sym['col80_enabled']] = shown; s.call('ansi80_enter')


bad = 0


def check(what, ok, info=''):
    global bad
    bad += not ok; print('OK  ' if ok else 'FAIL', what, '' if ok else info)


def start(chip='kawari'):
    m = Machine(chip); m.call('kawari_init'); return m


for chip, want in ('vic', 0), ('nohires', 0), ('kawari', 0x80), ('old', 0x80):
    m = start(chip)
    check('startup, %s: %s and locked again' % (chip, 'found' if want else 'not found'), m.get('kawari_found') == want and not m.on and m.ram[1] == 0x37, (m.get('kawari_found'), m.on))
    m.enter()
    check('  the ANSI mode uses it' if want else '  the ANSI mode uses the bitmap', m.get('kawari_active') == want and (m.vic[0x37] & 0x10 != 0) == bool(want))

m = start(); font = [bytes(m.vram[0x1000 + i * 8:0x1008 + i * 8]) for i in range(512)]
rom = lambda n: CHARGEN[0x800 + n * 8:0x808 + n * 8]
check('font: letters, digits, @ [ ] are the C64\'s', all(font[c] == rom(n) for c, n in [(c, c) for c in list(range(0x20, 0x40)) + list(range(0x41, 0x5b))] + [(c, c - 0x60) for c in range(0x61, 0x7b)] + [(0x40, 0), (0x5b, 27), (0x5d, 29)]))
check('font: \\ and ~', font[0x5c].hex() == '0040201008040200' and font[0x7e].hex() == '0000324c00000000', (font[0x5c].hex(), font[0x7e].hex()))
f4 = lambda c: [m.ram[sym['ansi80_font_0'] + r * 128 + c // 2] >> (0 if c & 1 else 4) & 15 for r in range(8)]
wide = lambda v: sum(3 << 2 * b for b in range(4) if v >> b & 1)
check('font: the others from the 4x8 font', all(font[c] == bytes(map(wide, f4(c))) for c in list(range(32)) + list(range(127, 256))))
check('font: full block, and the same again in the other set', font[0xdb] == b'\xff' * 8 and font[256:] == font[:256])

m = start(); m.enter()
check('mode registers, black background', m.vic[0x37] == 0x11 and m.vic[0x38] == 0x54 and m.vic[0x21] == 0)
m.call('kawari_hw_off'); check('a pause hides it and gives the background back', m.vic[0x37] == 0 and m.vic[0x21] & 15 == 6)
m.call('kawari_hw_on'); check('and shows it again', m.vic[0x37] == 0x11 and m.vic[0x21] == 0)
m.call('kawari_leave'); check('leaving locks the registers', not m.on and m.vic[0x37] == 0 and not m.get('kawari_active') and m.vic[0x21] & 15 == 6)
m = start(); m.enter(0); check('option off: the bitmap', not m.get('kawari_active') and not m.on)
m.ram[sym['col80_active']] = 0; m.ram[sym['kawari_opt']] = 1; m.call('kawari_changed')
check('switched on in the menu: used, but not shown yet', m.get('kawari_active') == 0x80 and m.vic[0x37] == 0)
m.put(b'kept'); m.call('kawari_changed'); check('no change: the screen stays', bytes(m.vram[0x2000:0x2004]) == b'kept')
m.ram[sym['kawari_opt']] = 0; m.call('kawari_changed'); check('switched off again', not m.get('kawari_active') and not m.on)

m = start(); m.enter(); m.put(b'\x1b[31mAB'); before = bytes(m.vram)
m.call('ansi80_csr_on'); on = m.vram[0x2802]; m.call('ansi80_csr_off'); check('the cursor reverses a cell and puts it back', on & 0x40 and bytes(m.vram) == before, hex(on))

for seed in range(1, 9):
    m = start(); m.enter(); data, t = stream(seed, 150); m.put(data)
    d = compare(kawari_cells(m.vram), t.rows)
    check('random ANSI, seed %d, %d bytes' % (seed, len(data)), not d and (m.get('a80_x'), m.get('a80_y')) == (t.x, t.y), (len(d), d[:3], m.get('a80_x'), m.get('a80_y'), t.x, t.y))

# the bitmap
def same_bitmap(m, t, hidden=False):
    d = compare(color_cells(m.vram), t.rows) + bitmap_errors(m.vram, t.rows, f4, hidden)
    return not d and not any(m.vram[0xfd00:]) and not any(m.vram[0x5000:0x8000]) and m.vic[0x3f] == m.vic[0x35] == m.vic[0x36] == 0, (len(d), d[:3])


def blink(m):
    """half a second passes"""
    m.ram[0xa2] = m.ram[0xa2] + 30 & 255
    for _ in range(26): m.call('ansi80_tick')


m = start(); m.enter(2)
check('bitmap: mode registers', (m.vic[0x37] & 0xf0, m.vic[0x38] & 1, m.vic[0x21], m.get('kawari_active')) == (0x50, 1, 0, 0xc0))
m.call('kawari_hw_off'); off = m.vic[0x37]; m.call('kawari_hw_on'); check('  hidden and shown again', off == 0 and m.vic[0x37] & 0xf0 == 0x50)
m.ram[sym['kawari_opt']] = 1; m.call('kawari_changed'); check('  to the text screen', m.get('kawari_active') == 0x80 and m.vic[0x37] == 0x11)
m.ram[sym['kawari_opt']] = 2; m.call('kawari_changed'); check('  and back', m.get('kawari_active') == 0xc0 and m.vic[0x37] & 0xf0 == 0x50)
m = start('vic'); m.enter(2); check('  no Kawari: the soft bitmap', not m.get('kawari_active'))
t = Terminal(True); m = start(); m.enter(2)
for c in range(32, 255): m.put(bytes((c,))); t.put(c)
check('bitmap: characters 32-254', *same_bitmap(m, t))
before = bytes(m.vram); m.call('ansi80_csr_on'); m.call('ansi80_csr_off'); check('bitmap: the cursor leaves no trace', bytes(m.vram) == before)
m.put(b'\x1b[1;5;33;44mB\x1b[D'); m.call('ansi80_csr_on'); x, y = m.get('a80_x'), m.get('a80_y'); a = 0x8000 + y * 1280 + x * 2
pixels = lambda: [v >> s & 15 for r in range(8) for v in m.vram[a + r * 160:a + r * 160 + 2] for s in (4, 0)]
check('bitmap: the cursor swaps the colors', pixels() == [6 if b >> s & 1 else 7 for b in f4(ord('B')) for s in (3, 2, 1, 0)], pixels())
m.call('ansi80_csr_off')
for seed in range(1, 9):
    m = start(); m.enter(2); data, t = stream(seed, 150, Terminal(True)); m.put(data); ok, info = same_bitmap(m, t)
    check('bitmap, random ANSI, seed %d, %d bytes' % (seed, len(data)), ok and (m.get('a80_x'), m.get('a80_y')) == (t.x, t.y), info)
    n = sum(c[0] != 'blank' and bool(c[3]) for r in t.rows for c in r)
    if n:
        blink(m); ok, info = same_bitmap(m, t, True); blink(m); again, info2 = same_bitmap(m, t)
        check('  %d cells blink' % n, ok and again, info + info2)

# the ends of the screen: nothing there to erase, and a count of 0 is 64 KB to the chip
for option in 1, 2:
    for seq in b'\x1b[25;1H\x1b[J', b'\x1b[25;80Hx\x1b[0J', b'\x1b[1;1H\x1b[1J', b'\x1b[25;5H\x1b[L', b'\x1b[25;5H\x1b[M', b'\x1b[1;80H\x1b[K':
        m = start(); font = lambda: bytes(m.vram[0x1000:0x2000] + m.vram[0x4000:0x5000]); before = font(); m.enter(option); m.put(b'top\x1b[12;1Hmiddle')
        try: m.put(seq); ok = font() == before and bytes(m.vram[0x2000 + 880:0x2000 + 886]) == b'middle'
        except AssertionError: ok = False
        check('%s: %s' % (('text', 'bitmap')[option - 1], seq), ok)

# one long session, as on a BBS
for option in 1, 2:
    m = start(); m.enter(option); t = Terminal(option == 2); data = b''
    for seed in range(21, 26): data += b'\x1b[0m'; t.sgr([0]); data += stream(seed, 120, t)[0]
    m.put(data); ok, info = same_bitmap(m, t) if option == 2 else (lambda d: (not d, d[:3]))(compare(kawari_cells(m.vram), t.rows))
    check('%s, %d bytes in one go' % (('text', 'bitmap')[option - 1], len(data)), ok, info)
sys.exit(bad > 0)
