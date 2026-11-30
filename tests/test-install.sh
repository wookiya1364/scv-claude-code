#!/usr/bin/env bash
# test-install.sh — 첫 설치 명령(계획 20261130-wookiya1364-help-rewrite-only · TESTS.md T12 ~ T14, T15 의 함수 몫).
#
# 설치 명령 하나가 (1) 빈 git 저장소를 끝까지 설치하는지, (2) 다시 돌려도 파일을 하나도 바꾸지 않는지, (3) 반쯤 된 프로젝트에서
# 없는 것만 더하고 사용자가 손본 것은 바이트 그대로 두는지 본다. 판단을 맡은 순수 함수 넷은 받은 값만으로 같은 답을 내야 한다.
# 맥 기본 셸(3.2) · 새 셸 · 리눅스에서 같아야 한다. 픽스처는 중립 이름만 쓴다(tests/test-host-neutral.sh).
#
# Run: bash core/tests/test-install.sh
set -uo pipefail
unset SCV_LANG SCV_SETTINGS_FILE SCV_SETTINGS_SECRET_FILE SCV_DIR SCV_DIR_NAME SCV_INSTALL_TOOLS SCV_ASK_MODE 2>/dev/null || true

CORE="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
I="$CORE/scripts/install.sh"
command -v jq >/dev/null 2>&1 || { echo "jq 없음 — 이 검사는 jq 가 필요하다" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "git 없음 — 이 검사는 git 이 필요하다" >&2; exit 1; }
# shellcheck source=../scripts/lib/install.sh
source "$CORE/scripts/lib/install.sh"

fail=0
ok() { echo "ok $1"; }
bad() { echo "✖ $1" >&2; fail=1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/scv-install-test.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT
# 호스트 설명 파일을 여기서 정한다 — 옛 상태 파일 이름 하나(OLDINDEX.md)를 가진 중립 호스트.
cat > "$WORK/profile.env" <<'EOF'
SCV_HOST_PROFILE_API=1
SCV_HOST_ID=fixture-host
SCV_HOST_LABEL=Fixture Host
SCV_ACTION_TEMPLATE=action:{action}
SCV_ARGUMENT_STYLE=argv-array
SCV_STATE_INDEX=SCV.md
SCV_LEGACY_STATE_INDEXES=OLDINDEX.md
SCV_ROOT_ENV=CLAUDE_PLUGIN_ROOT
SCV_GRAPH_SKILL_PATHS=
SCV_UPDATE_OWNER=adapter
SCV_MODEL_POLICY_OWNER=adapter
EOF
export SCV_HOST_PROFILE="$WORK/profile.env"
# 점검할 도구를 정해 둔다 — 하나는 어느 기기에도 없는 이름이라 "없는 도구" 줄이 늘 같은 글로 나온다.
export SCV_INSTALL_TOOLS="git scv-no-such-tool"
export GIT_TERMINAL_PROMPT=0

T=$'\t'
repo() {  # <이름> → 빈 git 저장소 경로
  local p="$WORK/$1"; mkdir -p "$p"; ( cd "$p" && git init -q . ) >/dev/null 2>&1; printf '%s' "$p"
}
run() { local p="$1"; shift; ( cd "$p" && bash "$I" "$@" 2>&1 ); }          # <프로젝트> <인자…> → 출력(종료 코드 그대로)
snap() { ( cd "$1" && find . -path ./.git -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 cksum ); }   # .git 밖 모든 파일의 지문
files() { ( cd "$1" && find . -path ./.git -prune -o -type f -print | LC_ALL=C sort ); }
lang_of() { jq -r '.SCV_LANG // ""' "$1/scv/scv_settings.json" 2>/dev/null; }

# ---------- 순수 함수 — scv_install_steps: 입력 조합 72가지 전부 ----------
n=0; wrong=""
for h in yes no conflict; do for now in "" korean; do for st in yes no; do for miss in "" "gh ffmpeg"; do for want in "" korean japanese; do
  n=$(( n + 1 ))
  exp=""
  case "$h" in no) exp+="hydrate"$'\n' ;; conflict) exp+="hydrate-blocked"$'\n' ;; esac
  [[ "$st" == yes ]] || exp+="settings"$'\n'
  if [[ -z "$now" ]]; then if [[ -n "$want" ]]; then exp+="lang${T}${want}"$'\n'; else exp+="lang-ask"$'\n'; fi; fi
  [[ -z "$miss" ]] || exp+="tools${T}${miss}"$'\n'
  got="$(scv_install_steps "$h" "$now" "$st" "$miss" "$want")"
  [[ "$got" == "${exp%$'\n'}" ]] || wrong+=" [$h|$now|$st|$miss|$want]"
done; done; done; done; done
[[ "$n" == 72 && -z "$wrong" ]] && ok "P1 할 일 목록 72/72 — 차례는 수화 · 설정 · 언어 · 도구, 이미 된 것은 빠짐" || bad "P1 $n 가지 중 어긋남:$wrong"
a="$(scv_install_steps no "" no "gh" korean)"; b="$(scv_install_steps no "" no "gh" korean)"
[[ "$a" == "$b" && "$a" == "hydrate"$'\n'"settings"$'\n'"lang${T}korean"$'\n'"tools${T}gh" ]] && ok "P2 같은 입력 → 같은 출력(글자 그대로)" || bad "P2 [$a]"
[[ -z "$(scv_install_steps yes korean yes "" japanese)" ]] && ok "P3 정해진 언어는 고른 언어가 달라도 할 일이 아니다" || bad "P3"

# ---------- 순수 함수 — scv_install_report ----------
r_already="$(scv_install_report "hydrate${T}already"$'\n'"settings${T}already"$'\n'"lang${T}already${T}korean"$'\n'"tools${T}ok")"
want_already="INSTALL: already — everything was already set up, nothing changed"$'\n'"  hydrate   already"$'\n'"  settings  already"$'\n'"  lang      already   korean"$'\n'"  tools     ok"
[[ "$r_already" == "$want_already" ]] && ok "P4 모두 되어 있으면 already — 다섯 줄이 글자 그대로" || bad "P4 [$r_already]"
head1() { printf '%s\n' "$1" | head -n 1; }
v=""
for case_ in \
  "done|hydrate${T}done"$'\n'"settings${T}done"$'\n'"lang${T}done${T}korean"$'\n'"tools${T}ok" \
  "done|hydrate${T}already"$'\n'"settings${T}already"$'\n'"lang${T}done${T}english"$'\n'"tools${T}missing${T}gh" \
  "already|hydrate${T}already"$'\n'"settings${T}already"$'\n'"lang${T}kept${T}korean"$'\n'"tools${T}missing${T}gh ffmpeg" \
  "incomplete|hydrate${T}done"$'\n'"settings${T}done"$'\n'"lang${T}need"$'\n'"tools${T}ok" \
  "failed|hydrate${T}failed${T}no write access"$'\n'"settings${T}already"$'\n'"lang${T}need"$'\n'"tools${T}ok" \
  "failed|hydrate${T}blocked${T}scv/OLDINDEX.md"$'\n'"settings${T}already"$'\n'"lang${T}already${T}korean"$'\n'"tools${T}ok" \
  "failed|hydrate${T}done"$'\n'"settings${T}failed${T}x"$'\n'"lang${T}done${T}korean"$'\n'"tools${T}ok" \
  "already|"; do
  w="${case_%%|*}"; rows="${case_#*|}"
  [[ "$(head1 "$(scv_install_report "$rows")")" == "INSTALL: $w — "* ]] || v+=" [$w ← ${rows//$'\n'/ / }]"
done
[[ -z "$v" ]] && ok "P5 전체 판정 8가지 — 실패 · 막힘이 먼저, 다음이 물어야 함, 다음이 이번에 함, 없는 도구는 판정을 바꾸지 않음" || bad "P5$v"
r="$(scv_install_report "hydrate${T}done"$'\n'"settings${T}already"$'\n'"lang${T}kept${T}korean"$'\n'"tools${T}missing${T}gh ffmpeg")"
grep -q '^  tools     missing   gh ffmpeg — /scv:install-deps' <<<"$r" && grep -q '^  lang      kept      korean — already set, not changed' <<<"$r" \
  && [[ "$(printf '%s\n' "$r" | wc -l | tr -d ' ')" == 5 ]] && ok "P6 없는 도구 줄은 설치 명령을, 지킨 언어 줄은 바꾸는 법을 가리킨다" || bad "P6 [$r]"

# ---------- 순수 함수 — scv_first_run_line (T15 의 함수 몫) ----------
l0="$(scv_first_run_line 0)"; lno="$(scv_first_run_line no)"
[[ "$l0" == "$lno" && "$l0" == "  This directory is not hydrated yet — run /scv:install once"* && "$(printf '%s\n' "$l0" | wc -l | tr -d ' ')" == 1 \
   && "$(grep -o '/scv:install' <<<"$l0" | wc -l | tr -d ' ')" == 1 ]] && ok "P7 수화 안 됨 → 설치 명령을 가리키는 한 줄" || bad "P7 [$l0]"
[[ -z "$(scv_first_run_line 1)$(scv_first_run_line yes)$(scv_first_run_line "")$(scv_first_run_line conflict)" ]] && ok "P8 수화됨 · 모름 → 빈 값" || bad "P8"
[[ "$(scv_first_run_line 0 "x:install")" == *"run x:install once"* ]] && ok "P9 호스트가 부르는 이름을 넘기면 그 이름으로" || bad "P9"

# ---------- 순수 함수 — scv_install_lang ----------
v=""
chk() { [[ "$(scv_install_lang "$1")" == "$2" ]] || v+=" [$1 → $(scv_install_lang "$1")]"; }
chk "Korean" korean; chk " 한국어 (Korean) " korean; chk "ko" korean; chk "日本語" japanese; chk "JA" japanese; chk "English" english
chk "Spanish" spanish; chk "" ""; chk "   " ""; chk $'a\nb' ""; chk 'x"y' ""; chk "a=b" ""; chk '$(x)' ""; chk "<language>" ""
chk "aaaaaaaaaabbbbbbbbbbccccccccccddddddddddx" ""
[[ -z "$v" ]] && ok "P10 언어 글 다듬기 15가지 — 세 언어의 다른 이름은 한 이름으로, 못 적을 글은 빈 값" || bad "P10$v"
bash "$CORE/scripts/check-purity.sh" "$CORE/scripts/lib/install.sh" "$I" >/dev/null 2>&1 && ok "P11 순수성 검사 통과" || bad "P11 순수성 검사"

# ---------- T12 — 빈 git 저장소 ----------
P="$(repo t12)"
plan="$(run "$P" --plan)"
[[ "$plan" == "PLAN: hydrate"$'\n'"PLAN: settings"$'\n'"PLAN: lang-ask"$'\n'"PLAN: tools${T}scv-no-such-tool" && -z "$(files "$P")" ]] \
  && ok "T12 미리 보기는 할 일 네 줄을 내고 아무것도 만들지 않는다" || bad "T12 미리 보기 [$plan]"
out="$(run "$P" --lang korean)"; rc=$?
want_done="INSTALL: done — first-time setup finished
  hydrate   done      SCV workflow files added under scv/ (files already there were kept)
  settings  done      scv/scv_settings.json created with every key at its default
  lang      done      korean
  tools     missing   scv-no-such-tool — /scv:install-deps shows the install commands"
[[ $rc -eq 0 && "$out" == "$want_done" ]] && ok "T12 종료 코드 0 · 끝 보고에 한 일 셋과 없는 도구" || bad "T12 rc=$rc [$out]"
[[ -f "$P/scv/SCV.md" && -f "$P/scv/PROMOTE.md" && -f "$P/scv/REPORTING.md" && -d "$P/scv/raw" && -d "$P/scv/promote" && -d "$P/scv/archive" \
   && "$(lang_of "$P")" == korean ]] && ok "T12 수화가 끝나고 설정 파일에 언어가 적힘" || bad "T12 파일: $(files "$P" | tr '\n' ' ')"
diag() { ( cd "$1" && { bash "$CORE/scripts/help.sh"; bash "$CORE/scripts/status.sh"; } 2>/dev/null || true ); }   # <프로젝트> → 진단 글
E="$(repo t12e)"   # 견줄 것: 설치하지 않은 빈 저장소의 진단에는 수화 안 됨 줄이 있다
if grep -qE '\[✗\] hydrate|not hydrated yet' <<<"$(diag "$E")" && ! grep -qE '\[✗\] hydrate|not hydrated yet' <<<"$(diag "$P")"; then
  ok "T12 이어서 낸 진단에 수화 ✗ 줄이 없다(설치하지 않은 저장소의 진단에는 있다)"
else bad "T12 진단의 수화 줄: 설치 전 $(grep -cE '\[✗\] hydrate|not hydrated yet' <<<"$(diag "$E")") · 설치 뒤 $(grep -cE '\[✗\] hydrate|not hydrated yet' <<<"$(diag "$P")")"; fi
[[ "$(run "$P" --plan)" == "PLAN: tools${T}scv-no-such-tool" ]] && ok "T12 설치 뒤 남은 할 일은 없는 도구 한 줄" || bad "T12 설치 뒤 미리 보기"
# 설치 명령이 편 파일은 수화 스크립트를 바로 돌린 것과 같다(설정 파일의 언어 값만 다르다).
H="$(repo t12h)"; ( cd "$H" && bash "$CORE/scripts/hydrate.sh" init . ) >/dev/null 2>&1
same=1; [[ "$(files "$P")" == "$(files "$H")" ]] || same=0
while IFS= read -r f; do
  [[ "$f" == "./scv/scv_settings.json" ]] && continue
  cmp -s "$P/$f" "$H/$f" || same=0
done < <(files "$H")
[[ $same -eq 1 && -n "$(files "$H")" ]] && ok "T12 편 파일이 수화 스크립트를 바로 돌린 것과 같다($(files "$H" | wc -l | tr -d ' ')개)" || bad "T12 수화 스크립트와 다름: $(diff <(files "$P") <(files "$H") | tr '\n' ' ')"

# ---------- T13 — 다시 돌려도 바꾸지 않는다 ----------
before="$(snap "$P")"
out="$(run "$P" --lang korean)"; rc=$?
after="$(snap "$P")"
[[ $rc -eq 0 && "$before" == "$after" && -n "$before" ]] && ok "T13 두 번째 실행 뒤 파일 지문이 전과 같다" || bad "T13 파일이 바뀜: $(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -5 | tr '\n' ' ')"
[[ "$(head1 "$out")" == "INSTALL: already — everything was already set up, nothing changed" ]] \
  && grep -q '^  hydrate   already$' <<<"$out" && grep -q '^  settings  already$' <<<"$out" && grep -q '^  lang      already   korean$' <<<"$out" \
  && ok "T13 끝 보고는 '이미 되어 있음'" || bad "T13 [$out]"
out="$(run "$P")"; rc=$?
[[ $rc -eq 0 && "$(head1 "$out")" == "INSTALL: already — "* && "$(snap "$P")" == "$before" ]] && ok "T13 언어를 주지 않고 돌려도 같다" || bad "T13 인자 없음 [$out]"
out="$(run "$P" --lang japanese)"
[[ "$(head1 "$out")" == "INSTALL: already — "* && "$(lang_of "$P")" == korean && "$(snap "$P")" == "$before" ]] && grep -q '^  lang      kept      korean' <<<"$out" \
  && ok "T13 다른 언어를 줘도 정해진 언어를 지키고 파일을 바꾸지 않는다" || bad "T13 다른 언어 [$out]"

# ---------- T14 — 반쯤 된 프로젝트: 설정은 있고 수화는 안 됨 ----------
P="$(repo t14)"; mkdir -p "$P/scv"
printf '{\n      "SCV_ASK_MODE":   "every",\n  "SCV_LANG": "korean",\n  "MY_OWN_KEY": "kept as is"\n}\n' > "$P/scv/scv_settings.json"
printf '# my decisions\n\n- keep this line\n' > "$P/scv/DECISIONS.md"
printf 'node_modules/\n' > "$P/.gitignore"
cp "$P/scv/scv_settings.json" "$WORK/t14.settings"; cp "$P/scv/DECISIONS.md" "$WORK/t14.decisions"
[[ "$(run "$P" --plan)" == "PLAN: hydrate"$'\n'"PLAN: tools${T}scv-no-such-tool" ]] && ok "T14 할 일은 수화 하나(와 없는 도구)" || bad "T14 미리 보기 [$(run "$P" --plan)]"
out="$(run "$P" --lang korean)"; rc=$?
[[ $rc -eq 0 && "$(head1 "$out")" == "INSTALL: done — "* ]] && grep -q '^  hydrate   done' <<<"$out" && grep -q '^  settings  already$' <<<"$out" \
  && grep -q '^  lang      already   korean$' <<<"$out" && ok "T14 수화만 더해짐(설정 · 언어는 이미 됨)" || bad "T14 rc=$rc [$out]"
cmp -s "$P/scv/scv_settings.json" "$WORK/t14.settings" && ok "T14 사용자가 손본 설정 파일은 바이트 그대로" || bad "T14 설정 파일이 바뀜"
cmp -s "$P/scv/DECISIONS.md" "$WORK/t14.decisions" && ok "T14 있던 파일(DECISIONS.md)은 덮어쓰지 않는다" || bad "T14 있던 파일이 바뀜"
[[ -f "$P/scv/SCV.md" && -f "$P/scv/PROMOTE.md" && -f "$P/scv/raw/README.md" && ! -e "$P/scv/scv_settings.secret.json" ]] && ok "T14 없던 흐름 파일이 생김 · 설정 쪽 파일은 새로 만들지 않음" || bad "T14 파일: $(files "$P" | tr '\n' ' ')"
[[ "$(head -n 1 "$P/.gitignore")" == "node_modules/" && "$(grep -c '^# --- appended by scv hydrate.sh ---$' "$P/.gitignore")" == 1 ]] \
  && grep -qxF 'scv/scv_settings.secret.json' "$P/.gitignore" && ok "T14 무시 규칙은 있던 줄 뒤에 한 번 덧붙임" || bad "T14 .gitignore"
before="$(snap "$P")"; out="$(run "$P" --lang korean)"
[[ "$(snap "$P")" == "$before" && "$(head1 "$out")" == "INSTALL: already — "* ]] && ok "T14 다시 돌리면 바뀌는 파일 없음(무시 규칙도 한 번만)" || bad "T14 두 번째 [$out]"
# 언어만 빠진 설정 파일: 언어 값 하나만 늘고 사용자의 값은 그대로다(설정 쓰기 스크립트가 쓰는 모양의 파일이면 그 줄도 그대로).
P="$(repo t14b)"; mkdir -p "$P/scv"
printf '{\n  "SCV_ASK_MODE": "every",\n  "MY_OWN_KEY": "kept as is"\n}\n' > "$P/scv/scv_settings.json"
out="$(run "$P" --lang "한국어 (Korean)")"; rc=$?
[[ $rc -eq 0 && "$(lang_of "$P")" == korean && "$(jq -r 'keys | length' "$P/scv/scv_settings.json")" == 3 \
   && "$(jq -r '.SCV_ASK_MODE + "|" + .MY_OWN_KEY' "$P/scv/scv_settings.json")" == "every|kept as is" ]] && grep -q '^  lang      done      korean$' <<<"$out" \
  && grep -qxF '  "SCV_ASK_MODE": "every",' "$P/scv/scv_settings.json" && grep -qF '  "MY_OWN_KEY": "kept as is"' "$P/scv/scv_settings.json" \
  && ok "T14 언어만 없던 설정 파일은 언어 값 하나만 늘고 사용자의 값 · 줄은 그대로" || bad "T14b rc=$rc [$out] $(cat "$P/scv/scv_settings.json")"

# ---------- 언어를 모르는 때 · 잘못된 인자 ----------
P="$(repo ask)"
out="$(run "$P")"; rc=$?
[[ $rc -eq 0 && "$(head1 "$out")" == "INSTALL: incomplete — "* && -z "$(lang_of "$P")" && -f "$P/scv/PROMOTE.md" ]] && grep -q '^  lang      need ' <<<"$out" \
  && ok "L1 언어 없이 돌리면 나머지를 하고 '언어를 물어야 함'으로 끝난다(종료 코드 0)" || bad "L1 rc=$rc [$out]"
out="$(run "$P" --lang=english)"
[[ "$(head1 "$out")" == "INSTALL: done — "* && "$(lang_of "$P")" == english ]] && ok "L2 언어를 받아 다시 돌리면 언어만 적고 끝난다" || bad "L2 [$out]"
P="$(repo badlang)"
out="$(run "$P" --lang '<language>')"; rc=$?
[[ $rc -eq 2 && ! -e "$P/scv" ]] && ok "L3 채우지 않은 자리 표시를 언어로 주면 2 — 아무것도 만들지 않는다" || bad "L3 rc=$rc [$out]"
run "$P" --nope >/dev/null 2>&1; [[ $? -eq 2 ]] && ok "L4 모르는 인자 → 2" || bad "L4"

# ---------- 설치된 프로젝트의 하위 폴더에서 부른 때 ----------
P="$(repo sub)"; run "$P" --lang korean >/dev/null; mkdir -p "$P/src/deep"
before="$(snap "$P")"
out="$( cd "$P/src/deep" && bash "$I" 2>&1 )"; rc=$?
[[ $rc -eq 0 && "$(head1 "$out")" == "INSTALL: already — "* && ! -e "$P/src/deep/scv" && ! -e "$P/src/scv" && "$(snap "$P")" == "$before" ]] \
  && ok "D1 하위 폴더에서 불러도 그 프로젝트를 본다 — 하위 폴더에 scv/ 를 만들지 않는다" || bad "D1 rc=$rc [$out]"
out="$( cd "$P" && bash "$I" --project-dir src/deep --plan 2>&1 )"
[[ "$(printf '%s\n' "$out" | head -n 1)" == "PLAN: hydrate" ]] && ok "D2 폴더를 직접 주면 그 폴더를 본다" || bad "D2 [$out]"

# ---------- 옛 상태 파일이 있는 프로젝트 ----------
# 옛 상태 파일이 새 것을 가리키기만 하는데 새 것이 없다 — SCV 가 고르지 않는다: 쓰지 않고 실패로 알린다.
P="$(repo broken)"; mkdir -p "$P/scv"
printf '<!-- SCV:HOST-POINTER target=SCV.md -->\n' > "$P/scv/OLDINDEX.md"
before="$(snap "$P")"
out="$(run "$P" --lang korean)"; rc=$?
[[ $rc -eq 1 && "$(head1 "$out")" == "INSTALL: failed — "* && ! -e "$P/scv/SCV.md" && ! -e "$P/scv/PROMOTE.md" ]] && grep -q '^  hydrate   blocked ' <<<"$out" \
  && ok "S1 어긋난 상태 파일 → 수화하지 않고 실패(종료 코드 1)" || bad "S1 rc=$rc [$out]"
# 옛 상태 파일만 있고 나머지가 없다 — 없는 파일만 더하고 새 상태 파일은 만들지 않는다(둘이 되면 어긋난다).
P="$(repo legacy)"; mkdir -p "$P/scv"
cp "$CORE/template/scv/SCV.md" "$P/scv/OLDINDEX.md"; cp "$P/scv/OLDINDEX.md" "$WORK/legacy.index"
out="$(run "$P" --lang korean)"; rc=$?
[[ $rc -eq 0 && -f "$P/scv/PROMOTE.md" && ! -e "$P/scv/SCV.md" ]] && cmp -s "$P/scv/OLDINDEX.md" "$WORK/legacy.index" && grep -q '^  hydrate   done' <<<"$out" \
  && ok "S2 옛 상태 파일은 그대로 두고 새 상태 파일을 만들지 않는다" || bad "S2 rc=$rc [$out]"

# ---------- 등록 — 명령 목록 · 가드 ----------
jq -e '.actions[] | select(.id == "install" and .owner == "core" and .protocol == "protocols/install.md" and .entrypoint == "scripts/install.sh")' "$CORE/actions.json" >/dev/null 2>&1 \
  && [[ -f "$CORE/protocols/install.md" ]] && grep -q 'install.sh" --plan' "$CORE/protocols/install.md" && grep -q 'install.sh" --lang' "$CORE/protocols/install.md" \
  && ok "R1 명령 목록에 install 이 있고 규약 글이 미리 보기 · 설치를 안내한다" || bad "R1 명령 목록 · 규약 글"
re="$(sed -n 's/^ACTIONS_RE="\${SCV_GUARD_ACTIONS:-\(.*\)}"$/\1/p' "$CORE/template/hooks/guard.sh")"
m_install=no; m_deps=no; m_other=yes
printf '%s' 'bash /x/scv/scripts/install.sh --plan' | grep -qE "scv[^[:space:]]*/(${re})(-helper)?\.sh([^a-z-]|$)" && m_install=yes
printf '%s' 'bash /x/scv/scripts/install-deps.sh --check' | grep -qE "scv[^[:space:]]*/(${re})(-helper)?\.sh([^a-z-]|$)" && m_deps=yes
printf '%s' 'bash /x/scv/scripts/installer.sh' | grep -qE "scv[^[:space:]]*/(${re})(-helper)?\.sh([^a-z-]|$)" || m_other=no
[[ -n "$re" && "$m_install" == yes && "$m_deps" == yes && "$m_other" == no ]] && sed -n '/^```guard:mint/,/^```$/p' "$CORE/contracts/guard.md" | grep -qx 'install' \
  && ok "R2 가드의 명령 이름 목록이 install 을 알아본다(install-deps 와 섞이지 않음)" || bad "R2 가드: install=$m_install deps=$m_deps 비슷한 이름=$m_other"

if [[ $fail -eq 0 ]]; then echo "test-install: 통과"; else echo "test-install: 실패" >&2; fi
exit $fail
