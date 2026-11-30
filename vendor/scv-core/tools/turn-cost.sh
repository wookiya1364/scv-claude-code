#!/usr/bin/env bash
# turn-cost.sh — 세션 기록(JSONL)에서 사람이 시작한 턴마다 SCV 준비에 든 비용을 측정한다
# (계획 20261130-wookiya1364-help-rewrite-only 1단계 · 10단계의 전후 비교가 같은 도구를 쓴다).
#
# 쓰는 법: bash tools/turn-cost.sh <세션 기록.jsonl>
#   출력: 머리 줄 1개, 준비를 한 턴(도움말 스킬을 불렀거나 요청을 등록한 턴)마다 탭으로 나눈 줄 1개, 빈 줄, 요약 묶음.
#   기록의 글은 한 글자도 내지 않는다 — 수만 낸다.
#
# 턴: 곁가지(sidechain)가 아닌 user 항목 가운데 도구 결과 · 메타 · 요약본(compact summary) · 빈 글이 아니고
#     <task-notification · <local-command · <command-name 으로 시작하지 않는 것에서 시작한다. 다음 그런 항목 앞까지가 한 턴이다.
# 준비 호출의 종류:
#   skill     도움말 스킬 호출 (Skill, 스킬 이름이 help 또는 …:help)
#   body      스킬 호출 뒤에 실리는 도움말 본문 (메타 user 글, 첫 줄이 "Base directory for this skill" 로 시작하고 /skills/help 를 가리킴) — 호출 수에는 넣지 않는다
#   script    도움말 스크립트 (Bash, 명령에 help.sh · help-state.sh · "model-prompting.sh … mark" · "model-prompting.sh … guide")
#   protocol  규약 읽기 (Read, 경로에 /protocols/help/ · 또는 Bash, 명령에 /protocols/help/)
#   guide     가이드 읽기 (Read, 경로에 /prompting/ · 또는 Bash, 명령이 /prompting 폴더를 읽음 — 셸로 읽는 모델도 잡는다)
#   register  등록 (Bash, 명령에 model-prompting.sh 와 register)
#   record    대화 기록 (Bash, 명령에 journal-append.sh 와 conversations)
#   호출 하나는 한 종류로만 센다. 한 명령이 여러 종류에 맞으면 register · script · record · guide · protocol 차례로 먼저 맞는 것이다
#   (도움말 스크립트와 등록을 한 명령에 묶은 호출은 등록 하나다). 경로가 두 읽기에 다 맞으면 guide 다.
# 분량(바이트): 호출의 입력(JSON 한 줄로 적은 크기 — 모델이 쓴 것) + 그 호출의 결과 글(읽은 것). body 는 본문 글의 크기.
# 턴별 줄의 칸(18개):
#   turn  lead  prep  n_skill n_script n_protocol n_guide n_register n_record
#   b_skill b_body b_script b_protocol b_guide b_register b_record  b_total  secs
#   lead = 맨 앞 준비 묶음의 호출 수 — 다른 도구 호출이나 대화 기록 호출(일을 마친 뒤의 것)이 처음 나오기 전까지
#   prep = 턴 전체의 준비 호출 수
#   secs = 사용자 글에서 맨 앞 준비 묶음이 끝날 때(그 묶음의 마지막 결과 · 본문)까지의 초(소수 한 자리, 시각을 못 읽으면 "-")
# 요약 묶음: turns · lead_calls_median · prep_calls_median · secs_median, 이어서 종류마다 "bytes_<종류> <평균> <중앙값>".
#   도움말 스킬 호출도 등록도 없는 턴은 줄도 요약도 만들지 않는다 — 도움말을 부르지 않는 판(0.110.0+)의 턴은 등록으로 잡힌다.
#
# 파이프라인: 기록 줄 읽기(입구) → scv_cost_rows → scv_cost_summary → 출력(출구). 맥(bash 3.2) · 리눅스 공통, jq 필요.

set -u

COST_HEADER=$'turn\tlead\tprep\tn_skill\tn_script\tn_protocol\tn_guide\tn_register\tn_record\tb_skill\tb_body\tb_script\tb_protocol\tb_guide\tb_register\tb_record\tb_total\tsecs'

# @deterministic
# 역할: 세션 기록 줄들(표준입력)에서 준비를 한 턴(도움말 스킬 또는 등록)마다 준비 호출 수 · 종류별 분량 · 걸린 초를 탭으로 나눈 한 줄로 낸다
# 종류: 세기
# 예: <<< '{"type":"user","message":{"content":"hi"},"timestamp":"2026-01-01T00:00:00.000Z"}' → ""
# 예: <<< "" → ""
# 예: <<< $'{"type":"user","message":{"content":"go"},"timestamp":"2026-01-01T00:00:00.000Z"}\n{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"Skill","input":{"skill":"x:help"}}]},"timestamp":"2026-01-01T00:00:01.000Z"}\n{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"a","content":"ok"}]},"timestamp":"2026-01-01T00:00:02.500Z"}' → $'1\t1\t1\t1\t0\t0\t0\t0\t0\t20\t0\t0\t0\t0\t0\t0\t20\t2.5'
# 줄을 한 번만 훑는다 — 지금 턴 하나만 들고 가다가 다음 턴이 시작되면 줄을 낸다. JSON 이 아닌 줄은 건너뛴다.
# jq 글 안에 부등호를 쓰지 않는다(여는 꺾쇠는 \u003c 로, 크기 비교는 max 로): 순수성 검사가 부등호를 파일 읽기 · 쓰기와 가르지 못한다.
scv_cost_rows() {
  jq -Rrn '
    def txt:
      if type == "string" then .
      elif type == "array" then ([.[] | select(type == "object" and .type == "text") | (.text // "" | tostring)] | join("\n"))
      else "" end;
    def ms:
      if type != "string" then null
      else first((try (match("^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})([.]([0-9]+))?Z$") | .captures
                       | ((.[0].string + "Z") | fromdateiso8601) * 1000 + ((((.[2].string // "0") + "000")[0:3]) | tonumber)) catch null), null)
      end;
    def kind:
      (.name // "" | tostring) as $n | (.input // {}) as $i
      | if ($i | type) != "object" then "other"
        elif $n == "Skill" then
          (if (($i.skill // "") | tostring | test("(^|[:/])help$")) then "skill" else "other" end)
        elif $n == "Read" then
          (($i.file_path // "") | tostring) as $p
          | (if ($p | contains("/prompting/")) then "guide" elif ($p | contains("/protocols/help/")) then "protocol" else "other" end)
        elif $n == "Bash" then
          (($i.command // "") | tostring) as $c
          | (if ($c | test("model-prompting\\.sh")) and ($c | test("(^|[^A-Za-z0-9_-])register([^A-Za-z0-9_-]|$)")) then "register"
             elif ($c | test("(^|[^A-Za-z0-9_-])help(-state)?\\.sh([^A-Za-z0-9_-]|$)"))
                  or ($c | test("model-prompting\\.sh[^\\n;&|]*[ \\t](mark|guide)([^A-Za-z0-9_-]|$)")) then "script"
             elif ($c | test("journal-append\\.sh")) and ($c | contains("conversations")) then "record"
             elif ($c | test("/prompting[/\"\u0027 ;]")) then "guide"
             elif ($c | contains("/protocols/help/")) then "protocol"
             else "other" end)
        else "other" end;
    def wbytes: (.input // {} | tojson | utf8bytelength);
    def rbytes:
      .content
      | if type == "string" then utf8bytelength
        elif type == "array" then (([.[] | select(type == "object" and .type == "text") | (.text // "" | tostring | utf8bytelength)] | add) // 0)
        else 0 end;
    def events:
      select(type == "object" and .isSidechain != true)
      | (.timestamp | ms) as $t
      | if .type == "assistant" then
          (.message.content? | arrays | .[] | select(type == "object" and .type == "tool_use")
           | {e: "C", id: (.id // "" | tostring), k: kind, b: wbytes, t: $t})
        elif .type == "user" then
          (.message.content?) as $c
          | if ($c | type) == "array" and any($c[]; type == "object" and .type == "tool_result") then
              ($c[] | select(type == "object" and .type == "tool_result")
               | {e: "R", id: (.tool_use_id // "" | tostring), b: rbytes, t: $t})
            else
              ($c | txt) as $x
              | if .isMeta == true then
                  (if ($x | test("^Base directory for this skill[^\\n]*/skills/help([^A-Za-z0-9_-]|$)"))
                   then {e: "B", b: ($x | utf8bytelength), t: $t} else empty end)
                elif .isCompactSummary == true then empty
                elif ($x | test("^[ \\t\\r\\n]*$")) or ($x | test("^\u003c(task-notification|local-command|command-name)")) then empty
                else {e: "U", t: $t} end
            end
        else empty end;
    def newturn($n; $t):
      {n: $n, t0: $t, tend: $t, open: true, lead: 0, help: false, p: {},
       c: {skill: 0, script: 0, protocol: 0, guide: 0, register: 0, record: 0},
       b: {skill: 0, body: 0, script: 0, protocol: 0, guide: 0, register: 0, record: 0}};
    def later($t): [., $t] | max;
    def secs:
      if .t0 == null or .tend == null then "-"
      else (([.tend - .t0, 0] | max) / 100 | floor) as $x | "\($x / 10 | floor).\($x % 10)" end;
    def row:
      [.n, .lead, (.c | .skill + .script + .protocol + .guide + .register + .record),
       .c.skill, .c.script, .c.protocol, .c.guide, .c.register, .c.record,
       .b.skill, .b.body, .b.script, .b.protocol, .b.guide, .b.register, .b.record,
       (.b | .skill + .body + .script + .protocol + .guide + .register + .record), secs]
      | map(tostring) | join("\t");
    foreach ((inputs | (try fromjson catch empty) | events), {e: "END"}) as $ev
      ({cur: null, n: 0, out: null};
       .out = null
       | if $ev.e == "U" or $ev.e == "END" then
           .out = .cur | .n += 1 | .cur = (if $ev.e == "U" then newturn(.n; $ev.t) else null end)
         elif .cur == null then .
         elif $ev.e == "C" then
           (if $ev.k == "other" then .cur.open = false
            else (if $ev.k == "record" then .cur.open = false else . end)
                 | .cur.c[$ev.k] += 1 | .cur.b[$ev.k] += $ev.b
                 | .cur.p[$ev.id] = {k: $ev.k, lead: .cur.open}
                 | (if .cur.open then .cur.lead += 1 else . end)
                 | (if $ev.k == "skill" or $ev.k == "register" then .cur.help = true else . end)
            end)
         elif $ev.e == "R" then
           (.cur.p[$ev.id]) as $p
           | (if $p == null then .
              else .cur.b[$p.k] += $ev.b
                   | (if $p.lead then .cur.tend |= later($ev.t) else . end)
                   | del(.cur.p[$ev.id])
              end)
         elif $ev.e == "B" then
           .cur.b.body += $ev.b | (if .cur.open then .cur.tend |= later($ev.t) else . end)
         else . end;
       .out | select(. != null and .help) | row)
  '
}

# @deterministic
# 역할: 턴별 줄들(표준입력)을 요약 묶음으로 줄인다 — 턴 수, 준비 호출 · 초의 중앙값, 종류마다 분량의 평균과 중앙값
# 종류: 세기
# 예: <<< "" → $'turns\t0\nlead_calls_median\t-\nprep_calls_median\t-\nsecs_median\t-\nbytes_skill\t-\t-\nbytes_body\t-\t-\nbytes_script\t-\t-\nbytes_protocol\t-\t-\nbytes_guide\t-\t-\nbytes_register\t-\t-\nbytes_record\t-\t-\nbytes_total\t-\t-'
# 예: <<< $'1\t1\t1\t1\t0\t0\t0\t0\t0\t8\t0\t0\t0\t0\t0\t0\t8\t2.5' → $'turns\t1\nlead_calls_median\t1\nprep_calls_median\t1\nsecs_median\t2.5\nbytes_skill\t8\t8\nbytes_body\t0\t0\nbytes_script\t0\t0\nbytes_protocol\t0\t0\nbytes_guide\t0\t0\nbytes_register\t0\t0\nbytes_record\t0\t0\nbytes_total\t8\t8'
# 칸이 18개이고 첫 칸이 수인 줄만 센다(머리 줄 · 빈 줄은 건너뛴다). 평균은 정수로, 중앙값은 소수 한 자리로 반올림한다.
scv_cost_summary() {
  jq -Rrn '
    def med: if length == 0 then "-" else (sort as $s | (length / 2 | floor) as $h
      | (if length % 2 == 1 then $s[$h] else (($s[$h - 1] + $s[$h]) / 2) end) | (. * 10 | round) / 10) end;
    def mean: if length == 0 then "-" else (add / length | round) end;
    def col($rows; $i): [$rows[] | .[$i] | select(test("^[0-9]+([.][0-9]+)?$")) | tonumber];
    [inputs | split("\t") | select(length == 18 and (.[0] | test("^[0-9]+$")))] as $rows
    | (["turns", ($rows | length)],
       ["lead_calls_median", (col($rows; 1) | med)],
       ["prep_calls_median", (col($rows; 2) | med)],
       ["secs_median", (col($rows; 17) | med)],
       (["skill", 9], ["body", 10], ["script", 11], ["protocol", 12], ["guide", 13], ["register", 14], ["record", 15], ["total", 16]
        | . as $k | col($rows; $k[1]) | ["bytes_" + $k[0], mean, med]))
    | map(tostring) | join("\t")
  '
}

# @effect cost_main
# 이유: 기록 파일을 읽고 머리 줄 · 턴별 줄 · 요약 묶음을 표준 출력에 쓴다
cost_main() {
  local file="${1:-}" rows
  case "$file" in
    ""|-h|--help) sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; return 2 ;;
  esac
  [[ -f "$file" && -r "$file" ]] || { echo "turn-cost.sh: cannot read: $file" >&2; return 1; }
  command -v jq >/dev/null 2>&1 || { echo "turn-cost.sh: jq is required" >&2; return 1; }
  rows="$(scv_cost_rows < "$file")" || { echo "turn-cost.sh: could not parse: $file" >&2; return 1; }
  printf '%s\n' "$COST_HEADER"
  [[ -z "$rows" ]] || printf '%s\n' "$rows"
  printf '\n'
  printf '%s\n' "$rows" | scv_cost_summary
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" ]]; then
  cost_main "$@"
fi
