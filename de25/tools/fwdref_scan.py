# SPDX-License-Identifier: GPL-3.0-or-later
# Forward references in the core's Verilog as the DE25 build reads it (de25/SPEC.md 7 #1): every module-scope net,
# variable or parameter whose first use (including a port connection, and a .* connection to a port of that name)
# comes before its declaration. Quartus Prime Pro makes an implicit or undriven net there (Warnings 16746, 16788).
# usage: python3 -I de25/tools/fwdref_scan.py [--json OUT] [--defs QSF] FILE...   (default QSF: Minimig_DE25.qsf's VERILOG_MACROs)
# Prints "file:use_line: name (declared at line N)" per hit and a count; exit 1 on any hit.
import re
import sys

KW_DECL = {'wire', 'reg', 'logic', 'integer', 'int', 'localparam', 'parameter', 'genvar', 'bit', 'tri', 'wand', 'wor'}
KW_BLOCK = {'always', 'always_ff', 'always_comb', 'always_latch', 'initial', 'final'}
KW_SKIP = {'signed', 'unsigned', 'automatic', 'static', 'var'}
KEYWORDS = KW_DECL | KW_BLOCK | KW_SKIP | {
    'module', 'endmodule', 'input', 'output', 'inout', 'assign', 'begin', 'end', 'if', 'else', 'case', 'casez', 'casex',
    'endcase', 'default', 'for', 'while', 'repeat', 'forever', 'posedge', 'negedge', 'or', 'and', 'not', 'function',
    'endfunction', 'task', 'endtask', 'generate', 'endgenerate', 'fork', 'join', 'unique', 'priority', 'return',
    'typedef', 'struct', 'enum', 'packed', 'void', 'genvar', 'defparam', 'disable', 'wait', 'string', 'byte',
    'shortint', 'longint', 'real', 'time', 'event', 'supply0', 'supply1', 'tri0', 'tri1', 'import', 'export'}

TOK = re.compile(r'"(?:\\.|[^"\\\n])*"|`?[A-Za-z_$][\w$]*|\d+\'[sS]?[bodhBODH][\w?]*|\'[sS]?[bodhBODH][\w?]*|'
                 r'\d[\w.]*|\.\*|[(){}\[\];,.=#@:?]|\S')


def macros(qsf):
    d = set()
    for line in open(qsf):
        m = re.match(r'\s*set_global_assignment\s+-name\s+VERILOG_MACRO\s+"?(\w+)', line)
        if m:
            d.add(m.group(1))
    return d


def preprocess(text, defs):
    # comments out, `ifdef family applied, line count kept; `define of a bare name adds it
    text = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), text, flags=re.S)
    out, stack = [], []
    active = True
    for line in text.split('\n'):
        code = re.sub(r'//.*', '', line)
        m = re.match(r'\s*`(ifdef|ifndef|elsif|else|endif)\b\s*(\w*)', code)
        if m:
            d, n = m.groups()
            if d in ('ifdef', 'ifndef'):
                stack.append((active, False))
                take = (n in defs) == (d == 'ifdef')
                parent = active
                active = parent and take
                stack[-1] = (parent, take)
            elif d == 'elsif':
                parent, done = stack[-1]
                take = (not done) and n in defs
                active = parent and take
                stack[-1] = (parent, done or take)
            elif d == 'else':
                parent, done = stack[-1]
                active = parent and not done
                stack[-1] = (parent, True)
            else:
                active = stack.pop()[0]
            out.append('')
            continue
        if active:
            m = re.match(r'\s*`define\s+(\w+)', code)
            if m:
                defs.add(m.group(1))
                out.append('')
                continue
            if re.match(r'\s*`(include|timescale|default_nettype|undef)', code):
                out.append('')
                continue
            out.append(code)
        else:
            out.append('')
    return out


def tokens(lines):
    for n, line in enumerate(lines, 1):
        for t in TOK.findall(line):
            yield t, n


def module_ports(files, defs):
    ports = {}
    for f in files:
        toks = list(tokens(preprocess(open(f, errors='replace').read(), set(defs))))
        i = 0
        while i < len(toks):
            if toks[i][0] == 'module':
                name = toks[i + 1][0]
                j, depth, names = i + 2, 0, set()
                # through the header's port list: identifiers after a direction keyword or a comma at depth 1
                while j < len(toks) and toks[j][0] != ';':
                    t = toks[j][0]
                    if t == '(':
                        depth += 1
                    elif t == ')':
                        depth -= 1
                    elif re.match(r'[A-Za-z_]\w*$', t) and t not in KEYWORDS and depth == 1:
                        k = j + 1
                        if k < len(toks) and toks[k][0] in (',', ')', '='):
                            names.add(t)
                    j += 1
                # and the body's input/output declarations (non-ANSI headers)
                k = j
                while k < len(toks) and toks[k][0] != 'endmodule':
                    if toks[k][0] in ('input', 'output', 'inout'):
                        m = k + 1
                        while m < len(toks) and toks[m][0] != ';':
                            if re.match(r'[A-Za-z_]\w*$', toks[m][0]) and toks[m][0] not in KEYWORDS and \
                               toks[m + 1][0] in (',', ';', '='):
                                names.add(toks[m][0])
                            m += 1
                    k += 1
                ports[name] = names
                i = k
            i += 1
    return ports


def self_paren_ok(body, j):
    # a ';' that ends an item: not inside parentheses (a for header)
    d = 0
    for k in range(j - 1, -1, -1):
        t = body[k][0]
        if t == ')':
            d += 1
        elif t == '(':
            if d == 0:
                return False
            d -= 1
        elif t == ';' and d == 0:
            return True
    return True


def scan(f, defs, ports):
    toks = list(tokens(preprocess(open(f, errors='replace').read(), set(defs))))
    hits = []
    i = 0
    while i < len(toks):
        if toks[i][0] != 'module':
            i += 1
            continue
        end = i
        while end < len(toks) and toks[end][0] != 'endmodule':
            end += 1
        body = toks[i:end]
        decl, uses, stmt, item_of = {}, {}, {}, {}
        item = None            # the line where the current module item starts
        depth_begin = 0        # begin/end nesting (procedural, generate and function bodies)
        in_proc = 0            # inside function/task
        j = 0
        hdr = True
        pdepth = 0
        while j < len(body):
            t, n = body[j]
            if hdr:            # the header: ports are declared there, nothing to record
                if t == '(':
                    pdepth += 1
                elif t == ')':
                    pdepth -= 1
                elif t == ';' and pdepth == 0:
                    hdr = False
                j += 1
                continue
            if item is None:
                item = n
            if t in ('begin', 'fork', 'case', 'casez', 'casex'):
                depth_begin += 1
            elif t in ('end', 'join', 'endcase'):
                depth_begin -= 1
            elif t in ('function', 'task'):
                in_proc += 1
            elif t in ('endfunction', 'endtask'):
                in_proc -= 1
            if t in KW_DECL and depth_begin == 0 and in_proc == 0 and \
               (j == 0 or body[j - 1][0] in (';', ')', 'end', 'endcase', 'endfunction', 'endtask', 'endgenerate',
                                             'generate', 'begin')):
                # a module-scope declaration: names at bracket depth 0, initialisers skipped
                k, d, expect, init, names = j + 1, 0, True, False, []
                while k < len(body) and body[k][0] != ';':
                    tk = body[k][0]
                    if tk in ('[', '(', '{'):
                        d += 1
                    elif tk in (']', ')', '}'):
                        d -= 1
                    elif d == 0 and tk == ',':
                        expect = True
                    elif d == 0 and tk == '=':
                        expect, init = False, True
                    elif d == 0 and expect and re.match(r'[A-Za-z_]\w*$', tk) and tk not in KEYWORDS:
                        decl.setdefault(tk, body[k][1])
                        names.append(tk)
                        expect = False
                    elif re.match(r'[A-Za-z_]\w*$', tk) and tk not in KEYWORDS and body[k - 1][0] != '.':
                        uses.setdefault(tk, []).append(body[k][1])
                    k += 1
                for nm in names:
                    stmt.setdefault(nm, (t, n, body[k][1] if k < len(body) else n, init, names))
                item = None
                j = k + 1
                continue
            if t == '.*':
                # find the instantiated module: walk back to the instance's module name
                k = j
                while k > 0 and body[k][0] != ';':
                    k -= 1
                m = k + 1
                while m < j and (body[m][0] in KEYWORDS or body[m][0].startswith('`')):
                    m += 1
                mod = body[m][0]
                explicit = set()
                q = j
                while q < len(body) and body[q][0] != ';':
                    if body[q][0] == '.' and q + 1 < len(body):
                        explicit.add(body[q + 1][0])
                    q += 1
                for p in ports.get(mod, ()):
                    if p not in explicit:
                        uses.setdefault(p, []).append(n)
                        item_of.setdefault((p, n), item)
            elif re.match(r'[A-Za-z_]\w*$', t) and t not in KEYWORDS and (j == 0 or body[j - 1][0] != '.'):
                uses.setdefault(t, []).append(n)
                item_of.setdefault((t, n), item)
            # a module item ends at a ';' or a closing keyword at depth 0
            if depth_begin == 0 and in_proc == 0 and (t in ('end', 'endcase', 'endfunction', 'endtask', 'endgenerate',
                                                            'generate') or (t == ';' and self_paren_ok(body, j))):
                item = None
            j += 1
        for name, dl in decl.items():
            early = [u for u in uses.get(name, []) if u < dl]
            if early:
                u = min(early)
                hits.append((f, u, name, dl, item_of.get((name, u), u), stmt.get(name)))
        i = end + 1
    return hits


def main(argv):
    qsf, js = 'Minimig_DE25.qsf', None
    if argv[:1] == ['--json']:
        js, argv = argv[1], argv[2:]
    if argv[:1] == ['--defs']:
        qsf, argv = argv[1], argv[2:]
    defs = macros(qsf)
    ports = module_ports(argv, defs)
    hits = []
    for f in argv:
        hits += scan(f, defs, ports)
    for f, u, name, dl, _, _ in sorted(hits):
        print('%s:%d: %s (declared at line %d)' % (f, u, name, dl))
    if js:
        import json
        json.dump(sorted(hits), open(js, 'w'), indent=0)
    print('fwdref_scan: %d forward reference%s in %d files' % (len(hits), '' if len(hits) == 1 else 's', len(argv)))
    return 1 if hits else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
