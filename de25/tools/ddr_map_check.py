# SPDX-License-Identifier: GPL-3.0-or-later
# The static check of de25/SPEC.md 4.4 on de25/rtl/minimig_ddr_map.vh: window aligned, inside Main's aperture and the
# DTS mister-core tiles, clear of mister-fb and the Clean-HDMI copy; regions inside the window and disjoint; the
# fast-RAM ranges clear of mister-fb. Prints Main's rows (aperture offsets). Exit 1 on any finding.
# usage: python3 -I de25/tools/ddr_map_check.py [VH]
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APERTURE = (0x2000_0000, 0x4000_0000)        # Main's FPGA aperture, core bytes (CPU + 0x8000_0000)
CORE_TILES = (0x2200_0000, 0x4000_0000)      # DTS mister-core@a2000000 + mister-core@b0000000
MISTER_FB = (0x2000_0000, 0x2200_0000)       # Main's HD OSD framebuffer
CLEAN_HDMI = (0x3100_0000, 0x3100_0000 + 0x80_0000)  # the framework's Clean-HDMI copy (A/B build footprint only)


def parse(path):
    defs = {}
    for line in open(path):
        m = re.match(r'\s*`define\s+(\w+)\s+(.*?)\s*(//.*)?$', line)
        if m:
            defs[m.group(1)] = m.group(2)

    def val(name):
        e = defs[name]
        e = re.sub(r"\d+'h([0-9A-Fa-f_]+)", lambda m: str(int(m.group(1).replace('_', ''), 16)), e)
        e = re.sub(r'`(\w+)', lambda m: '(%d)' % val(m.group(1)), e)
        return int(eval(e, {'__builtins__': {}}))
    return defs, val


def overlap(a, b):
    return a[0] < b[1] and b[0] < a[1]


def main(argv):
    path = argv[0] if argv else os.path.join(ROOT, 'de25', 'rtl', 'minimig_ddr_map.vh')
    defs, v = parse(path)
    bad = []
    lo, words, wbase = v('MM_DDR_WIN_LO'), v('MM_DDR_WIN_WORDS'), v('MM_DDR_WIN_WBASE')
    size = words * 8
    win_core = (lo * 8, lo * 8 + size)
    win_ddr = (wbase * 8, wbase * 8 + size)
    if size != 16 << 20:
        bad.append('window is %#x bytes, not 16 MiB' % size)
    for name, w in (('core window', win_core), ('HPS DDR window', win_ddr)):
        if w[0] % size:
            bad.append('%s %#x not aligned to its size' % (name, w[0]))
    if not (APERTURE[0] <= win_ddr[0] and win_ddr[1] <= APERTURE[1]):
        bad.append('HPS DDR window %#x-%#x outside Main\'s aperture' % win_ddr)
    if not (CORE_TILES[0] <= win_ddr[0] and win_ddr[1] <= CORE_TILES[1]):
        bad.append('HPS DDR window %#x-%#x outside the mister-core tiles' % win_ddr)
    for name, r in (('mister-fb', MISTER_FB), ('the Clean-HDMI copy', CLEAN_HDMI)):
        if overlap(win_ddr, r):
            bad.append('HPS DDR window overlaps %s' % name)
    regs = []
    for r in ('RTG', 'DS', 'A2065', 'SHARE'):
        o, s = v('MM_DDR_%s_OFS' % r), v('MM_DDR_%s_SIZE' % r)
        if o + s > size:
            bad.append('%s +%#x..%#x leaves the window' % (r, o, o + s))
        regs.append((r, o, s))
    for i, a in enumerate(regs):
        for b in regs[i + 1:]:
            if overlap((a[1], a[1] + a[2]), (b[1], b[1] + b[2])):
                bad.append('%s and %s overlap' % (a[0], b[0]))
    # the RTL's own word constants must agree with the offsets
    if v('MM_DDR_RTG_WORD') * 8 != win_core[0] + v('MM_DDR_RTG_OFS'):
        bad.append('MM_DDR_RTG_WORD disagrees with MM_DDR_RTG_OFS')
    if (v('MM_DDR_DS_BASE10') << 22) != win_core[0] + v('MM_DDR_DS_OFS'):
        bad.append('MM_DDR_DS_BASE10 disagrees with MM_DDR_DS_OFS')
    if v('MM_DDR_A2065_WORD') * 8 != win_core[0] + v('MM_DDR_A2065_OFS'):
        bad.append('MM_DDR_A2065_WORD disagrees with MM_DDR_A2065_OFS')
    fast = (v('MM_DDR_FAST_LO') * 8, v('MM_DDR_FAST_HI') * 8)
    if overlap(fast, MISTER_FB) or overlap(fast, win_core):
        bad.append('fast RAM %#x-%#x overlaps mister-fb or the window' % fast)
    print('ddr_map_check: window core %#010x-%#010x -> HPS DDR core %#010x (CPU %#010x), PROVISIONAL'
          % (win_core[0], win_core[1] - 1, win_ddr[0], win_ddr[0] + 0x8000_0000))
    for r, o, s in regs:
        a = win_ddr[0] + o
        print('ddr_map_check:   %-5s core %#010x CPU %#010x aperture +%#010x size %#x'
              % (r, win_core[0] + o, a + 0x8000_0000, a - APERTURE[0], s))
    print('ddr_map_check:   fast RAM (DDRAM2; HPS DDR only in the A/B build) core %#010x-%#010x' % (fast[0], fast[1] - 1))
    for b in bad:
        print('ddr_map_check: ' + b)
    print('ddr_map_check: %s, %d finding%s' % ('FAILED' if bad else 'passed', len(bad), '' if len(bad) == 1 else 's'))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
