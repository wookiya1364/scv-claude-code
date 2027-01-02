#!/usr/bin/env python3
"""shell-waits.py — how long does this shell command sleep in the foreground?

The wait gate (guard.sh Rule W) first asks a cheap question about the text of a
command (lib/wait-gate.sh). Only when that question says "this waits by
sleeping" does this program read the command in order and add up the seconds it
can sleep in the foreground: parts sent to the background with & and the text of
here-documents that are only written to a file do not count, a loop counts only
when its limit is written in the command.

  stdin   the command
  argv    <limit in seconds, default 60>
  stdout  "short"  the sleeping surely stays below the limit
          "long"   it reaches the limit, or has no known limit

No output means "not understood": the gate keeps refusing. Everything here is
text in, text out — no file is opened and nothing is run.
"""
import importlib.util
import os.path
import re
import sys

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('shell_writes', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'shell-writes.py'))
sw = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sw)
U, Unclear, INF = sw.U, sw.Unclear, float('inf')

UNIT = {'': 1, 's': 1, 'm': 60, 'h': 3600, 'd': 86400}
LATE = re.compile(r'''(?<![\w-])sleep[\s,"'(\[]+[\d$.\0]''')
LOOPS = re.compile(r'(?:^|[;&|\s(])(?:until|while)\s')
PLAIN = {'echo', 'printf', 'grep', 'egrep', 'rg', 'git', 'sed', 'awk', 'cat', 'head', 'tail', 'pgrep', 'pkill', 'kill', 'test', '[', '[[',
         'ls', 'wc', 'cut', 'tr', 'sort', 'rm', 'cp', 'mv', 'mkdir', 'chmod', 'diff', 'cmp'}
FRONT = {'sudo', 'nohup', 'nice', 'env', 'command', 'exec', 'time', 'caffeinate', 'builtin'}
OPEN = {'if', 'while', 'until', 'for', 'case', 'select', '{'}
LINKED = ('&&', '||', '|', '|&')


# @pure seconds
# 역할: 잠자기의 인자들을 초로 더한다 — 모르는 값이 있으면 끝없음
# 종류: 재기
# 예: seconds(["1m", "5"]) → 65.0
def seconds(words):
    total = 0.0
    for w in words:
        m = re.fullmatch(r'(\d+(?:\.\d+)?|\.\d+)([smhd]?)', w)
        if not m:
            return INF
        total += float(m.group(1)) * UNIT[m.group(2)]
    return total


# @pure times
# 역할: 한 번에 걸리는 시간과 도는 횟수를 곱한다 — 걸리는 시간이 0 이면 횟수를 몰라도 0
# 종류: 재기
# 예: times(0, float("inf")) → 0
# 예: times(5, 11) → 55
def times(cost, n):
    return 0 if cost == 0 or n == 0 else cost * n


# @pure guard_of
# 역할: 조건 글 하나가 "이름이 한도에 닿음"(reach) 또는 "이름이 한도 아래"(under)를 묻는지 가려 (이름, 꼴, 한도) 를 낸다 — 다른 조건이면 None
# 종류: 판정/gate
# 예: guard_of('[ $n -ge 11 ]') → ("n", "reach", 11)
# 예: guard_of('((i<5))') → ("i", "under", 5)
# 예: guard_of('grep -q a b') → None
def guard_of(text):
    t = text.strip()
    m = re.fullmatch(r'(?:\[\[?|test)\s+"?\$(?:\{(\w+)\}|(\w+)|\(\(\s*\$?(\w+)\s*\)\))"?\s+-(ge|gt|lt|le)\s+"?(\d+)"?\s*(?:\]\]?)?', t)
    if m:
        name, op, n = m.group(1) or m.group(2) or m.group(3), m.group(4), m.group(5)
    else:
        m = re.fullmatch(r'\(\(\s*\$?(\w+)\s*(>=|>|<|<=)\s*(\d+)\s*\)\)', t)
        if not m:
            return None
        name, op, n = m.group(1), {'>=': 'ge', '>': 'gt', '<': 'lt', '<=': 'le'}[m.group(2)], m.group(3)
    return name, 'reach' if op in ('ge', 'gt') else 'under', int(n) + (op in ('gt', 'le'))


# @pure step_of
# 역할: 명령 글 하나가 셈 이름을 1 이상 올리는지 가려 그 이름을 낸다 — 아니면 빈 글
# 종류: 꺼내기
# 예: step_of('n=$((n+1))') → "n"
# 예: step_of('n=$((n-1))') → ""
def step_of(text):
    for pat in (r'(\w+)=\$\(\(\s*\$?\1\s*\+\s*[1-9]\d*\s*\)\)', r'\(\(\s*(\w+)\s*(?:\+\+|\+=\s*[1-9]\d*)\s*\)\)',
                r'\(\(\s*\+\+\s*(\w+)\s*\)\)', r'let\s+"?(\w+)(?:\+\+|\+=[1-9]\d*)"?'):
        m = re.fullmatch(pat, text.strip())
        if m:
            return m.group(1)
    return ''


# @pure inners
# 역할: 셸 낱말에서 셸이 따로 돌리는 $( … ) 의 속 글들을 낸다 — 작은따옴표 안은 글자일 뿐이다
# 종류: 꺼내기
# 예: inners('"a$(b c)"') → ["b c"]
# 예: inners("'$(b c)'") → []
def inners(w, body=False):
    out, i, dq = [], 0, body
    while i < len(w):
        c = w[i]
        if c == '\\':
            i += 2
        elif c == "'" and not dq:
            i = sw.skip_quote(w, i)
        elif c == '"' and not body:
            dq = not dq
            i += 1
        elif w.startswith('$((', i):
            i += 3
        elif w.startswith('$(', i):
            j = sw.skip_paren(w, i + 1)
            out.append(w[i + 2:j - 1])
            i = j
        elif c == '`':
            j = w.find('`', i + 1)
            if j < 0:
                raise Unclear
            out.append(w[i + 1:j])
            i = j + 1
        else:
            i += 1
    return out


class Node:
    """명령 하나: 단순 명령이면 toks, 묶음이면 kind 와 속(cond · body)."""

    def __init__(self, kind):
        self.kind, self.toks, self.cond, self.body, self.tail = kind, [], [], [], []
        self.before, self.after, self.text, self.turned = '', '', '', False


class Parser:
    """낱말 목록을 명령의 나무로 묶는다."""

    def __init__(self, toks):
        self.toks, self.i = toks, 0

    def list(self, stop):
        """stop 에 든 말이 나올 때까지의 명령들. 앞뒤 이음말(before · after)을 함께 적는다."""
        out, before = [], ''
        while self.i < len(self.toks):
            kind, val = self.toks[self.i]
            if kind in 'wo' and val in stop:
                return out
            if kind == 'o' and val != '(':
                if val == ')' or val in (';;', ';&', ';;&'):
                    raise Unclear
                if not (val == '\n' and before):
                    before = val
                if out and not out[-1].after:
                    out[-1].after = val
                self.i += 1
                continue
            node = self.one()
            node.before = before if before in LINKED else ''
            before = ''
            out.append(node)
        if stop:
            raise Unclear
        return out

    def one(self):
        kind, val = self.toks[self.i]
        if (kind, val) == ('o', '('):
            if self.toks[self.i + 1:self.i + 2] == [('o', '(')]:
                return self.arith()
            self.i += 1
            node = Node('group')
            node.body = self.list({')'})
            self.i += 1
        elif kind == 'w' and val in ('!', 'time'):
            self.i += 1
            node = self.one()
            node.turned = node.turned or val == '!'
            return node
        elif kind == 'w' and val in OPEN:
            node = self.compound(val)
        elif kind == 'w' and val == 'function':
            raise Unclear
        else:
            node = Node('cmd')
            while self.i < len(self.toks) and self.toks[self.i][0] != 'o':
                node.toks.append(self.toks[self.i])
                self.i += 1
            if len(node.toks) == 1 and self.toks[self.i:self.i + 2] == [('o', '('), ('o', ')')]:
                self.i += 2
                while self.toks[self.i:self.i + 1] == [('o', '\n')]:
                    self.i += 1
                node.kind, node.text, node.body = 'func', node.toks[0][1], [self.one()]
            return node
        while self.i < len(self.toks) and self.toks[self.i][0] != 'o':
            node.tail.append(self.toks[self.i])
            self.i += 1
        return node

    def arith(self):
        """(( … )) — 셈. 잠들지 않는다."""
        node, parts, depth = Node('arith'), [], 0
        while self.i < len(self.toks):
            kind, val = self.toks[self.i]
            if kind == 'h' or val in ('sleep', '\n'):
                raise Unclear
            depth += (val == '(') - (val == ')') if kind == 'o' else 0
            parts.append(val)
            self.i += 1
            if depth == 0:
                break
        node.text = ''.join(parts)
        return node

    def compound(self, val):
        self.i += 1
        node = Node(val)
        if val == '{':
            node.body = self.list({'}'})
        elif val in ('while', 'until'):
            node.cond = self.list({'do'})
            self.i += 1
            node.body = self.list({'done'})
        elif val in ('for', 'select'):
            if self.toks[self.i][0] == 'o':
                node.text = self.arith().text
            while self.toks[self.i] != ('w', 'do'):
                if self.toks[self.i][0] == 'w':
                    node.toks.append(self.toks[self.i])
                self.i += 1
            self.i += 1
            node.body = self.list({'done'})
        elif val == 'if':
            node.cond = self.list({'then'})
            self.i += 1
            node.body = self.list({'fi', 'else', 'elif'})
            while self.toks[self.i][1] != 'fi':
                word = self.toks[self.i][1]
                self.i += 1
                node.body.append(Node('skip'))
                if word == 'elif':
                    node.body += self.list({'then'})
                    self.i += 1
                node.body += self.list({'fi', 'else', 'elif'})
        else:
            # case — 가지의 무늬는 읽지 않는다: 잠들 수 있는 글이 있으면 모르는 것으로 친다
            depth, words = 1, []
            while depth:
                v = self.toks[self.i][1]
                depth += (v == 'case') - (v == 'esac')
                words.append(str(v))
                self.i += 1
            node.text = ' '.join(words)
            return node
        self.i += 1
        return node


# @pure text_of
# 역할: 명령 하나의 글을 낱말로 이어 낸다 — 횟수 한도와 셈 올리기를 글로 견주기 위해서다
# 종류: 조립
# 예: text_of(명령 [ $n -ge 3 ]) → "[ $n -ge 3 ]"
def text_of(node):
    return node.text if node.kind == 'arith' else ' '.join(v for k, v in node.toks if k == 'w')


# @pure deep
# 역할: 명령들과 그 속의 명령을 모두 늘어놓는다
# 종류: 꺼내기
# 예: deep([묶음{가, 나}]) → [묶음, 가, 나]
def deep(nodes):
    out = []
    for n in nodes:
        out += [n] + deep(n.cond + n.body)
    return out


# @pure changed
# 역할: 명령들이 값을 바꿀 수 있는 변수 이름들을 낸다
# 종류: 꺼내기
# 예: changed([n=1, read x]) → {"n", "read", "x"}
def changed(nodes):
    names = set()
    for n in deep(nodes):
        words = [v for k, v in n.toks if k == 'w']
        names.update(m.group(1) for m in (re.match(r'([A-Za-z_]\w*)\+?=', w) for w in words) if m)
        if n.kind in ('arith', 'for', 'select') or words[:1] and words[0] in ('let', 'read', 'unset', 'printf', 'export', 'local', 'declare', 'typeset'):
            names.update(re.findall(r'[A-Za-z_]\w*', n.text + ' ' + ' '.join(words)))
    return names


# @pure leaves
# 역할: 이 명령이 반드시 반복을 떠나는지 본다 — break · exit, 또는 그것으로 끝나는 묶음
# 종류: 판정/gate
# 예: leaves(명령 break) → True
def leaves(node):
    if node.kind == '{':
        return bool(node.body) and node.body[-1].before not in LINKED and leaves(node.body[-1])
    return node.kind == 'cmd' and re.fullmatch(r'break|exit(?: \d+)?', text_of(node)) is not None


# @pure limits
# 역할: while · until 반복을 반드시 끝내는 (이름, 한도, 몸통에서 물음) 들을 낸다 — 조건의 한도나 몸통 맨 위의 떠나기
# 종류: 꺼내기
# 예: limits(until [ -f a ] || [ $n -ge 11 ]) → [("n", 11, False)]
def limits(node):
    out = []
    links = {n.before for n in node.cond[1:]}
    want, joined = ('reach', '||') if node.kind == 'until' else ('under', '&&')
    for n in node.cond:
        got = None if n.turned else guard_of(text_of(n))
        if got and got[1] == want and links <= {joined}:
            out.append((got[0], got[2], False))
    for k, n in enumerate(node.body):
        if n.before in LINKED or n.turned:
            continue
        got = guard_of(text_of(n)) if n.kind in ('cmd', 'arith') else None
        if got and k + 1 < len(node.body) and leaves(node.body[k + 1]):
            if (got[1], node.body[k + 1].before) in (('reach', '&&'), ('under', '||')):
                out.append((got[0], got[2], True))
        if n.kind == 'if' and len(n.cond) == 1 and not n.cond[0].turned and n.body and not any(x.kind == 'skip' for x in n.body):
            got = guard_of(text_of(n.cond[0]))
            if got and got[1] == 'reach' and leaves(n.body[-1]) and n.body[-1].before not in LINKED:
                out.append((got[0], got[2], True))
    return out


class Clock:
    """앞에서 잠드는 시간의 위쪽 한도를 잰다."""

    def __init__(self):
        self.funcs, self.scripts, self.sent, self.depth = {}, {}, 0, 0

    def text(self, text, env):
        self.depth += 1
        if self.depth > 6:
            raise Unclear
        got = self.all(Parser(sw.lex(text)).list(set()), dict(env))
        self.depth -= 1
        return got

    def all(self, nodes, env):
        """명령들의 시간 합. & 로 보낸 이음은 따로 모은다 — 앞에서 도는 wait 가 그만큼 기다린다."""
        total = chain = 0
        said = ''
        for node in nodes:
            # 앞 명령이 낸 글을 받아 돌리는 해석기(… | bash) — 그 글이 잠들 수 있으면 모름
            said = said if node.before in ('|', '|&') else ''
            if LATE.search(said) and any(k == 'w' and sw.TOOLS.match(os.path.basename(v)) for n in deep([node]) for k, v in n.toks):
                chain = INF
            said += ' '.join(str(v) for n in deep([node]) for _, v in n.toks + n.tail)
            chain += self.node(node, env)
            if node.after == '&':
                self.sent += chain
                chain = 0
            elif node.after not in LINKED:
                total, chain = total + chain, 0
        return total + chain

    def node(self, node, env):
        if node.kind == 'group':
            return self.all(node.body, dict(env)) + self.subs(node.tail, env)
        if node.kind == '{':
            return self.some(node.body, env) + self.subs(node.tail, env)
        if node.kind in ('arith', 'skip'):
            env.update({name: [U] for name in changed([node])})
            return 0
        if node.kind == 'func':
            self.funcs[node.text] = INF         # 자기를 다시 부르면 끝을 모른다
            self.funcs[node.text] = self.all(node.body, {})
            return 0
        if node.kind == 'case':
            env.clear()
            return INF if LATE.search(node.text) or any(f in node.text for f, t in self.funcs.items() if t) else 0
        if node.kind == 'if':
            return self.some(node.cond, env) + self.some(node.body, env)
        if node.kind in ('for', 'select'):
            n = self.rounds(node)
            return self.subs(node.toks, env) + times(self.some(node.body + [node], env, node.body), n)
        if node.kind in ('while', 'until'):
            start = dict(env)
            ask = self.some(node.cond, env, None, node.body)
            cost = ask + self.some(node.body, env, None, node.cond)
            return 0 if cost == 0 else self.loop(node, start, cost, ask)
        return self.simple(node, env)

    def some(self, nodes, env, run=None, also=()):
        """돌지 않거나 여러 번 돌 수 있는 명령들 — 그 안에서 바뀌는 변수는 모르는 값이 된다."""
        env.update({name: [U] for name in changed(list(nodes) + list(also))})
        return self.all(nodes if run is None else run, dict(env))

    def rounds(self, node):
        words = [v for k, v in node.toks]
        if node.text:
            m = re.fullmatch(r'\(\((\w+)=(\d+);\1(<=?)(\d+);(?:\1\+\+|\+\+\1)\)\)', node.text.replace(' ', ''))
            return max(0, int(m.group(4)) - int(m.group(2)) + (m.group(3) == '<=')) if m and m.group(1) not in changed(node.body) else INF
        if words[1:2] != ['in']:
            return INF
        n = 0
        for w in words[2:]:
            m = re.fullmatch(r'\{(\d+)\.\.(\d+)\}', w) or re.fullmatch(r'\$\(\s*seq\s+(?:(\d+)\s+)?(\d+)\s*\)', w)
            if m:
                n += abs(int(m.group(2)) - int(m.group(1) or 1)) + 1
            elif re.search(r'[$`*?{\[]', w):
                return INF
            else:
                n += 1
        return n

    def loop(self, node, env, cost, ask):
        """while · until: 명령에 적힌 횟수나 SECONDS 한도로 시간을 잰다 — 못 찾으면 끝없음."""
        best = INF
        inside = deep(node.cond + node.body)
        for name, limit, late in limits(node):
            if name == 'SECONDS':
                if name not in env and name not in changed([n for n in inside if not (n.kind == 'arith' and guard_of(n.text))]):
                    best = min(best, limit + cost)
                continue
            start = env.get(name, [])
            steps = [n for n in node.body if step_of(text_of(n)) == name and n.before not in LINKED and n.after not in ('|', '|&', '&')]
            others = [n for n in inside if n not in steps and name in changed([n]) and n.kind not in OPEN | {'group', 'func'} and not (n.kind == 'arith' and guard_of(n.text))]
            loose = [n for n in inside if text_of(n).split(' ')[0] in ('continue', 'eval', 'source', '.') or n.kind in ('case', 'func') or n.kind in ('for', 'select') and n.toks and n.toks[0][1] == name]
            if len(start) == 1 and start[0].isdigit() and steps and not others and not loose:
                best = min(best, times(cost, max(0, limit - int(start[0])) + (1 if late or ask else 0)))
        return best

    def subs(self, toks, env):
        """낱말 속의 $( … ) 와, 셸이 먼저 푸는 여기 문서 속의 $( … ) 가 잠드는 시간."""
        total = 0
        for kind, w in toks:
            got = inners(w) if kind == 'w' else inners(w[0], True) if kind == 'h' and not w[1] else []
            total += sum(self.text(x, env) for x in got if LATE.search(x) or LOOPS.search(x))
        return total

    def simple(self, node, env):
        words, heres, files, k = [], [], [], 0
        while k < len(node.toks):
            kind, val = node.toks[k]
            if kind == 'r':
                k += 1
                if '>' in val and k < len(node.toks) and node.toks[k][0] == 'w':
                    files.append(node.toks[k][1])
                elif val == '<<<' and k < len(node.toks) and node.toks[k][0] == 'w':
                    heres.append(sw.expand(node.toks[k][1], env, None)[0])
            elif kind == 'h':
                heres.append(val[0])
            else:
                words.append(val)
            k += 1
        total = self.subs(node.toks, env)
        given = dict(env)
        while words and re.match(r'[A-Za-z_]\w*\+?=', words[0]):
            m = re.match(r'([A-Za-z_]\w*)(\+?)=', words[0])
            unsure = m.group(2) or node.before in LINKED or node.after in ('|', '|&')
            given[m.group(1)] = [U] if unsure else sw.expand(words[0][m.end():], given, None)
            words = words[1:]
        if not words:
            env.update(given)
            return total
        env.update({name: [U] for name in changed([node])})
        if any(os.path.basename(w) in sw.SHELLS | {'source', '.'} for w in words) and any(w.startswith('$(') and LATE.search(w) for w in words):
            return INF                          # bash <( … ) — 그 글이 낸 글을 돌린다
        args = []
        for w in words:
            got = sw.expand(w, env, None)
            args.append(got[0] if len(got) == 1 else U)
        return total + self.call(args, heres, [sw.expand(f, env, None)[0] for f in files], env)

    def call(self, at, heres, files, env):
        name = os.path.basename(at[0])
        while name in FRONT and len(at) > 1:
            at = at[1:]
            while len(at) > 1 and re.match(r'-|[A-Za-z_]\w*=|\d+$', at[0]):
                at = at[1:]
            name = os.path.basename(at[0])
        if name in ('timeout', 'gtimeout'):
            at = at[1:]
            while len(at) > 1 and at[0].startswith('-'):
                at = at[2 if at[0] in ('-k', '-s') else 1:]
            return min(seconds(at[:1]) or INF, self.call(at[1:], heres, files, env)) if len(at) > 1 else 0
        if name == 'sleep':
            return seconds(at[1:])
        if name == 'xargs' and 'sleep' in at or name == 'tail' and any(a.startswith('--pid') for a in at):
            return INF
        if name == 'wait':
            return self.sent
        if at[0] in self.funcs:
            return self.funcs[at[0]]
        if name in ('cat', 'tee'):
            if heres:
                for f in files + (at[1:] if name == 'tee' else []):
                    self.scripts[os.path.basename(f)] = heres[-1]
            return 0
        if name in PLAIN:
            return 0
        if name == 'eval':
            return self.text(' '.join(at[1:]), env)
        if name in sw.SHELLS:
            for k, a in enumerate(at[1:], 1):
                if re.match(r'-[A-Za-z]*c$', a) and k + 1 < len(at):
                    return self.text(at[k + 1], {})
                if not a.startswith('-'):
                    break
            if heres and all(a.startswith('-') for a in at[1:]):
                return self.text(heres[-1], {})
        for a in at:                            # 이 명령이 쓴 스크립트를 돌린다
            body = self.scripts.get(os.path.basename(a))
            if body is not None:
                if name in sw.SHELLS or name in ('.', 'source') or a == at[0]:
                    return self.text(body, {})
                if LATE.search(body):
                    return INF
        if LATE.search(' '.join(at[1:])) or any(LATE.search(h) for h in heres):
            return INF                          # 다른 도구에 넘긴 글이 잠들 수 있다 — 모름
        return 0


# @pure waits
# 역할: 셸 명령 글이 앞에서 잠드는 시간의 위쪽 한도(초)를 낸다 — 한도를 알 수 없으면 끝없음
# 종류: 재기
# 예: waits("sleep 50; cat a") → 50.0
# 예: waits("(sleep 90; echo 1) & sleep 5") → 5.0
# 예: waits("n=0; until [ -f a ] || [ $n -ge 11 ]; do n=$((n+1)); sleep 5; done") → 55.0
# 예: waits("until [ -f a ]; do sleep 1; done") → inf
def waits(cmd):
    return Clock().text(cmd, {})


# @effect main
# 이유: 표준 입력의 명령 글을 읽고 한도와 견준 답을 표준 출력에 낸다 — 끝까지 읽지 못하면 아무것도 내지 않는다
def main():
    cmd = sys.stdin.buffer.read().decode('utf-8', 'replace').replace(U, '')
    limit = float(sys.argv[1]) if len(sys.argv) > 1 else 60.0
    try:
        got = waits(cmd)
    except (Unclear, RecursionError, IndexError, ValueError, TypeError):
        return
    print('short' if got < limit else 'long')


if __name__ == '__main__':
    main()
