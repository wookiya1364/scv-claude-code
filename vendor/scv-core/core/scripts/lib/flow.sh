#!/usr/bin/env bash
# lib/flow.sh — 검토 자료의 순수부: 흐름 자료(칸 · 화살표) 검사, 칸의 자리, 흐름 그림, 실행 기록, 재생 화면, 두 문의 판정.
# 파일 읽기 · 쓰기와 명령 실행은 scripts/flow.sh.
#
# 왜: 사람이 모델이 만든 것을 검토하는 품을 줄인다. 만들기 전에는 동작을 흐름 그림으로 보고, 만든 뒤에는 실제 로그가
# 그 흐름의 어느 칸을 지났는지 한 화면에서 본다(사용자 요청 2026-12-06). 흐름을 자료로 적으면 같은 자료에서 그림과 재생
# 화면이 같은 틀로 나온다 — 손으로 그린 그림은 매번 틀이 다르고 재생 화면과 이어지지 않는다.
# bash 3.2(맥 기본)에서도 돈다. jq 1.6 에 있는 것만 쓴다.
# 계획 20261206-wookiya1364-review-flow-replay-gallery.

# shellcheck source=text.sh
declare -F scv_html_escape >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/text.sh"

# 함수 밖의 상수 — 순수성 검사기는 함수 본문만 보므로, 리다이렉션처럼 보이는 문자와 jq 프로그램 · 페이지의 틀은 여기에 둔다.

# jq 공용: 시작 칸 · 이웃 · 시작에서의 거리 · 칸의 자리.
_SCV_FLOW_JQ_DEFS='
def starts: (.nodes // []) as $n
  | ([$n[] | select(.kind == "start") | .id]) as $s
  | if ($s|length) != 0 then $s else [$n[0].id] end;
def adj: reduce (.edges // [])[] as $e ({}; .[$e.from] += [$e.to]);
def dist: . as $g | ($g|adj) as $a | ($g|starts) as $st
  | { d: (reduce $st[] as $s ({}; .[$s] = 0)), f: $st, k: 0 }
  | until((.f|length) == 0;
      . as $s | ($s.k + 1) as $k
      | ([$s.f[] | ($a[.] // [])[]] | unique | map(select($s.d[.] == null))) as $nx
      | { d: (reduce $nx[] as $x ($s.d; .[$x] = $k)), f: $nx, k: $k })
  | .d;
def visit($out; $u): .c[$u] = 1
  | reduce ($out[$u] // [])[] as $e (.;
      if .c[$e.to] == 1 then .back[$e.i|tostring] = true
      elif .c[$e.to] == 2 then .
      else visit($out; $e.to) end)
  | .c[$u] = 2;
def layout: . as $g | ($g.nodes | map(.id)) as $ids
  | [ ($g.edges // []) | to_entries[] | {i: .key, from: .value.from, to: .value.to} ] as $all
  | (reduce $all[] as $e ({}; .[$e.from] += [$e])) as $out
  | (reduce ($g|starts)[] as $s ({c: {}, back: {}}; if .c[$s] == null then visit($out; $s) else . end)) as $seen
  | [ $all[] | select(($seen.c[.from] == 2) and ($seen.c[.to] == 2) and (($seen.back[.i|tostring] // false) | not)) ] as $fw
  | (reduce range(0; $ids|length) as $_ ((reduce $ids[] as $i ({}; .[$i] = 0));
       reduce $fw[] as $e (.; if .[$e.to] < (.[$e.from] + 1) then .[$e.to] = (.[$e.from] + 1) else . end))) as $rank
  | (reduce $fw[] as $e ({}; if .[$e.to] == null then .[$e.to] = $e else . end)) as $first
  | ([ $ids | to_entries[]
       | {id: .value, n: .key, r: $rank[.value], k: (if $first[.value] then $first[.value].i else (1000000 + .key) end)} ]
     | sort_by([.r, .k, .n])) as $order
  | (reduce $order[] as $o ({col: {}, used: {}};
       (if $first[$o.id] then (.col[$first[$o.id].from] // 0) else 0 end) as $want
       | (.used[$o.r|tostring] // {}) as $u
       | ($want | until(($u[tostring] // false) | not; . + 1)) as $c
       | .col[$o.id] = $c | .used[$o.r|tostring][$c|tostring] = true)) as $st
  | reduce $g.nodes[] as $nd ({};
      .[$nd.id] = (if (($nd.row|type) == "number") and (($nd.col|type) == "number")
                   then {row: $nd.row, col: $nd.col}
                   else {row: $rank[$nd.id], col: $st.col[$nd.id]} end));
'

_SCV_FLOW_JQ_CHECK='
def check: . as $g
| (.nodes // []) as $n | (.edges // []) as $e
| ([$n[] | .id // empty]) as $ids
| [
    (if ($n|length) < 2 then "칸이 2개보다 적음" else empty end),
    ($n | to_entries[] | select(((.value.id|type) != "string") or ((.value.label|type) != "string") or (.value.label == ""))
        | "칸에 id 또는 label 이 없음: \(.key + 1)번째"),
    ($ids | group_by(.)[] | select(length > 1) | "칸 이름이 겹침: \(.[0])"),
    ($ids[] | select(type == "string") | select(test("^[A-Za-z0-9][A-Za-z0-9_-]*$") | not)
        | "칸 이름은 영문 · 숫자 · - · _ 만 쓴다: \(.)"),
    ($n[] | select((.label|type) == "string") | select((.label|length) > 24) | "칸의 글이 김(24자까지): \(.id)"),
    ($n[] | select(.kind != null) | select(.kind as $k | ["start","step","decision","end"] | index($k) | not)
        | "모르는 kind: \(.id) (\(.kind))"),
    ($e[] | select((.from as $f | $ids | index($f) | not) or (.to as $t | $ids | index($t) | not))
        | "없는 칸을 가리키는 화살표: \(.from) → \(.to)"),
    (if (($n|length) >= 2) and all($n[]; (.id|type) == "string")
     then ($g|dist) as $d | $ids[] | select($d[.] == null) | "시작에서 닿지 않는 칸: \(.)"
     else empty end)
  ];
(try (fromjson | check) catch ["JSON 이 아니거나 모양이 틀림"]) | .[]
'

_SCV_FLOW_JQ_LAYOUT_MAIN='
. as $g | ($g|layout) as $p | $g.nodes[] | "\(.id)\t\($p[.id].row)\t\($p[.id].col)"
'

# 그림의 치수: 칸 한 자리 176 × 96, 네모 148 × 48, 마름모 164 × 68. 모두 짝수 — 반으로 나눠도 정수다.
_SCV_FLOW_JQ_SVG_MAIN='
def lines2($max): if length <= $max then [.]
  else (split(" ")) as $w
    | if ($w|length) < 2 then [.]
      else ([range(1; $w|length)]
            | map({l: ($w[:.]|join(" ")), r: ($w[.:]|join(" "))})
            | min_by(((.l|length) - (.r|length)) | if . < 0 then -. else . end)
            | [.l, .r])
      end
  end;
def pts: map("\(.[0]),\(.[1])") | join(" ");
def head($x; $y; $dir):
  if $dir == "down" then [[$x - 4, $y - 7], [$x + 4, $y - 7], [$x, $y]]
  elif $dir == "up" then [[$x - 4, $y + 7], [$x + 4, $y + 7], [$x, $y]]
  elif $dir == "left" then [[$x + 7, $y - 4], [$x + 7, $y + 4], [$x, $y]]
  else [[$x - 7, $y - 4], [$x - 7, $y + 4], [$x, $y]] end;
. as $g | ($g|layout) as $p
| (reduce $g.nodes[] as $nd ({};
     ($p[$nd.id]) as $q
     | .[$nd.id] = { x: (14 + $q.col * 176 + 88), y: (14 + $q.row * 96 + 48),
                     hw: (if $nd.kind == "decision" then 82 else 74 end),
                     hh: (if $nd.kind == "decision" then 34 else 24 end),
                     row: $q.row, col: $q.col })) as $b
| ([$p[] | .col] | max) as $maxc | ([$p[] | .row] | max) as $maxr
| (28 + ($maxc + 1) * 176) as $W | (28 + ($maxr + 1) * 96) as $H
| [ "<svg viewBox=\"0 0 \($W) \($H)\" role=\"img\" aria-label=\"\(($g.title // "흐름")|@html)\">",
    ( ($g.edges // [])[] | . as $e | $b[$e.from] as $u | $b[$e.to] as $v
      | ($v.row - $u.row) as $dr | ($v.col - $u.col) as $dc
      | (if $dc < 0 then -1 else 1 end) as $s
      | ( if ($dr == 1) and ($dc == 0) then
            { p: [[$u.x, $u.y + $u.hh], [$v.x, $v.y - $v.hh]], dir: "down", lx: ($u.x + 8), ly: ($u.y + $u.hh + 14), a: "start" }
          elif ($dr >= 1) and ($dc != 0) then
            { p: [[$u.x + $s * $u.hw, $u.y], [$v.x, $u.y], [$v.x, $v.y - $v.hh]], dir: "down",
              lx: ($u.x + $s * ($u.hw + 6)), ly: ($u.y - 6), a: (if $s == 1 then "start" else "end" end) }
          elif ($dr == 0) and ($dc != 0) then
            { p: [[$u.x + $s * $u.hw, $u.y], [$v.x - $s * $v.hw, $v.y]], dir: (if $s == 1 then "right" else "left" end),
              lx: ($u.x + $s * ($u.hw + 6)), ly: ($u.y - 6), a: (if $s == 1 then "start" else "end" end) }
          elif ($dr < 0) and ($dc != 0) then
            (if $u.x < $v.x then -1 else 1 end) as $t
            | { p: [[$u.x + $t * $u.hw, $u.y], [$u.x + $t * 86, $u.y], [$u.x + $t * 86, $v.y], [$v.x + $t * $v.hw, $v.y]],
                dir: (if $t == 1 then "left" else "right" end),
                lx: ($u.x + $t * 80), ly: ($u.y - $u.hh - 6), a: (if $t == 1 then "end" else "start" end) }
          else
            { p: [[$u.x + $u.hw, $u.y], [$u.x + 86, $u.y], [$u.x + 86, $v.y], [$v.x + $v.hw, $v.y]], dir: "left",
              lx: ($u.x + $u.hw + 4), ly: ($u.y - 6), a: "start" }
          end ) as $r
      | ($r.p[-1]) as $tip
      | "<g class=\"edge\" id=\"e-\($e.from)--\($e.to)\"><polyline class=\"ln\" points=\"\($r.p|pts)\"/><polygon class=\"hd\" points=\"\(head($tip[0]; $tip[1]; $r.dir)|pts)\"/>"
        + (if (($e.label // "") != "") then "<text x=\"\($r.lx)\" y=\"\($r.ly)\" text-anchor=\"\($r.a)\">\($e.label|@html)</text>" else "" end)
        + "</g>" ),
    ( $g.nodes[] | . as $nd | $b[$nd.id] as $q | ($nd.kind // "step") as $k
      | ($nd.label | lines2(if $k == "decision" then 8 else 11 end)) as $ls
      | "<g class=\"node k-\($k)\" id=\"n-\($nd.id)\">"
        + (if $k == "decision"
           then "<polygon class=\"shape\" points=\"\([[$q.x, $q.y - $q.hh], [$q.x + $q.hw, $q.y], [$q.x, $q.y + $q.hh], [$q.x - $q.hw, $q.y]]|pts)\"/>"
           else "<rect class=\"shape\" x=\"\($q.x - $q.hw)\" y=\"\($q.y - $q.hh)\" width=\"\($q.hw * 2)\" height=\"\($q.hh * 2)\" rx=\"\(if ($k == "start") or ($k == "end") then 24 else 6 end)\"/>"
           end)
        + (if ($ls|length) == 1
           then "<text x=\"\($q.x)\" y=\"\($q.y + 4)\">\($ls[0]|@html)</text>"
           else "<text x=\"\($q.x)\" y=\"\($q.y - 4)\">\($ls[0]|@html)</text><text x=\"\($q.x)\" y=\"\($q.y + 12)\">\($ls[1]|@html)</text>"
           end)
        + "</g>" ),
    "</svg>"
  ] | join("\n")
'

# 실행 한 번 → 기록 줄들. 표시(--mark)가 맞은 출력 줄마다 한 단계, 하나도 안 맞으면 실행 전체가 한 단계.
_SCV_FLOW_JQ_EVENTS='
def ids: split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length != 0));
def tail($n): if length <= $n then {out: ., cut: false} else {out: .[(length - $n):], cut: true} end;
($marks | split("\n") | map(select(test("=")))
  | map(capture("^(?<t>.*)=(?<n>[^=]*)$") | { text: .t, nodes: (.n | ids) })
  | map(select(.text != ""))) as $m
| ($out | split("\n")) as $lines
| [ $lines[] | . as $line
    | first($m[] | select(.text as $t | $line | contains($t))) // empty
    | { at: $at, "label": .text, cmd: $cmd, exit: ($code|tonumber), nodes: .nodes,
        ok: ($line | test("^\\s*(not ok|bad|fail|FAIL|error|ERROR|✖|✗|\\(fail\\))") | not) }
      + ($line | tail(500)) ] as $ev
| if ($ev|length) != 0 then $ev[]
  else { at: $at, "label": (if $name != "" then $name else $cmd[:40] end), cmd: $cmd, exit: ($code|tonumber),
         nodes: ($nodes|ids), ok: (($code|tonumber) == 0) } + ($out | tail(2000))
  end
'

_SCV_FLOW_JQ_UNVISITED='
($trace | split("\n") | map(select(length != 0) | fromjson? | .nodes[]?) | unique) as $seen
| (.nodes // [])[] | .id | select(. as $i | $seen | index($i) | not)
'

# 재생 화면 안에 싣는 자료: 단계들과 칸의 글. "</" 는 스크립트 칸을 닫지 못하게 바꾼다.
_SCV_FLOW_JQ_DATA='
{ steps: ($trace | split("\n") | map(select(length != 0) | fromjson?)
          | map({"label": (.label // ""), cmd: (.cmd // ""), out: (.out // ""), ok: (.ok // false), cut: (.cut // false), nodes: (.nodes // [])})),
  labels: (reduce (.nodes // [])[] as $n ({}; .[$n.id] = $n.label)) }
| tojson | gsub("</"; "<\\/")
'

_SCV_FLOW_JQ_STEPS='.steps|length'

_SCV_FLOW_JQ_COUNTS='"\((.nodes // [])|length)\t\((.edges // [])|length)"'

_SCV_FLOW_CSS=':root{--bg:#f4f6f8;--panel:#fff;--ink:#17222d;--muted:#5d6b79;--line:#cfd8e0;--accent:#0b6bcb;--accent-ink:#fff;--seen:#1f8a5b;--seen-bg:#e3f4ec;--stop:#b4472b;--stop-bg:#fbe9e3;--body:"Apple SD Gothic Neo","Malgun Gothic","Noto Sans KR",system-ui,sans-serif;--mono:ui-monospace,"SF Mono",Menlo,Consolas,monospace}
@media (prefers-color-scheme:dark){:root:not([data-theme="light"]){color-scheme:dark;--bg:#10161c;--panel:#18212a;--ink:#e6edf3;--muted:#94a3b1;--line:#33414e;--accent:#4da3ff;--accent-ink:#06121f;--seen:#4cc38a;--seen-bg:#153326;--stop:#f08a6c;--stop-bg:#3a1f17}}
:root[data-theme="dark"]{color-scheme:dark;--bg:#10161c;--panel:#18212a;--ink:#e6edf3;--muted:#94a3b1;--line:#33414e;--accent:#4da3ff;--accent-ink:#06121f;--seen:#4cc38a;--seen-bg:#153326;--stop:#f08a6c;--stop-bg:#3a1f17}
*{box-sizing:border-box}html,body{margin:0}
body{background:var(--bg);color:var(--ink);font-family:var(--body);font-size:15px;line-height:1.55}
main{max-width:1040px;margin:0 auto;padding:24px 16px 48px;display:flex;flex-direction:column;gap:16px}
h1{font-size:21px;font-weight:600;margin:0}p{margin:0}.lead{color:var(--muted)}.note{font-size:13px;color:var(--muted)}
.player{background:var(--panel);border:1px solid var(--line);border-radius:10px;overflow:hidden}
.bar-top{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;padding:10px 14px;border-bottom:1px solid var(--line)}
.bar-top .title{font-weight:600;margin-right:auto}
.bar-top button{font:inherit;font-size:14px;padding:5px 12px;border-radius:6px;border:1px solid var(--line);background:var(--bg);color:var(--ink);cursor:pointer}
.bar-top button.main{background:var(--accent);border-color:var(--accent);color:var(--accent-ink);font-weight:600}
.bar-top button:focus-visible{outline:2px solid var(--accent);outline-offset:2px}
.bar-top .count{font-variant-numeric:tabular-nums;color:var(--muted);font-size:13px;min-width:5ch;text-align:right}
.split{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.1fr)}
.pane{padding:14px;min-width:0}.pane + .pane{border-left:1px solid var(--line)}
.pane h2{margin:0 0 10px;font-size:12px;font-weight:600;color:var(--muted);letter-spacing:.04em}
.log{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:8px;max-height:72vh;overflow:auto}
.log li{border:1px solid var(--line);border-radius:8px;padding:8px 10px;display:flex;flex-direction:column;gap:4px;cursor:pointer}
.log li.later{opacity:.38}.log li.now{border-color:var(--accent);box-shadow:inset 3px 0 0 var(--accent)}
.log .head{display:flex;flex-wrap:wrap;gap:8px;align-items:center;font-size:13px;font-weight:600}
.log .pill{font-size:12px;font-weight:600;border-radius:999px;padding:0 8px}
.log .pill.pass{color:var(--seen);background:var(--seen-bg)}.log .pill.stop{color:var(--stop);background:var(--stop-bg)}
.log .to{font-weight:400;color:var(--muted)}
.log code{font-family:var(--mono);font-size:12px;overflow-wrap:anywhere;white-space:pre-wrap;color:var(--ink)}
.log code.out{color:var(--muted)}.log li.later code{display:none}
figure{margin:0;display:flex;flex-direction:column;gap:8px}
.flowbox{overflow-x:auto}figure svg{max-width:100%;height:auto;min-width:260px}
figcaption{font-size:13px;color:var(--muted)}.sum{font-weight:500;color:var(--ink)}
.node .shape{fill:var(--panel);stroke:var(--line);stroke-width:1.5}
.node text{fill:var(--muted);font-family:var(--body);font-size:12px;text-anchor:middle}
.plain .node .shape{stroke:var(--muted)}.plain .node text{fill:var(--ink)}.plain .edge .ln{stroke:var(--muted)}.plain .edge .hd{fill:var(--muted)}
.plain .node.k-decision .shape{stroke:var(--accent)}
.node.seen .shape{fill:var(--seen-bg);stroke:var(--seen)}.node.seen text{fill:var(--ink)}
.node.now .shape{fill:var(--accent);stroke:var(--accent)}.node.now text{fill:var(--accent-ink);font-weight:600}
.edge .ln{fill:none;stroke:var(--line);stroke-width:1.5}.edge .hd{fill:var(--line)}
.edge text{fill:var(--muted);font-family:var(--body);font-size:11px}
.edge.seen .ln{stroke:var(--seen)}.edge.seen .hd{fill:var(--seen)}
.edge.now .ln{stroke:var(--accent);stroke-width:2.5}.edge.now .hd{fill:var(--accent)}
.legend{display:flex;flex-wrap:wrap;gap:6px 14px;font-size:12px;color:var(--muted)}
.legend span::before{content:"";display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:5px;vertical-align:-1px;border:1.5px solid var(--line);background:var(--panel)}
.legend .l-now::before{background:var(--accent);border-color:var(--accent)}.legend .l-seen::before{background:var(--seen-bg);border-color:var(--seen)}
@media (max-width:720px){.split{grid-template-columns:minmax(0,1fr)}.pane.flow{order:-1;border-bottom:1px solid var(--line)}.pane + .pane{border-left:0}.log{max-height:none}}
@media (prefers-reduced-motion:no-preference){.node .shape,.edge .ln,.log li{transition:fill .25s,stroke .25s,opacity .25s,border-color .25s}}'

# 재생하는 동안 움직이는 것은 흐름 그림의 색뿐이다 — 페이지를 로그 쪽으로 옮기지 않는다(사용자, 2026-12-06: "재생을 할 때,
# 차트에서만 움직여야지"). 로그 칸이 제 안에서 넘겨 볼 수 있을 때만 그 칸 안에서 지금 단계로 맞춘다.
_SCV_FLOW_JS='(function(){
var D=JSON.parse(document.getElementById("flow-data").textContent),S=D.steps,L=D.labels,at=0,timer=null;
var log=document.getElementById("log"),nodes=[].slice.call(document.querySelectorAll(".node")),edges=[].slice.call(document.querySelectorAll(".edge"));
function mk(t,c,x){var e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e}
function path(s){var o={};s.nodes.forEach(function(n,i){o["n-"+n]=1;if(i)o["e-"+s.nodes[i-1]+"--"+n]=1});return o}
S.forEach(function(s,i){var li=mk("li"),h=mk("div","head");
h.appendChild(mk("span","",(i+1)+". "+s.label));h.appendChild(mk("span","pill "+(s.ok?"pass":"stop"),s.ok?"통과":"실패"));
var last=s.nodes[s.nodes.length-1];if(last&&L[last])h.appendChild(mk("span","to","→ "+L[last]));
li.appendChild(h);li.appendChild(mk("code","","$ "+s.cmd));li.appendChild(mk("code","out",(s.cut?"… (앞부분 줄임)\n":"")+s.out));
li.addEventListener("click",function(){stop();show(i)});log.appendChild(li)});
function show(i){at=Math.max(0,Math.min(S.length-1,i));var seen={},now=S.length?path(S[at]):{};
S.slice(0,at).forEach(function(s){var p=path(s);for(var k in p)seen[k]=1});
nodes.concat(edges).forEach(function(el){el.classList.toggle("now",!!now[el.id]);el.classList.toggle("seen",!now[el.id]&&!!seen[el.id])});
[].forEach.call(log.children,function(li,k){li.classList.toggle("now",k===at);li.classList.toggle("later",k>at)});
var cur=log.children[at];if(cur&&timer&&log.scrollHeight-log.clientHeight>1)log.scrollTop=cur.offsetTop-log.offsetTop;
document.getElementById("count").textContent=(S.length?at+1:0)+" / "+S.length;
var reached=nodes.filter(function(n){return now[n.id]||seen[n.id]}).length,left=nodes.length-reached;
document.getElementById("sum").textContent="칸 "+nodes.length+"개 중 "+reached+"개를 지남"+(at>=S.length-1?(left?" · 돌려 보지 않은 갈래 "+left+"개(색 없는 칸)":" · 돌려 보지 않은 갈래 없음"):"")}
var stop=function(){if(timer){clearInterval(timer);timer=null;document.getElementById("play").textContent="재생"}};
document.getElementById("prev").addEventListener("click",function(){stop();show(at-1)});
document.getElementById("next").addEventListener("click",function(){stop();show(at+1)});
document.getElementById("play").addEventListener("click",function(){if(timer){stop();return}if(at>=S.length-1)show(0);this.textContent="멈춤";
timer=setInterval(function(){if(at>=S.length-1){stop();return}show(at+1)},1600)});
show(0)})();'

# 두 페이지의 틀 — printf 의 형식 글이다(%s 자리에 값이 들어간다). 틀 안에 % 글자를 쓰려면 %% 로 적는다.
# 흐름 그림: 제목 · CSS · 제목 · 그림 · 칸 수 · 화살표 수
_SCV_FLOW_PAGE_FMT='<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>흐름 그림 — %s</title>
<style>%s</style>
</head>
<body>
<main>
<h1>%s</h1>
<p class="lead">만들기 전에 보는 흐름 그림입니다. 이 순서대로 만들고, 만든 뒤에는 같은 그림 위에서 실제 로그를 재생해 보입니다.</p>
<figure class="plain"><div class="flowbox">
%s
</div>
<figcaption>칸 %s개 · 화살표 %s개. 마름모는 갈림입니다.</figcaption></figure>
</main>
</body>
</html>
'

# 재생 화면: 제목 · CSS · 제목 · 단계 수 · 그림 · 기록 자료 · 스크립트
_SCV_FLOW_REPLAY_FMT='<!DOCTYPE html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>재생 화면 — %s</title>
<style>%s</style>
</head>
<body>
<main>
<h1>%s</h1>
<p class="lead">왼쪽은 실제로 돌린 명령과 그 출력이고, 오른쪽은 만들기 전에 본 흐름 그림입니다. 단계를 넘기면 그 단계가 지난 칸에 색이 칠해집니다.</p>
<div class="player">
<div class="bar-top"><span class="title">실제 로그 재생 · %s단계</span><button type="button" id="prev">이전</button><button type="button" id="next">다음</button><button type="button" id="play" class="main">재생</button><span class="count" id="count">0 / 0</span></div>
<div class="split">
<div class="pane"><h2>로그 (단계별)</h2><ol class="log" id="log"></ol></div>
<div class="pane flow"><h2>흐름 (지금 단계에 색칠)</h2><figure><div class="flowbox">
%s
</div>
<div class="legend"><span class="l-now">지금 단계</span><span class="l-seen">앞에서 지난 칸</span><span>아직 안 지난 칸</span></div>
<figcaption class="sum" id="sum"></figcaption></figure></div>
</div>
</div>
<p class="note">끝까지 넘겼을 때 색이 없는 칸은 한 번도 돌려 보지 않은 갈래입니다.</p>
</main>
<script type="application/json" id="flow-data">%s</script>
<script>%s</script>
</body>
</html>
'

# @pure
# 역할: 검토 자료 설정값을 세 값(off · flow · replay) 중 하나로 읽는다 — 없거나 모르는 값은 replay
# 종류: 고르기/flow
# 예: "" → "replay"
# 예: "OFF" → "off"
# 예: "flow" → "flow"
# 예: "yes" → "replay"
# <설정 SCV_REVIEW_VISUAL 의 글> → off | flow | replay. 기본이 replay 인 까닭: 검토 자료는 "꼭" 보여야 한다(사용자 요청 2026-12-06).
scv_review_mode() {
  case "${1:-}" in
    [oO][fF][fF]) printf 'off' ;;
    [fF][lL][oO][wW]) printf 'flow' ;;
    *) printf 'replay' ;;
  esac
}

# @deterministic
# 역할: 흐름 자료(칸 · 화살표 JSON)의 틀린 점을 한 줄씩 낸다 — 맞으면 빈 글 (jq 필요)
# 종류: 판정/flow
# 예: '{"nodes":[{"id":"a","label":"시작"},{"id":"b","label":"끝"}],"edges":[{"from":"a","to":"b"}]}' → ""
# 예: '{"nodes":[{"id":"a","label":"시작"},{"id":"a","label":"끝"}],"edges":[]}' → "칸 이름이 겹침: a"
# 예: '{"nodes":[{"id":"a","label":"시작"},{"id":"b","label":"끝"}],"edges":[{"from":"a","to":"c"}]}' → $'없는 칸을 가리키는 화살표: a → c\n시작에서 닿지 않는 칸: b'
# 예: "글" → "JSON 이 아니거나 모양이 틀림"
# <흐름 자료 글> → 틀린 점 줄들. 칸 이름은 그림의 이름표와 기록기의 칸 목록에 쓰이므로 영문 · 숫자 · - · _ 만 받는다.
scv_flow_check() {
  local json="${1:-}"
  printf '%s' "$json" | jq -Rrs "$_SCV_FLOW_JQ_DEFS$_SCV_FLOW_JQ_CHECK"
}

# @deterministic
# 역할: 흐름 자료의 칸마다 줄 · 열을 "칸<TAB>줄<TAB>열" 로 낸다 — 줄은 시작에서 가장 먼 길, 열은 들어오는 첫 화살표의 순서 (jq 필요)
# 종류: 변환/flow
# 예: '{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"edges":[{"from":"a","to":"b"},{"from":"a","to":"c"}]}' → $'a\t0\t0\nb\t1\t0\nc\t1\t1'
# 예: '{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B","row":3,"col":2}],"edges":[{"from":"a","to":"b"}]}' → $'a\t0\t0\nb\t3\t2'
# <흐름 자료 글> → 칸 줄들. 되돌아가는 화살표는 줄을 정할 때 빼므로 돌아오는 흐름에서도 끝난다. row · col 을 적은 칸은 그 값을 쓴다.
scv_flow_layout() {
  local json="${1:-}"
  printf '%s' "$json" | jq -r "$_SCV_FLOW_JQ_DEFS$_SCV_FLOW_JQ_LAYOUT_MAIN"
}

# @deterministic
# 역할: 흐름 자료를 SVG 글로 그린다 — 칸은 이름표 n-<id>, 화살표는 e-<from>--<to>, 갈림 칸은 마름모 (jq 필요)
# 종류: 조립/flow
# 예: '{"title":"T","nodes":[{"id":"a","label":"A","kind":"start"},{"id":"b","label":"B"}],"edges":[{"from":"a","to":"b","label":"예"}]}' → $'<svg viewBox="0 0 204 220" role="img" aria-label="T">\n<g class="edge" id="e-a--b"><polyline class="ln" points="102,86 102,134"/><polygon class="hd" points="98,127 106,127 102,134"/><text x="110" y="100" text-anchor="start">예</text></g>\n<g class="node k-start" id="n-a"><rect class="shape" x="28" y="38" width="148" height="48" rx="24"/><text x="102" y="66">A</text></g>\n<g class="node k-step" id="n-b"><rect class="shape" x="28" y="134" width="148" height="48" rx="6"/><text x="102" y="162">B</text></g>\n</svg>'
# <흐름 자료 글> → SVG 글. 색과 글꼴은 페이지의 CSS 가 정한다 — 그림 안에는 모양과 이름표만 있다. 같은 자료는 언제나 같은 글이 된다.
scv_flow_svg() {
  local json="${1:-}"
  printf '%s' "$json" | jq -r "$_SCV_FLOW_JQ_DEFS$_SCV_FLOW_JQ_SVG_MAIN"
}

# @deterministic
# 역할: 만들기 전에 보는 흐름 그림 페이지의 HTML 글을 만든다 — 제목 · 그림 · 칸과 화살표의 수 (jq 필요)
# 종류: 조립/flow
# 예: "T" "글" → [1]
# 예: "T" '{"nodes":[{"id":"a","label":"A"},{"id":"a","label":"B"}],"edges":[]}' → [1]
# <제목> <흐름 자료 글> → HTML 글 한 장. 밖의 주소를 부르지 않는다 — 파일 하나로 열린다.
# 자료가 틀리면 아무것도 내지 않고 1 로 끝난다(틀린 점은 scv_flow_check 가 말한다). 맞은 자료의 출력은 길어 예에 적지 않는다 — 시험 test-flow.sh 가 본다.
scv_flow_page() {
  local title="${1:-}" json="${2:-}" svg counts n e t
  [[ -z "$(scv_flow_check "$json")" ]] || return 1
  svg="$(scv_flow_svg "$json")"
  counts="$(printf '%s' "$json" | jq -r "$_SCV_FLOW_JQ_COUNTS")"
  n="${counts%%$'\t'*}"; e="${counts##*$'\t'}"
  t="$(scv_html_escape "$title")"
  printf "$_SCV_FLOW_PAGE_FMT" "$t" "$_SCV_FLOW_CSS" "$t" "$svg" "$n" "$e"
}

# @deterministic
# 역할: 실행 한 번(명령 · 출력 · 끝 코드)을 기록 줄들(JSON 한 줄씩)로 바꾼다 — 표시가 맞은 출력 줄마다 한 단계, 없으면 실행 전체가 한 단계 (jq 필요)
# 종류: 변환/flow
# 예: "t0" "첫실행" "printf hi" "hi" 0 "a,b" "" → '{"at":"t0","label":"첫실행","cmd":"printf hi","exit":0,"nodes":["a","b"],"ok":true,"out":"hi","cut":false}'
# 예: "t0" "" "run" $'ok W1 x\nbad W2 y' 1 "" $'W1=a,b\nW2=a,c' → $'{"at":"t0","label":"W1","cmd":"run","exit":1,"nodes":["a","b"],"ok":true,"out":"ok W1 x","cut":false}\n{"at":"t0","label":"W2","cmd":"run","exit":1,"nodes":["a","c"],"ok":false,"out":"bad W2 y","cut":false}'
# <때> <이름> <명령 글> <출력> <끝 코드> <칸들(쉼표)> <표시 줄들("글=칸들")> → 기록 줄들.
# 출력은 꾸미지 않는다: 실행 전체는 끝 2000자, 줄 하나는 끝 500자까지 그대로 싣고, 잘랐으면 cut 이 true 다.
scv_flow_events() {
  local at="${1:-}" label="${2:-}" cmd="${3:-}" out="${4:-}" code="${5:-0}" nodes="${6:-}" marks="${7:-}"
  case "$code" in ''|*[!0-9]*) code=1 ;; esac
  jq -cn --arg at "$at" --arg name "$label" --arg cmd "$cmd" --arg out "$out" --arg code "$code" \
    --arg nodes "$nodes" --arg marks "$marks" "$_SCV_FLOW_JQ_EVENTS"
}

# @deterministic
# 역할: 기록에서 한 번도 지나지 않은 칸의 이름을 한 줄씩 낸다 — 모두 지났으면 빈 글 (jq 필요)
# 종류: 꺼내기/flow
# 예: '{"nodes":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"edges":[]}' '{"nodes":["a","b"]}' → "c"
# 예: '{"nodes":[{"id":"a","label":"A"}],"edges":[]}' '{"nodes":["a"]}' → ""
# <흐름 자료 글> <기록 줄들> → 칸 이름 줄들. 끝까지 색이 없는 칸 = 돌려 보지 않은 갈래.
scv_flow_unvisited() {
  local json="${1:-}" trace="${2:-}"
  printf '%s' "$json" | jq -r --arg trace "$trace" "$_SCV_FLOW_JQ_UNVISITED"
}

# @deterministic
# 역할: 만든 뒤에 보는 재생 화면의 HTML 글을 만든다 — 위 줄(제목 · 이전 · 다음 · 재생 · 번호), 로그 칸, 흐름 칸(범례 · 지난 칸 수), 기록 자료 (jq 필요)
# 종류: 조립/flow
# 예: "T" "글" "" → [1]
# <제목> <흐름 자료 글> <기록 줄들> → HTML 글 한 장. 페이지의 스크립트는 단계 번호에 따라 칸과 화살표의 색 이름만 바꾼다.
# 자료가 틀리면 아무것도 내지 않고 1 로 끝난다. 맞은 자료의 출력은 길어 예에 적지 않는다 — 시험 test-flow.sh 가 본다.
scv_flow_replay_page() {
  local title="${1:-}" json="${2:-}" trace="${3:-}" svg data t steps
  [[ -z "$(scv_flow_check "$json")" ]] || return 1
  svg="$(scv_flow_svg "$json")"
  data="$(printf '%s' "$json" | jq -r --arg trace "$trace" "$_SCV_FLOW_JQ_DATA")"
  steps="$(printf '%s' "$data" | jq -r "$_SCV_FLOW_JQ_STEPS")"
  t="$(scv_html_escape "$title")"
  printf "$_SCV_FLOW_REPLAY_FMT" "$t" "$_SCV_FLOW_CSS" "$t" "$steps" "$svg" "$data" "$_SCV_FLOW_JS"
}

# @pure
# 역할: 흐름 그림이 없는 계획의 코드 쓰기를 막을지 정한다 — 설정이 꺼졌거나, 계획에 표시가 없거나, scv 안 · 프로젝트 밖 파일이면 지나간다
# 종류: 판정/flow
# 예: replay replay no "src/a.ts" → "deny"
# 예: flow flow no "src/a.ts" → "deny"
# 예: replay replay yes "src/a.ts" → "allow"
# 예: off replay no "src/a.ts" → "allow"
# 예: replay "" no "src/a.ts" → "allow"
# 예: replay replay no "scv/promote/x/FLOW.json" → "allow"
# 예: replay replay no "/tmp/x" → "allow"
# <설정값 off|flow|replay> <계획의 표시(review_visual)> <흐름 그림 있음 yes|no> <프로젝트 기준 경로> → deny | allow.
# 표시는 계획을 쓸 때의 설정값이다 — 표시가 없는 계획(이 기능 전에 만든 계획)은 걸리지 않는다.
scv_flow_gate() {
  local mode="${1:-replay}" mark="${2:-}" has="${3:-no}" rel="${4:-}"
  if [[ "$mode" != off && ( "$mark" == flow || "$mark" == replay ) && "$has" != yes && -n "$rel" && "$rel" != /* && "$rel" != scv/* ]]; then
    printf 'deny'
  else
    printf 'allow'
  fi
}

# @pure
# 역할: 재생 화면이 없거나 낡은 계획의 끝 질문 · 보관을 막을지 정한다 — 질문은 한 턴에 한 번, 보관은 재생 화면이 생길 때까지
# 종류: 판정/flow
# 예: replay replay missing ask 0 → "deny"
# 예: replay replay missing ask 1 → "allow"
# 예: replay replay stale ask 0 → "deny"
# 예: replay replay ok ask 0 → "allow"
# 예: replay replay missing archive 1 → "deny"
# 예: replay flow missing archive 0 → "allow"
# 예: off replay missing archive 0 → "allow"
# <설정값> <계획의 표시> <재생 화면 ok|missing|stale> <자리 ask|archive> <이번 턴에 이미 막음 0|1> → deny | allow.
# 질문을 끝없이 막지 않는 까닭: 되돌릴 수 없는 일의 확인 질문까지 막히면 안 된다. 보관이 마지막 문이다.
scv_flow_end_gate() {
  local mode="${1:-replay}" mark="${2:-}" state="${3:-missing}" where="${4:-ask}" denied="${5:-0}"
  if [[ "$mode" == off || "$mark" != replay || "$state" == ok ]]; then printf 'allow'; return 0; fi
  if [[ "$where" == archive || "$denied" != 1 ]]; then printf 'deny'; else printf 'allow'; fi
}

# @pure
# 역할: 경로가 계획 글(계획 폴더 바로 아래의 PLAN.md) 자리인지 읽어 계획 폴더 이름을 낸다 — 아니면 빈 글
# 종류: 고르기/flow
# 예: "scv/promote/p-a/PLAN.md" → "p-a"
# 예: "./scv/promote/p-a/PLAN.md" → "p-a"
# 예: "FE/scv/promote/p-a/PLAN.md" "FE/scv/promote" → "p-a"
# 예: "scv/promote/p-a/TESTS.md" → ""
# 예: "scv/promote/p-a/sub/PLAN.md" → ""
# 예: "scv/archive/p-a/PLAN.md" → ""
# 예: "src/PLAN.md" → ""
# <프로젝트 기준 경로> [계획 폴더들의 자리, 기본 scv/promote] → 계획 폴더 이름 | 빈 글.
scv_flow_plan_path() {
  local rel="${1:-}" root="${2:-scv/promote}" name
  rel="${rel#./}"; root="${root%/}"
  [[ "$rel" == "$root"/*/PLAN.md ]] || return 0
  name="${rel#"$root"/}"; name="${name%/PLAN.md}"
  [[ -n "$name" && "$name" != */* ]] && printf '%s' "$name"
  return 0
}

# @pure
# 역할: 쓰려는 글에 검토 표시 줄(review_visual: flow | replay)이 있는지 읽는다
# 종류: 판정/flow
# 예: $'---\ntitle: a\nreview_visual: replay\n---\n# a' → "yes"
# 예: $'---\nreview_visual: flow   # 흐름 그림만\n---' → "yes"
# 예: $'cat > scv/promote/p/PLAN.md <<EOF\n---\nreview_visual: replay\n---\nEOF' → "yes"
# 예: $'---\ntitle: a\n---\n# a' → "no"
# 예: $'---\n# review_visual: replay\n---' → "no"
# 예: $'---\nreview_visual: off\n---' → "no"
# 예: "표시(review_visual: replay)가 있는 계획" → "no"
# <글 — 쓰기 도구의 내용 또는 셸 명령 글> → yes | no. 줄의 처음에 있는 표시만 센다(주석 줄 · 글 속의 낱말은 세지 않는다).
scv_flow_plan_mark() {
  local nl=$'\n' re
  re="(^|${nl})review_visual:[[:space:]]*(flow|replay)[[:space:]]*(#[^${nl}]*)?(${nl}|\$)"
  if [[ "${1:-}" =~ $re ]]; then printf 'yes'; else printf 'no'; fi
}

# @pure
# 역할: 새 계획 글의 쓰기를 막을지 정한다 — 검토 표시 없이 처음 쓰는 계획 글을 한 번 막아 계획 쓰기 액션을 다시 부르게 한다
# 종류: 판정/flow
# 예: replay p-a no no 0 → "deny"
# 예: flow p-a no no 0 → "deny"
# 예: off p-a no no 0 → "allow"
# 예: replay "" no no 0 → "allow"
# 예: replay p-a yes no 0 → "allow"
# 예: replay p-a no yes 0 → "allow"
# 예: replay p-a no no 1 → "allow"
# <설정값 off|flow|replay> <계획 폴더 이름(계획 글 자리가 아니면 빈 글)> <그 파일이 이미 있음 yes|no> <쓰는 글에 표시 있음 yes|no> <이 계획을 이미 막음 0|1> → deny | allow.
# 검토 자료(흐름 그림 · 표시)는 계획 쓰기 액션의 글이 만든다. 액션 없이 쓴 계획은 표시가 없어 흐름 그림 문을 그냥 지나갔다
# (2026-12-06 실제 세션: 옛 판의 액션 글이 대화에 남은 채 계획을 직접 썼고, 열린 계획 40개에 흐름 그림이 0개였다).
# 한 번만 막는 까닭: 액션을 쓸 수 없는 일(스크립트가 만드는 계획)까지 멈추면 안 된다. 이미 있는 계획 글의 고치기는 막지 않는다.
scv_flow_plan_gate() {
  local mode="${1:-replay}" folder="${2:-}" exists="${3:-no}" mark="${4:-no}" denied="${5:-0}"
  if [[ "$mode" != off && -n "$folder" && "$exists" != yes && "$mark" != yes && "$denied" != 1 ]]; then
    printf 'deny'
  else
    printf 'allow'
  fi
}
