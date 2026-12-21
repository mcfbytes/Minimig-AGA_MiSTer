# SPDX-License-Identifier: GPL-3.0-or-later
# Guards every forward reference fwdref_scan.py finds (de25/SPEC.md 7 #1), the SNES 5a30229 pattern: under
# `ifdef MISTER_DE25 the declaration is moved above the module item of its first use, and the DE10 text stays under
# `ifndef. A net declared with an assignment ("wire x = e;") becomes an early "wire x;" and, at its old place, a
# guarded "assign x = e;". A statement this cannot rewrite safely is listed for a hand edit and left alone.
# usage: python3 -I de25/tools/fwdref_fix.py HITS.json   (fwdref_scan.py --json); edits the files in place
import json
import re
import sys
from collections import defaultdict

TAG = '// MISTER_DE25: declared before its first use (Quartus Prime Pro, de25/SPEC.md 7 #1)'


def code(line):
    return re.sub(r'//.*', '', line)


def main(path):
    hits = json.load(open(path))
    by_file = defaultdict(list)
    for f, use, name, dl, item, st in hits:
        by_file[f].append((use, name, dl, item, st))
    manual = []
    for f, hs in by_file.items():
        lines = open(f).read().split('\n')
        stmts = {}                       # start line -> [kind, start, end, init, names, insertion line]
        for use, name, dl, item, st in hs:
            kind, s0, s1, init, names = st
            e = stmts.setdefault(s0, [kind, s0, s1, init, names, item])
            e[5] = min(e[5], item)
        starts = defaultdict(int)
        for s0 in stmts:
            starts[s0] += 1
        edits = []                       # (line, order, callable) applied bottom-up
        early = defaultdict(list)        # insertion line -> statements' early text
        for s0, (kind, _, s1, init, names, ins) in sorted(stmts.items()):
            text = '\n'.join(lines[s0 - 1:s1])
            body = code(text).strip()
            ok = body.count(';') == 1 and body.endswith(';') and re.match(r'(%s)\b' % kind, body)
            if not ok or ins >= s0:
                manual.append('%s:%d: %s (%s)' % (f, s0, ' '.join(names), 'shared line' if not ok else 'no earlier item'))
                continue
            if init and kind in ('wire', 'logic', 'tri'):
                m = re.match(r'\s*(wire|logic|tri)\s+((?:signed\s+)?(?:\[[^\]]*\]\s*)*)(\w+)\s*=\s*(.*);\s*$', body, re.S)
                if not m or len(names) != 1:
                    manual.append('%s:%d: %s (net assignment form)' % (f, s0, ' '.join(names)))
                    continue
                k, rng, nm, ex = m.groups()
                early[ins].append('%s %s%s;' % (k, rng, nm))
                orig = lines[s0 - 1:s1]
                ind = re.match(r'\s*', lines[s0 - 1]).group(0)
                edits.append((s0, ['`ifdef MISTER_DE25', '%sassign %s = %s;' % (ind, nm, ex.strip()), '`else'] +
                              orig + ['`endif'], s1))
            else:
                early[ins].append(text)
                edits.append((s0, ['`ifndef MISTER_DE25'] + lines[s0 - 1:s1] + ['`endif'], s1))
        for ins, texts in early.items():
            edits.append((ins, ['`ifdef MISTER_DE25', TAG] + texts + ['`endif'], None))
        # bottom-up: a replacement (s0..s1) or an insertion before line ins
        for ln, new, last in sorted(edits, key=lambda e: (e[0], e[2] is not None), reverse=True):
            if last is None:
                lines[ln - 1:ln - 1] = new
            else:
                lines[ln - 1:last] = new
        open(f, 'w').write('\n'.join(lines))
        print('fwdref_fix: %s: %d statements guarded' % (f, len([e for e in edits if e[2] is not None])))
    for m in manual:
        print('MANUAL ' + m)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1]))
