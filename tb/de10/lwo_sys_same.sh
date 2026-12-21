#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE10 text of sys/ against Template_MiSTer lw-ocram-framework, token streams under every macro set (de10/README.md).
# usage: tb/de10/lwo_sys_same.sh TEMPLATE_CLONE [REV]   (REV default 2b8a830); env DE10_TB_OUT, DE25_TB_IMAGE
set -eu
cd "$(dirname "$0")/../.."
T=${1:?usage: tb/de10/lwo_sys_same.sh TEMPLATE_CLONE [REV]}
REV=${2:-2b8a830}
O=${DE10_TB_OUT:-tb/out/de10}
B="$O/fw-$REV"
if [ -z "${DE10_TB_INNER:-}" ]; then
	rm -rf "$B" && mkdir -p "$B"
	git -C "$T" archive "$REV" sys | tar -x -C "$B"
	if ! command -v iverilog >/dev/null; then
		[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de10/lwo_sys_same.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
		exec docker run --rm -u "$(id -u):$(id -g)" -e DE10_TB_INNER=1 -e DE10_TB_OUT="$O" -v "$PWD:/w" -w /w \
			"$DE25_TB_IMAGE" sh tb/de10/lwo_sys_same.sh "$T" "$REV"
	fi
fi
mkdir -p "$O"; printf '`define BUILD_DATE "000000"' > "$O/build_id.v"
exec python3 -I - "$B" "$O" <<'PY'
import os, re, subprocess, sys
B, O = sys.argv[1], sys.argv[2]
# routea's ascal: output counters to 4096 (OHRESC); the stock DE10 rbf is byte-identical with it (de10/README.md)
KNOWN = {'sys/ascal.vhd'}
TOK = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|`?[A-Za-z_$][\w$]*|\d[\w\'.]*|\'[sS]?[bodhBODH]\w*|\S', re.S)
def tokens(t): return [x for x in TOK.findall(t) if not x.startswith(('//', '/*'))]
HOLD = re.compile(r'MISTER_DE25\w*$|MISTER_LW_DIAG$|MISTER_OCRAM_DIAG$|MISTER_OCRAM_MARK$|LW_TB_\w+$|'
                  r'MISTER_DISABLE_DOWNSCALE$|MISTER_DISABLE_VGA_SCALER$')
def pp(tree, f, defs):
    out = os.path.abspath(os.path.join(O, 'lwo_sys_same.pp'))
    r = subprocess.run(['iverilog', '-E', '-I', os.path.abspath(O), '-o', out] + ['-D' + d for d in defs] + [f],
                       cwd=tree, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return (tokens(open(out, errors='replace').read()), '') if r.returncode == 0 else (None, r.stdout.strip())
checks = fails = 0
def fail(m):
    global fails; fails += 1; print('FAIL ' + m)
for ln in open('Minimig_LWO.qsf'):
    m = re.match(r'\s*set_global_assignment\s+-name\s+VERILOG_MACRO\s+"(\w+)', ln)
    checks += 1
    if m and HOLD.match(m.group(1)):
        fail('Minimig_LWO.qsf sets %s, which this check holds undefined' % m.group(1))
files = sorted(os.path.relpath(os.path.join(r, f), B) for r, _, fs in os.walk(os.path.join(B, 'sys')) for f in fs)
for f in files:
    checks += 1
    if not os.path.exists(f):
        fail('%s: missing in this tree' % f); continue
    if not f.endswith(('.v', '.sv', '.vh')):
        if open(f, 'rb').read() == open(os.path.join(B, f), 'rb').read():
            continue
        if f in KNOWN:
            print('note %s: differs (known)' % f); continue
        fail('%s: differs' % f); continue
    cur, fw = open(f).read(), open(os.path.join(B, f)).read()
    names, local = set(), set()
    for t in (cur, fw):
        names |= set(re.findall(r'`(?:ifdef|ifndef|elsif)\s+(\w+)', t)); local |= set(re.findall(r'`define\s+(\w+)', t))
    held = sorted(n for n in names if HOLD.match(n))
    names = sorted(names - local - set(held))
    sets = [('none', [])] + [(n, [n]) for n in names] + [('all', names)] + [('all but ' + n, [m for m in names if m != n]) for n in names]
    bad = 0
    for lab, d in sets:
        a, e1 = pp('.', os.path.abspath(f), d)
        b, e2 = pp(B, os.path.abspath(os.path.join(B, f)), d)
        checks += 1
        if a is None or b is None:
            bad += 1; fail('%s [%s]: preprocessor error %s%s' % (f, lab, e1, e2)); continue
        if a != b:
            n = next((i for i in range(min(len(a), len(b))) if a[i] != b[i]), min(len(a), len(b)))
            bad += 1; fail('%s [%s]: token %d: ... %s ... framework: ... %s ...' % (f, lab, n, ' '.join(a[max(0, n-6):n+6]), ' '.join(b[max(0, n-6):n+6])))
    if not bad and cur != fw:
        print('ok   %s: the framework\'s token stream under %d macro sets%s' % (f, len(sets), ' (held: ' + ' '.join(held) + ')' if held else ''))
print('%s: lwo_sys_same %d checks, %d failures (framework %s, %d files)' % ('PASSED' if not fails else 'FAILED', checks, fails, os.path.basename(B)[3:], len(files)))
sys.exit(1 if fails else 0)
PY
