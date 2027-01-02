#!/usr/bin/env python3
"""shell-writes.py — where does this shell command write code files?

The shell gate (turn-check.sh shell-gate) first asks a cheap question about the
text of a command. Only when that question says "this may write a project code
file" does this program read the command again, in order: it follows cd, the
variables set in the command itself, here-documents and the scripts they feed,
and prints each code file the command writes.

  stdin   the command
  argv    <project path> [<other spelling of the project path>]
  stdout  "A<TAB><absolute path>"  a write whose folder is known
          "?<TAB><name>"           a write whose place is not known (the gate keeps refusing)
          "END"                    the whole command was read

No END line means "not understood": the gate keeps refusing. A part of a path
that is not known is printed as '?'. Everything here is text in, text out — no
file is opened and nothing is run.
"""
import os.path
import re
import sys

EXT = r'\.(?:tsx|ts|jsx|js|mjs|cjs|rs|py|go|java|kt|swift|scss|css|html|vue|svelte|sh|json|yaml|yml|toml|cpp|c|h|rb)'
CODE = re.compile(EXT + r'$')
LITERAL = re.compile(r"""['"]([A-Za-z0-9_./@+-]+""" + EXT + r""")['"]""")
SHELLS = {'bash', 'sh', 'zsh', 'dash', 'ksh'}
SCRIPTS = re.compile(r'^(?:python[0-9.]*|node|bun|deno|tsx|ruby|perl)$')
HERE = re.compile(r'<<(-?)[ \t]*(\\?)([\'"]?)([A-Za-z_][A-Za-z0-9_]*)\3')
U = '\0'          # a part of a value that is not known
MANY = 40         # more alternatives than this: not known


class Unclear(Exception):
    """The command cannot be read to its end."""


# @pure here_end
# 역할: 여기 문서의 몸통이 시작하는 자리에서 몸통 글과 끝난 뒤의 자리를 낸다
# 종류: 꺼내기
# 예: here_end("a\nE\nb", 0, "E", False) → ("a\n", 4)
def here_end(text, i, word, dash):
    at = i
    while at < len(text):
        nl = text.find('\n', at)
        end = len(text) if nl < 0 else nl
        line = text[at:end]
        if (line.lstrip('\t') if dash else line) == word:
            return text[i:at], min(end + 1, len(text))
        at = end + 1
    return text[i:], len(text)


# @pure skip_quote
# 역할: 따옴표가 열린 자리에서 그 따옴표가 닫힌 뒤의 자리를 낸다 — 닫히지 않으면 읽지 못한 것으로 친다
# 종류: 꺼내기
# 예: skip_quote("'a b' c", 0) → 5
def skip_quote(s, i):
    q = s[i]
    j = i + 1
    while j < len(s):
        c = s[j]
        if c == q:
            return j + 1
        if c == '\\' and q != "'":
            j += 2
        elif q == '"' and s.startswith('$(', j):
            j = skip_paren(s, j + 1)
        else:
            j += 1
    raise Unclear


# @pure skip_paren
# 역할: 여는 괄호 자리에서 짝이 닫힌 뒤의 자리를 낸다 — 따옴표와 여기 문서 안의 괄호는 세지 않는다
# 종류: 꺼내기
# 예: skip_paren("(a (b) ')') c", 0) → 11
def skip_paren(s, i):
    depth = 0
    waiting = []
    while i < len(s):
        c = s[i]
        if c == '\\':
            i += 2
            continue
        if c in '\'"':
            i = skip_quote(s, i)
            continue
        if c == '(':
            depth += 1
        elif c == ')':
            depth -= 1
            if depth == 0:
                return i + 1
        elif c == '<' and s.startswith('<<', i) and not s.startswith('<<<', i):
            m = HERE.match(s, i)
            if m:
                waiting.append((m.group(4), bool(m.group(1))))
                i = m.end()
                continue
        elif c == '\n' and waiting:
            i += 1
            for word, dash in waiting:
                _, i = here_end(s, i, word, dash)
            waiting = []
            continue
        i += 1
    raise Unclear


# @pure lex
# 역할: 셸 글을 낱말 · 기호 · 내보내기 · 여기 문서로 나눈다
# 종류: 꺼내기
# 예: lex("a > b; c") → [("w", "a"), ("r", ">"), ("w", "b"), ("o", ";"), ("w", "c")]
def lex(s):
    out, i, n = [], 0, len(s)
    waiting = []
    while i < n:
        c = s[i]
        if s.startswith('\\\n', i):
            i += 2
        elif c in ' \t\r':
            i += 1
        elif c == '\n':
            out.append(('o', '\n'))
            i += 1
            for at, word, dash, plain in waiting:
                body, i = here_end(s, i, word, dash)
                out[at] = ('h', (body, plain))
            waiting = []
        elif c == '#' and (i == 0 or s[i - 1] in ' \t\n;&|('):
            nl = s.find('\n', i)
            i = n if nl < 0 else nl
        elif s.startswith('<<', i) and not s.startswith('<<<', i) and HERE.match(s, i):
            m = HERE.match(s, i)
            waiting.append((len(out), m.group(4), bool(m.group(1)), bool(m.group(2) or m.group(3))))
            out.append(('h', ('', True)))
            i = m.end()
        elif s.startswith('<(', i) or s.startswith('>(', i):
            j = skip_paren(s, i + 1)
            out.append(('w', '$' + s[i + 1:j]))
            i = j
        elif c in '<>' or (c == '&' and s.startswith('&>', i)):
            m = re.compile(r'&?>>?\|?|<<<|<>|<').match(s, i)
            i = m.end()
            if i < n and s[i] == '&' and m.group(0) in ('>', '<'):
                i = re.compile(r'&[0-9-]*').match(s, i).end()
                continue
            out.append(('r', m.group(0)))
        elif c in ';&|()':
            m = re.compile(r'&&|\|\||\|&|;;&?|;&|[;&|()]').match(s, i)
            out.append(('o', m.group(0)))
            i = m.end()
        else:
            j = i
            while j < n and s[j] not in ' \t\r\n;&|()<>':
                if s[j] == '\\':
                    j += 2
                elif s[j] in '\'"':
                    j = skip_quote(s, j)
                elif s.startswith('$(', j):
                    j = skip_paren(s, j + 1)
                elif s.startswith('${', j):
                    k = s.find('}', j)
                    if k < 0:
                        raise Unclear
                    j = k + 1
                elif s[j] == '`':
                    k = s.find('`', j + 1)
                    if k < 0:
                        raise Unclear
                    j = k + 1
                elif s[j] == '=' and s.startswith('=(', j):
                    j = skip_paren(s, j + 1)
                else:
                    j += 1
            j = min(j, n)
            word = s[i:j]
            if word.isdigit() and j < n and s[j] in '<>':
                i = j
                continue
            out.append(('w', word))
            i = j
    return out


# @pure cross
# 역할: 값 목록 둘을 이어 붙인 모든 짝을 낸다 — 너무 많으면 모르는 값 하나
# 종류: 조립
# 예: cross(["a"], ["b", "c"]) → ["ab", "ac"]
def cross(a, b):
    if len(a) * len(b) > MANY:
        return [U]
    return [x + y for x in a for y in b]


# @pure expand
# 역할: 셸 낱말 하나를 값으로 푼다 — 명령 안에서 정한 변수만 알고, 모르는 부분은 모름 글자로 둔다
# 종류: 변환
# 예: expand('"$S/a"', {"S": ["/t"]}, "/p") → ["/t/a"]
def expand(w, env, cwd, body=False):
    vals, i, n, dq = [''], 0, len(w), body
    while i < n:
        c = w[i]
        if c == "'" and not dq:
            j = skip_quote(w, i)
            vals = cross(vals, [w[i + 1:j - 1]])
            i = j
        elif c == '"' and not body:
            dq = not dq
            i += 1
        elif c == '\\' and i + 1 < n:
            keep = dq and w[i + 1] not in '$`"\\\n'
            vals = cross(vals, [('\\' if keep else '') + ('' if w[i + 1] == '\n' else w[i + 1])])
            i += 2
        elif c == '`':
            j = w.find('`', i + 1)
            i = n if j < 0 else j + 1
            vals = cross(vals, [U])
        elif w.startswith('$(', i):
            j = skip_paren(w, i + 1)
            inner = w[i + 2:j - 1].strip()
            vals = cross(vals, [cwd if inner == 'pwd' and cwd else U])
            i = j
        elif c == '$' and i + 1 < n:
            m = re.compile(r'\$(?:([A-Za-z_]\w*)|\{([A-Za-z_]\w*)\}|\{[^}]*\}|[0-9@*#?$!-])').match(w, i)
            if not m:
                if w[i + 1] == "'" and not dq:
                    i += 1
                    continue
                vals = cross(vals, ['$'])
                i += 1
                continue
            name = m.group(1) or m.group(2)
            if name == 'PWD' and name not in env:
                got = [cwd or U]
            else:
                got = env.get(name, [U]) if name else [U]
            vals = cross(vals, got)
            i = m.end()
        else:
            vals = cross(vals, [c])
            i += 1
    return vals


# @pure place
# 역할: 쓰는 경로 하나와 그때의 폴더로 출력 줄 하나를 만든다 — 폴더를 모르면 모름 줄
# 종류: 조립
# 예: place("a.ts", "/p") → ("A", "/p/a.ts")
# 예: place("a.ts", None) → ("?", "a.ts")
def place(path, cwd):
    shown = path.replace(U, '?')
    if path.startswith('/'):
        full = path
    elif path.startswith((U, '~')) or not cwd:
        return ('?', shown)
    else:
        full = cwd + '/' + path
    tail = full[full.find(U):] if U in full else ''
    if '..' in tail:
        return ('?', shown)
    return ('A', os.path.normpath(full.replace(U, '?')))


# @pure blank_strings
# 역할: 스크립트 글의 문자열 · 주석 속을 같은 길이의 빈칸으로 바꾼다 — 대입과 이름 묶기를 코드에서만 찾기 위해서다
# 종류: 변환
# 예: blank_strings("a='p=1'", True) → "a='   '"
def blank_strings(s, py):
    out, i, n = list(s), 0, len(s)
    last = ''
    while i < n:
        c = s[i]
        if c in '\'"' or (c == '`' and not py):
            q = s[i:i + 3] if py and s.startswith(c * 3, i) else c
            j = i + len(q)
            while j < n and not s.startswith(q, j):
                j += 2 if s[j] == '\\' else 1
            if j >= n:
                raise Unclear
            for k in range(i + len(q), j):
                if s[k] != '\n':
                    out[k] = ' '
            i = j + len(q)
            last = c
            continue
        comment = (py and c == '#') or (not py and s.startswith('//', i))
        if comment or (not py and s.startswith('/*', i)):
            end = s.find('\n' if comment else '*/', i + 1)
            end = n if end < 0 else end
            for k in range(i, end):
                if s[k] != '\n':
                    out[k] = ' '
            i = end
            continue
        if c == '/' and not py and (not last or last in '(,=:[!&|?{};'):
            m = re.compile(r'/(?:\\.|\[(?:\\.|[^\]\n\\])*\]|[^/\n\\\[])+/').match(s, i)
            if m:
                for k in range(i + 1, m.end() - 1):
                    out[k] = ' '
                i = m.end()
                last = '/'
                continue
        if not c.isspace():
            last = c
        i += 1
    return ''.join(out)


STRING = re.compile(r'''([rRbBuUfF]{0,2})("""|\'\'\'|"|'|`)''')
JOIN = re.compile(r'(?:os\.path\.join|path\.join|path\.resolve|join|resolve)\s*\(')
PATH = re.compile(r'(?:pathlib\.)?Path\s*\(')
NAME = re.compile(r'[A-Za-z_$][\w$]*')


# @pure value
# 역할: 스크립트의 경로 식 하나를 읽어 값들과 끝난 자리를 낸다 — 문자열 · 이름 · 이어 붙이기 · join · Path 만 알고 나머지는 모름 글자
# 종류: 변환
# 예: value("S+'a.py','w'", 0, {"S": ["/t/"]}) → (["/t/a.py"], 8)
def value(s, i, env):
    n = len(s)
    vals, op, first = [''], '+', True
    while True:
        while i < n and s[i] in ' \t\r\n':       # 여기는 값이 올 자리다 — 줄을 바꿔 써도 이어진다
            i += 1
        m = STRING.match(s, i)
        if m:
            q = m.group(2)
            j = m.end()
            while j < n and not s.startswith(q, j):
                j += 2 if s[j] == '\\' else 1
            raw = s[m.end():j]
            i = j + len(q)
            got = [raw]
            if 'f' in m.group(1).lower() or q == '`':
                got = ['']
                for part in re.split(r'(\$\{[^{}]*\}|\{[^{}]*\})' if q != '`' else r'(\$\{[^{}]*\})', raw):
                    hole = re.fullmatch(r'\$?\{\s*([\w$]+)\s*\}', part)
                    if hole:
                        got = cross(got, env.get(hole.group(1), [U]))
                    else:
                        got = cross(got, [U if part[:1] in '{$' and part[-1:] == '}' else part])
        elif JOIN.match(s, i) or PATH.match(s, i):
            m = JOIN.match(s, i) or PATH.match(s, i)
            i = m.end()
            got = ['']
            while True:
                part, i = value(s, i, env)
                joined = []
                for a in got:
                    for b in part:
                        if b.startswith('/') or not a:
                            joined.append(b)
                        elif b.startswith(U):
                            joined.append(U)
                        else:
                            joined.append(a.rstrip('/') + '/' + b)
                got = joined[:MANY]
                if i < n and s[i] == ',':
                    i += 1
                    while i < n and s[i].isspace():
                        i += 1
                    if i < n and s[i] == ')':
                        break
                    continue
                break
            i += 1
        else:
            m = NAME.match(s, i)
            if m:
                got = env.get(m.group(0), [U])
                i = m.end()
            else:
                got = [U]
        # 뒤에 붙은 것(속성 · 부르기 · 첨자)이 있으면 값을 알 수 없다
        while i < n and s[i] in '.([!':
            if s[i] == '!' and s[i + 1:i + 2] != '=':
                i += 1
                continue
            if s[i] == '!':
                break
            got = [U]
            if s[i] in '([':
                i = close(s, i)
            else:
                m = re.compile(r'\.\s*[\w$]*').match(s, i)
                i = m.end()
        if first:
            vals = got
        elif op == '+':
            vals = cross(vals, got)
        else:
            vals = [b if b.startswith('/') else U if b.startswith(U) else a.rstrip('/') + '/' + b for a in vals for b in got][:MANY]
        first = False
        k = i
        while k < n and s[k] in ' \t':
            k += 1
        if k < n and s[k] in '+/' and s[k + 1:k + 2] not in ('=', '/', '*', '+'):
            op = s[k]
            i = k + 1
            continue
        if k < n and s[k] not in ',);\n]}':
            # 조건식 · % · or 처럼 모르는 꼴 — 식의 끝까지 건너뛴다
            vals = [U]
            while k < n and s[k] not in ',);\n]}':
                if s[k] in '([{':
                    k = close(s, k)
                elif s[k] in '\'"`':
                    j = k + 1
                    while j < n and s[j] != s[k]:
                        j += 2 if s[j] == '\\' else 1
                    k = j + 1
                else:
                    k += 1
        return vals or [U], k


# @pure close
# 역할: 스크립트의 여는 괄호 자리에서 짝이 닫힌 뒤의 자리를 낸다
# 종류: 꺼내기
# 예: close("(a(b)) c", 0) → 6
def close(s, i):
    depth, n = 0, len(s)
    while i < n:
        c = s[i]
        if c in '\'"`':
            j = i + 1
            while j < n and s[j] != c:
                j += 2 if s[j] == '\\' else 1
            i = j
        elif c in '([{':
            depth += 1
        elif c in ')]}':
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


# @pure bindings
# 역할: 스크립트에서 이름마다 (자리, 값 식의 자리) 목록과, 값을 말할 수 없는 이름들(매개변수 · 반복 변수 · 묶음 대입)을 낸다
# 종류: 꺼내기
# 예: bindings("p='a'", True) → ({"p": [(0, 2)]}, set())
def bindings(bare, py):
    sets, loose = {}, set()
    for m in re.finditer(r'(?m)(^[ \t]*|[;{(:][ \t]*|\b(?:const|let|var)\s+|,\s*)([A-Za-z_$][\w$]*)[ \t]*(?::[^=\n,;(){}]*)?([-+*/|]?=)(?![=>])', bare):
        lead, name, op = m.group(1).strip(), m.group(2), m.group(3)
        if op != '=' or lead == '(':
            loose.add(name)
        elif lead == ',':
            start = max(bare.rfind(';', 0, m.start()), bare.rfind('\n', 0, m.start())) + 1
            if py or not re.match(r'\s*(?:export\s+)?(?:const|let|var)\b', bare[start:]):
                loose.add(name)
            else:
                sets.setdefault(name, []).append((m.start(2), m.end()))
        else:
            sets.setdefault(name, []).append((m.start(2), m.end()))
    for m in re.finditer(r'(?m)^[ \t]*((?:[\w$]+[ \t]*,[ \t]*)+[\w$]+)[ \t]*=(?!=)', bare):
        loose.update(re.findall(r'[\w$]+', m.group(1)))
    names = (r'\bdef\s+\w+\s*\(([^)]*)\)', r'\blambda\b([^:]*):', r'\bfor\s*\(?\s*(?:const|let|var)?\s*([^=;:)]*?)\s+(?:in|of)\b',
             r'\bas\s+(\w+)', r'\bfunction\b[^(]*\(([^)]*)\)', r'\(([^()]*)\)\s*(?::[^=()]*)?=>', r'([\w$]+)\s*=>', r'([\w$]+)\s*:=',
             r'(?:const|let|var)\s*[\[{]([^\]}]*)[\]}]\s*=')
    for pat in names:
        for m in re.finditer(pat, bare):
            loose.update(re.findall(r'[A-Za-z_$][\w$]*', m.group(1)))
    return sets, loose


HOMEWARD = re.compile(r'\b(?:expanduser|expandvars|homedir)\b|\bPath\.home\b')     # 홈에서 이은 절대 경로 — 프로젝트일 수 있다
MAYBE = re.compile(r'^[ \t]|[?{]|&&|\|\||\b(?:if|else|elif|for|while|try|except|catch|finally|with|def|class|switch|case)\b')
READ_MODE =re.compile(r'''\s*(?:mode\s*=\s*)?[rbuU]*(['"])[rbtU]*\1''')
JS_WRITE = re.compile(r'\b(?:writeFileSync|writeFile|appendFileSync|appendFile|createWriteStream|Bun\.write)\s*\(')
MOVE = re.compile(r'\b(?:shutil\.(?:copy\w*|move)|os\.(?:rename|replace|link|symlink)|copyFileSync|copyFile|renameSync|rename|cpSync)\s*\(')
CALL_OUT = re.compile(r'\b(?:subprocess|os\.system|os\.popen|execSync|execFileSync|execFile|spawn|spawnSync|Bun\.spawn\w*)\b|Bun\.\$')
OUTSIDE = re.compile(r'\bargv\b|\benviron\b|\bgetenv\b|process\.env\b|\binput\s*\(|\bstdin\b|\bfileinput\b')


# @pure script_writes
# 역할: 파이썬 · node 글이 쓰는 코드 파일을 낸다 — 쓰는 식을 모두 풀면 그 파일들만, 못 푸는 식이 있으면 따옴표째 적힌 코드 파일 이름을 모두
# 종류: 판정/turn
# 예: script_writes("s=open('a.py').read(); open('/t/b.py','w').write(s)", "/p", ["/p"], [], True) → [("A", "/t/b.py")]
# 예: script_writes("s=open('a.py').read(); open(f(),'w').write(s)", "/p", ["/p"], [], True) → [("A", "/p/?.ts")]
def script_writes(s, cwd, proj, words, py):
    try:
        bare = blank_strings(s, py)
    except Unclear:
        bare = None
    sets, loose = bindings(bare, py) if bare is not None else ({}, set())

    def env_at(pos):
        env = {}
        start = s.rfind('\n', 0, pos) + 1
        inside = s[start:start + 1] in (' ', '\t')
        for name, all_sets in sets.items():
            if name in loose:
                continue
            before = [x for x in all_sets if x[0] < pos]
            use = all_sets if inside and len(all_sets) > 1 else before[-1:]
            if use is not all_sets:
                # 조건 · 반복 안의 대입은 돌지 않았을 수 있다 — 반드시 도는 대입이 나올 때까지 앞의 것도 함께 본다
                n = len(before) - 1
                while n > 0 and MAYBE.search(s[s.rfind('\n', 0, before[n][0]) + 1:before[n][0]]):
                    n -= 1
                use = before[max(n, 0):]
            got = []
            for at, expr in use:
                sub = known.get((name, at))
                got += sub if sub else [U]
            if got:
                env[name] = got[:MANY]
        return env

    known = {}
    for at, name, expr in sorted((a, nm, e) for nm, xs in sets.items() for a, e in xs):
        known[(name, at)] = value(s, expr, env_at(at))[0]

    targets, missed = [], bare is None
    opened = set()
    reads = []            # 읽기만 하는 식의 구간 — 그 안의 이름은 쓸 파일 후보가 아니다
    code = s if bare is None else bare
    for m in re.finditer(r'(?<![\w$])open\s*\(', s):
        vals, k = value(s, m.end(), env_at(m.start()))
        k = len(s) - len(s[k:].lstrip())
        if k >= len(s) or s[k] != ',' or READ_MODE.match(s, k + 1):
            reads.append((m.end(), k))
            continue
        if re.match(r'\s*(?:encoding|errors|newline|buffering)\s*=', s[k + 1:]) and not re.search(r'mode\s*=', s[k:close(s, m.end() - 1)]):
            continue
        targets += vals
        tail = s[close(s, m.end() - 1):]
        got = re.match(r'\s*as\s+(\w+)', tail)
        if got:
            opened.add(got.group(1))
        got = re.search(r'([\w$]+)\s*=\s*(?:await\s+)?[\w.]*$', s[:m.start()])
        if got:
            opened.add(got.group(1))
    for m in re.finditer(r'\b(?:readFileSync|readFile)\s*\(', s):
        reads.append((m.end(), value(s, m.end(), {})[1]))
    for m in JS_WRITE.finditer(s):
        targets += value(s, m.end(), env_at(m.start()))[0]
        got = re.search(r'([\w$]+)\s*=\s*[\w.]*$', s[:m.start()])
        if got:
            opened.add(got.group(1))
    for m in MOVE.finditer(s):
        _, k = value(s, m.end(), env_at(m.start()))
        if k < len(s) and s[k] == ',':
            targets += value(s, k + 1, env_at(m.start()))[0]
        else:
            missed = True
    for m in re.finditer(r'\.replace\s*\(', s):
        # Path('a').replace('b') — 값이 하나뿐인 replace 는 글 바꾸기가 아니라 파일 옮기기다
        vals, k = value(s, m.end(), env_at(m.start()))
        if s[k:].lstrip()[:1] == ')':
            targets += vals
    for m in re.finditer(r'''\.(write_text|write_bytes|open)\s*\(''', s):
        if m.group(1) == 'open' and not re.match(r'''\s*(?:mode\s*=\s*)?['"][rbt]*[wax+]''', s[m.end():]):
            continue
        i = m.start()
        if s[i - 1:i] == ')':
            depth, j = 0, i - 1
            while j >= 0:
                depth += (s[j] == ')') - (s[j] == '(')
                if depth == 0:
                    break
                j -= 1
            if s[max(0, j - 4):j] == 'Path':
                j -= 4
                vals, k = value(s[:i], j, env_at(m.start()))
            elif j >= 0 and not re.match(r'[\w$.]', s[j - 1:j] or ' '):
                vals, k = value(s[:i], j + 1, env_at(m.start()))
            else:
                vals = [U]
        else:
            got = re.search(r'([\w$.]+)$', s[:i])
            vals = env_at(m.start()).get(got.group(1), [U]) if got else [U]
        targets += vals
    for m in re.finditer(r'([\w$.)\]]+)\.write\s*\(', code):
        who = m.group(1)
        if who.endswith((')', ']')) and re.search(r'open\s*\([^\n]*$', s[:m.end(1)]):
            continue
        if re.search(r'(?:^|\.)(?:stdout|stderr)(?:\.buffer)?$', who) or who in opened or who == 'Bun':
            continue
        missed = True
    if CALL_OUT.search(code) or re.search(r'\binplace\b|\b(?:exec|eval)\s*\(|\bfrom\s+(?:shutil|os|subprocess)\s+import\b|\b(?:shutil|os|subprocess)\s+as\b|\bgetattr\s*\(|=\s*(?:\w+\.)?(?:open|(?:write|append|copy)File(?:Sync)?|renameSync|write_text)\b(?!\s*\()|\b(?:Deno\.write|openSync|outputFile|truncate)\w*\s*\(', code):
        missed = True
    if re.search(r'\b(?:write|append|copy)File(?:Sync)?\s*(?::|as\b)', code) or re.search(r'''\[\s*['"](?:write|append|copy|open|rename)\w*['"]\s*\]''', s):
        missed = True       # 다른 이름으로 부른 쓰기
    moved = bool(re.search(r'\bchdir\s*\(', s))
    here = None if moved else cwd

    out = []
    for t in targets:
        if t.startswith(U) or not t:
            missed = True
        elif CODE.search(t) or t.endswith(U) or U in os.path.basename(t) and '.' not in t.rsplit(U, 1)[1]:
            out.append(place(t, here))
    if not missed:
        return out
    out.append(place('?.ts', here))         # 못 읽은 쓰기가 있다 — 이 글이 도는 폴더 아래의 어디든 쓸 수 있다
    # 못 푸는 식이 있다 — 이 글에 따옴표째 적힌 코드 파일을 모두 쓸 수 있는 파일로 본다
    names = []
    for m in LITERAL.finditer(s):
        if any(a <= m.start() < b for a, b in reads):
            continue
        glued = re.search(r'(?:[\w$)\]]\s*[+/]|\bjoin\s*\([^\n()]*,)\s*$', s[:m.start()])
        names.append((m.group(1), bool(glued)))
    if OUTSIDE.search(s):
        names += [(w, False) for w in words if CODE.search(w)]
    # 프로젝트의 경로가 글에 있으면 모르는 식이 그 안을 가리킬 수 있다
    risky = any(p and (p in s or any(p in w for w in words)) for p in proj) or HOMEWARD.search(s) is not None
    if risky and any(t.startswith(U) for t in targets):
        out.append(('?', '?'))
    for name, glued in names:
        if glued or (risky and not name.startswith('/')):
            out.append(('?', name))
        else:
            out.append(place(name, here))
    return out


WRITERS = {'sed', 'gsed', 'perl', 'tee', 'eval', 'find'}
TOOLS = re.compile(r'^(?:g?sed|perl|tee|bash|sh|zsh|dash|ksh|python[0-9.]*|node|bun|deno|ruby|tsx|ts-node)$')
TALKERS = {'echo', 'printf', 'grep', 'egrep', 'rg', 'which', 'type', 'man', 'ls', 'test', '[', '[[', 'git', 'pgrep', 'pkill', 'brew', 'apt-get'}   # 도구 이름을 글로만 받는 명령
TAKERS = {'cat', 'git', 'gh', 'jq', 'wc', 'sort', 'head', 'tail', 'diff', 'cmp', 'psql', 'sqlite3', 'read', 'mapfile', 'readarray', 'true', ':'} | TALKERS  # 받은 글을 돌리지 않는 명령
STAYS = {'exit', 'return', 'break', 'continue', 'echo', 'printf', 'true', ':'}      # 폴더를 옮기지 않는 명령
TESTS = {'[', '[[', 'test', 'false', 'grep', 'cmp', 'diff'}
VALUED = re.compile(r'^(?:[-+][A-Za-z]*[oO]|-[WXrIMm]|--(?:require|import|loader|rcfile|init-file))$')   # 뒤에 값이 딸린 옵션
CODED = re.compile(EXT + r'''(?![\w])''')
WRITING = re.compile(r'>|\bwrite|\bWrite|\btee\b|\binplace\b|\s-[a-zA-Z0-9]*i')   # 글 속의 코드가 파일을 쓸 수 있다
KEYS = {'then', 'do', 'else', '!', '{', 'time', 'if', 'while', 'until', 'elif'}
OPENERS = {'if': 'fi', 'while': 'done', 'until': 'done', 'for': 'done', 'case': 'esac', 'select': 'done'}


class Reader:
    """셸 명령 하나를 차례대로 따라가며 쓰는 자리를 모은다."""

    def __init__(self, proj):
        self.proj = proj
        self.out = []
        self.bodies = {}      # 이 명령이 쓴 스크립트 파일: 경로 → [몸통, 그때의 폴더, 돌렸나]
        self.cwds = []        # 지나온 폴더들(함수 몸통은 불린 자리의 폴더에서 돈다)
        self.depth = 0
        self.last, self.named, self.movers = '', '', set()      # 바로 앞 명령 · 읽는 함수 · 부르면 폴더나 값이 바뀌는 함수들

    def add(self, path, cwd, in_func):
        if not path or path == '/dev/null':
            return
        if re.search(r'[\0*?\]}][^.]*$', path) or re.search(r'\s', path) and any(CODE.search(x) for x in path.split()):
            # 끝을 모르는 경로 · 빈칸으로 여러 경로가 이어진 값 — 어디에 쓰는지 말할 수 없다
            self.out.append(('?', ' '.join(path.replace(U, '?').split())))
            return
        if not CODE.search(path):
            return
        if in_func and not path.startswith('/'):
            self.out.append(('F', path))
        self.out.append(place(path, cwd))

    def body(self, text, name, cwd, env, words, in_func):
        """여기 문서나 -c 로 받은 글을 그 글의 언어로 읽는다."""
        base = os.path.basename(name or '')
        if base in SHELLS or base.endswith(('.sh', '.zsh', '.bash')):
            self.run(text, cwd, {k: v for k, v in env.items()}, in_func)
        else:
            py = not re.search(r'(?:^|/)(?:node|bun|deno|tsx)$|\.(?:[mc]?[jt]s|[jt]sx)$', name or '')
            if re.match(r'(?:perl|ruby)$|.*\.(?:pl|rb)$', base) and CODED.search(text) and WRITING.search(text):
                self.out.append(('?', base))        # 펄 · 루비의 여는 식은 읽지 않는다
            if OUTSIDE.search(text):
                words = words + [v for vs in env.values() for v in vs]      # 환경으로 건넨 값
            self.out += script_writes(text, cwd, self.proj, words, py)

    def run(self, text, cwd, env, in_func=False):
        self.depth += 1
        if self.depth > 6:
            raise Unclear
        toks = lex(text)
        stack = []            # 괄호 · 묶음: (닫는 말, 열 때의 폴더, 열 때의 변수)
        cmd, prev = [], ''
        toks.append(('o', '\n'))
        i = 0
        while i < len(toks):
            kind, val = toks[i]
            if kind != 'o':
                cmd.append((kind, val))
                i += 1
                continue
            if val == '(' and not cmd:
                stack.append((')', cwd, dict(env), in_func))
                i += 1
                continue
            if val == '(' and len(cmd) == 1 and toks[i + 1][1] == ')':
                # 함수 선언 — 몸통은 여기서 한 번 읽고, 상대 경로는 지나온 모든 폴더에서 다시 본다
                self.named = cmd[0][1]
                cmd = []
                i += 2
                while i < len(toks) and toks[i] == ('o', '\n'):
                    i += 1
                if i < len(toks) and toks[i] == ('w', '{'):
                    stack.append(('}', cwd, dict(env), in_func))
                    in_func = True
                    i += 1
                continue
            if cmd:
                lost = prev == '||' and self.last == 'cd' and next((v for _, v in cmd if v != '{'), '') in STAYS     # cd 가 실패했을 때만 도는 명령 — 옮기기 전 폴더에 쓴다
                to, env, in_func = self.simple(cmd, None if prev == '||' and self.last == 'cd' else cwd, env, stack, in_func, prev, val)
                cwd = cwd if lost else to
                cmd = []
            if val == ')' and stack:
                while stack and stack[-1][0] not in (')', 'pattern'):
                    stack.pop()
                if stack and stack[-1][0] == ')':
                    _, cwd, env, in_func = stack.pop()
            prev = val
            i += 1
        self.depth -= 1
        return cwd

    def simple(self, cmd, cwd, env, stack, in_func, prev, nxt):
        """단순 명령 하나: 묶음의 여닫음 · 대입 · cd · 쓰는 자리."""
        while cmd and cmd[0][0] == 'w':
            w = cmd[0][1]
            if w in OPENERS:
                stack.append((OPENERS[w], cwd, dict(env), in_func))
                if w == 'for' or w == 'select':
                    names = [x[1] for x in cmd[1:] if x[0] == 'w']
                    if names and len(names) > 2 and names[1] == 'in':
                        vals = []
                        for x in names[2:]:
                            vals += expand(x, env, cwd)
                        env = dict(env)
                        env[names[0]] = vals[:] if len(vals) <= MANY else [U]
                    elif names:
                        env = dict(env)
                        env[names[0]] = [U]
                    return cwd, env, in_func
                if w == 'case':
                    return cwd, env, in_func
                cmd = cmd[1:]
            elif w in KEYS:
                if w == '{':
                    stack.append(('{}', cwd, dict(env), in_func))
                if w in ('else', 'elif') and stack and stack[-1][1] != cwd or w == '!' and cmd[1:2] == [('w', 'cd')]:
                    cwd = None          # 조건의 cd 가 실패한 가지일 수 있다
                    if w == '!':
                        return cwd, env, in_func
                cmd = cmd[1:]
            elif w in ('fi', 'done', 'esac', '}'):
                want = {'}': ('{}', '}')}.get(w, (w,))
                if stack and stack[-1][0] in want:
                    how, was, old, func = stack.pop()
                    if how == '}':
                        if cwd != was or env != old:
                            self.movers.add(self.named)
                        cwd, env, in_func = was, old, func
                    elif how != '{}' and cwd != was:
                        cwd = None      # 묶음 안에서 옮겼다 — 돌았는지 모른다
                cmd = cmd[1:]
            else:
                break
        words, redirs, heres = [], [], []
        k = 0
        takes = False           # < 파일 로 글을 받는다
        while k < len(cmd):
            kind, val = cmd[k]
            if kind == 'r':
                if k + 1 < len(cmd) and cmd[k + 1][0] == 'w':
                    if '>' in val:
                        redirs.append(cmd[k + 1][1])
                    elif val == '<<<':
                        got = expand(cmd[k + 1][1], env, cwd)
                        heres.append((got[0] if len(got) == 1 else U, True))
                    else:
                        takes = True
                    k += 1
            elif kind == 'h':
                heres.append(val)
            else:
                words.append(val)
            k += 1
        for w in words + redirs + [h[0] for h in heres if not h[1]]:      # 따옴표 없는 여기 문서 속의 $( … ) 도 돈다
            for m in re.finditer(r'\$\((?!\()', w):
                inner = w[m.end():skip_paren(w, m.end() - 1) - 1]
                if re.search(r'>|-i|tee|<<|write', inner):
                    self.run(inner, cwd, dict(env), in_func)
        # 대입
        given = dict(env)
        pre = 0
        for w in words:
            m = re.match(r'([A-Za-z_]\w*)(\+?)=', w)
            if not m:
                break
            raw = w[m.end():]
            vals = [U] if raw.startswith('(') or m.group(2) else expand(raw, given, cwd)
            given[m.group(1)] = vals
            pre += 1
        rest = words[pre:]
        if rest and rest[0] in ('export', 'local', 'declare', 'typeset', 'readonly'):
            pre = 0
            for w in rest[1:]:
                m = re.match(r'([A-Za-z_]\w*)=', w)
                if m:
                    given[m.group(1)] = expand(w[m.end():], given, cwd)
            rest = []
        if not rest:
            loops = [x for x in stack if x[0] in ('done', 'fi', 'esac')]
            for name, vals in given.items():
                if (loops or in_func or prev in ('&&', '||')) and name in env and env[name] != vals:
                    given[name] = (env[name] + vals)[:MANY]
            env = given
        elif rest[0] in ('read', 'mapfile', 'readarray', 'unset'):
            env = dict(env)
            for w in rest[1:]:
                env[w] = [U]
        args = []
        for w in rest:
            args.append(expand(w, env, cwd))
        at = [a[0] if len(a) == 1 else U for a in args]
        for w in redirs:
            for v in expand(w, env, cwd):
                self.add(v, cwd, in_func)
        if not at:
            return cwd, env, in_func
        name = os.path.basename(at[0])
        if name in ('alias', 'function'):
            raise Unclear               # 명령의 이름이 바뀐다 · 다른 꼴의 함수 선언
        if at[0] in self.movers:
            return None, {k: [U] for k in env}, in_func     # 폴더를 옮기거나 값을 바꾸는 함수를 불렀다
        if name in ('pushd', 'popd'):
            return None, env, in_func
        if name == 'cd':
            to = self.move(at, args, rest, cwd, prev, nxt, stack)
            self.last = name
            return to, env, in_func
        self.last = name
        # 앞에 붙는 말(시간 재기 · 한도 · 환경)을 벗긴다
        j = 0
        through = False
        while j < len(at):
            b = os.path.basename(at[j])
            if b in ('sudo', 'nohup', 'nice', 'env', 'command', 'exec', 'timeout', 'gtimeout', 'time', 'xargs', 'caffeinate', 'builtin'):
                through = through or b == 'xargs'
                j += 1
                while j < len(at) and (re.match(r'-|[0-9.]+[smh]?$|[A-Za-z_]\w*=', at[j]) or (b == 'xargs' and at[j] == '{}')):
                    if b in ('env', 'sudo') and re.match(r'-C|-D|--chdir', at[j]):
                        cwd = None      # 이 명령만 다른 폴더에서 돈다
                    j += 1
                continue
            if b in ('npx', 'bunx') and j + 1 < len(at) and SCRIPTS.match(at[j + 1]):
                j += 1
                continue
            break
        at, args = at[j:], args[j:]
        name = os.path.basename(at[0]) if at else name
        if name == 'cd':
            return None, env, in_func       # command cd · builtin cd
        for a in args[1:]:
            for v in a:
                # 읽지 않고 넘기는 글 속의 쓰는 코드(trap · 모르는 도구 · 파일이나 다른 명령으로 보내는 echo)
                if re.search(r'[\s(]', v) and CODED.search(v) and WRITING.search(v) and (
                        name not in TALKERS and name not in WRITERS and name not in SHELLS and not SCRIPTS.match(name) and name not in TAKERS
                        or name in ('echo', 'printf') and (redirs or nxt in ('|', '|&'))):
                    self.out.append(('?', CODED.search(v).string.split()[0][:80]))
        # 모르는 말이 앞에 붙었거나(stdbuf · setsid · 값이 딸린 옵션) 이름을 모르는 명령이 고치는 도구를 부를 수 있다
        known = name in WRITERS or name in SHELLS or SCRIPTS.match(name)
        if not known and name not in TALKERS and any(TOOLS.match(os.path.basename(x)) for x in at[1:]):
            self.out.append(('?', name.replace(U, '?')))
        if re.search(r'\s', at[0] if at else '') and re.search(r'\b(?:sed|perl|tee)\b', at[0]):
            self.out.append(('?', at[0].split()[0]))
        flat = [v for a in args[1:] for v in a] + [v for n, vs in given.items() for v in vs if n not in env or vs != env[n]]
        text = self.here_text(heres, env, cwd)
        if name == 'tee':
            for a in args[1:]:
                for v in a:
                    self.add(v, cwd, in_func)
        if name in ('sed', 'gsed', 'perl'):
            self.in_place(name, at, args, cwd, in_func, through)
        elif 'find' == name or through:
            # 받은 파일마다 돌리는 명령이 고치는 꼴이면 어느 파일인지 말할 수 없다
            run = at[1:] if through else at[next((n for n, x in enumerate(at) if x.startswith(('-exec', '-ok'))), len(at)):]
            if re.search(r'\b(?:sed|perl)\b[\s\S]*\s-[a-zA-Z]*i|\btee\b|>', ' '.join(run)) or through and U in ''.join(at[:1]):
                self.out.append(('?', 'find · xargs'))
        if name in ('source', '.') and at[1:2] == [U]:
            self.out.append(('?', name))
        if name == 'eval':
            if U in ''.join(at[1:]):
                raise Unclear
            return self.run(' '.join(at[1:]), cwd, dict(env), in_func), env, in_func
        # 코드를 글로 받는 명령
        if name in SHELLS or SCRIPTS.match(name):
            code, operand, k = None, None, 1
            while k < len(at):
                a = at[k]
                if re.match(r'-[A-Za-z]*[ce]$|--eval$|--print$|-p$', a) and not (name == 'perl' and a == '-p'):
                    if k + 1 < len(at):
                        code = args[k + 1]
                    break
                if VALUED.match(a):
                    operand = a if a == '-m' else None
                    k += 1
                elif not a.startswith(('-', '+')) or a in ('-', '--'):
                    operand = a if a != '-' else None
                    break
                if operand:
                    break
                k += 1
            if code is None and not operand and text is None and (prev in ('|', '|&') or takes) or operand == U and code is None:
                self.out.append(('?', name))        # 받은 글을 돌린다 — 그 글은 여기서 읽지 않는다
            if code is not None:
                for v in code[:4]:
                    self.body(v, name, cwd, {**env, **given}, flat, in_func)
            elif text is not None:
                self.body(text, name, cwd, {**env, **given}, flat, in_func)
                text = None
        # 이 명령이 쓴 스크립트를 돌리는 자리인가
        for a in args:
            for v in a:
                hit = self.bodies.get(place(v, cwd)[1]) if v else None
                if not hit and U in v and '/' in v:
                    # 밖에서 정한 변수로 부른 스크립트 — 이름이 같은 것을 여기서 돌린 것으로 본다
                    hit = next((b for b in self.bodies.values() if os.path.basename(b[3]) == os.path.basename(v)), None)
                if hit and name not in ('cat', 'rm', 'ls', 'wc', 'head', 'tail', 'grep', 'chmod', 'cmp', 'diff'):
                    hit[2] = True
                    kind = name if name in SHELLS or SCRIPTS.match(name) else v
                    self.body(hit[0], kind, cwd, {}, flat, in_func)
        if text is not None and name not in TAKERS and name not in WRITERS and CODED.search(text):
            self.out.append(('?', name.replace(U, '?')))    # 무엇이 이 글을 읽는지 모른다
        if text is not None:
            where = [v for w in redirs for v in expand(w, env, cwd)]
            if name == 'tee':
                where += [v for a in args[1:] for v in a if not v.startswith('-')]
            for v in where:
                self.bodies[place(v, cwd)[1]] = [text, cwd, False, v]
        return cwd, env, in_func

    def here_text(self, heres, env, cwd):
        if not heres:
            return None
        text, plain = heres[-1]
        if plain or '$' not in text and '`' not in text:
            return text
        # 따옴표 없는 여기 문서는 셸이 변수를 먼저 푼다
        got = expand(text, env, cwd, True)
        return got[0] if len(got) == 1 else text

    def move(self, at, args, rest, cwd, prev, nxt, stack):
        self.cwds.append(cwd)
        if nxt in ('|', '&', '|&') or prev in ('|', '|&'):
            return cwd
        if prev == '&&' and self.last in TESTS:
            return None                 # 물음이 거짓이면 옮기지 않는다
        if prev == '||' or len(at) != 2 or len(args[1]) != 1:
            return None
        to = at[1]
        if U in to or to.startswith(('-', '~')) or re.search(r'[*?\[]', to):
            return None
        if to.startswith('/'):
            new = os.path.normpath(to)
        elif cwd is None or any(x[0] == 'done' for x in stack):
            return None
        else:
            new = os.path.normpath(cwd + '/' + to)
        self.cwds.append(new)
        return new

    def in_place(self, name, at, args, cwd, in_func, through):
        flag, script, k, files = False, False, 1, []
        while k < len(at):
            a = at[k]
            if re.match(r'--in-place', a):
                flag = True
            elif re.match(r'-[A-Za-z0-9.]+$', a):
                letters = a[1:]
                if 'i' in letters:
                    flag = True
                    if name != 'perl' and letters.endswith('i') and k + 1 < len(at) and at[k + 1] == '':
                        k += 1
                if re.search(r'[ef]$', letters) and '.' not in letters:
                    script = True
                    k += 1
            elif a == '' and len(args[k]) == 1:
                pass
            elif not script:
                script = True
            else:
                files.append(args[k])
            k += 1
        if not flag:
            return
        if through:
            self.out.append(('?', 'xargs'))
        for a in files:
            for v in a:
                self.add(v, cwd, in_func)

    def finish(self, start):
        for body, cwd, ran, name in list(self.bodies.values()):
            if not ran and re.search(r'\.(?:sh|zsh|bash|py|[mc]?[jt]s|[jt]sx)$', name):
                self.body(body, name, cwd, {}, [], False)
        seen = []
        for kind, path in self.out:
            rows = [(kind, path)] if kind != 'F' else [place(path, c) for c in self.cwds]
            for row in rows:
                if row not in seen:
                    seen.append(row)
        return seen


# @pure writes
# 역할: 셸 명령 글이 쓰는 코드 파일을 차례대로 낸다 — 자리를 알면 ("A", 절대 경로), 모르면 ("?", 이름)
# 종류: 판정/turn
# 예: writes("S=/t/w; cd $S; echo 1 > a.py", ["/p"]) → [("A", "/t/w/a.py")]
# 예: writes("cd $X; echo 1 > a.py", ["/p"]) → [("?", "a.py")]
def writes(cmd, proj):
    r = Reader(proj)
    r.cwds.append(proj[0])
    r.run(cmd, proj[0], {})
    return r.finish(proj[0])


# @effect main
# 이유: 표준 입력의 명령 글을 읽고 쓰는 자리를 표준 출력에 낸다 — 끝까지 읽지 못하면 END 줄을 내지 않는다
def main():
    cmd = sys.stdin.buffer.read().decode('utf-8', 'replace').replace(U, '')
    proj = [p for p in sys.argv[1:] if p]
    try:
        rows = writes(cmd, proj)
    except (Unclear, RecursionError, IndexError):
        return
    lines = [f'{k}\t{p}' for k, p in rows if '\n' not in p] + (['?\t줄바꿈 든 이름'] if any('\n' in p for _, p in rows) else [])
    sys.stdout.buffer.write(('\n'.join(lines + ['END']) + '\n').encode('utf-8', 'replace'))


if __name__ == '__main__':
    main()
