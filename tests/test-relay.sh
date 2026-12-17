#!/usr/bin/env bash
# test-relay.sh — 넘김 스크립트 scripts/relay.sh 검사.
#
# 넘김: 열린 세션은 시작할 때 읽은 버전 폴더의 훅 목록과 명령 글을 끝까지 쓴다. 훅 명령이 넘김 스크립트를 거치면, 그
# 스크립트가 지금 설치된 가장 새 버전의 폴더를 찾아 그 안의 진짜 훅을 돌린다 — 다시 불러오기 없이 다음 턴부터 새 버전이다.
# 턴이 시작할 때 고른 버전은 그 턴 끝까지 쓴다. 가짜 설치 기록과 가짜 버전 폴더로 본다 — 실제 설치본은 읽지 않는다.
# Run: bash tests/test-relay.sh
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
R="$ROOT/scripts/relay.sh"
PASS=0; FAIL=0
ok()   { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✖ FAIL: $1"; FAIL=$((FAIL + 1)); }
[[ -f "$R" ]] || { echo "✖ 없음: $R"; exit 1; }
W="$(mktemp -d "${TMPDIR:-/tmp}/scv-relay-test.XXXXXX")"; trap 'rm -rf "$W"' EXIT
# shellcheck source=../scripts/relay.sh
source "$R"

echo "── [T1] 버전 견주기 ──"
relay_ver_gt 0.124.0 0.123.0 && ok "0.124.0 은 0.123.0 보다 새 버전" || fail "0.124.0 gt 0.123.0"
relay_ver_gt 0.10.0 0.9.9 && ok "숫자로 견준다(0.10.0 은 0.9.9 보다 새 버전)" || fail "0.10.0 gt 0.9.9"
relay_ver_gt 0.123.0 0.123.0 && fail "같은 버전을 새 버전이라 함" || ok "같은 버전은 새 버전이 아니다"
relay_ver_gt 0.123.0 0.124.0 && fail "옛 버전을 새 버전이라 함" || ok "옛 버전은 새 버전이 아니다"
relay_ver_gt 1.0.0 0.999.999 && ok "앞자리가 먼저다" || fail "1.0.0 gt 0.999.999"

echo "── [T2] 설치 기록의 줄에서 폴더 읽기 · 같은 설치 자리인지 ──"
[[ "$(relay_line_path '        "installPath": "/h/.claude/plugins/cache/m/scv/0.124.0",')" == /h/.claude/plugins/cache/m/scv/0.124.0 ]] && ok "설치 폴더를 읽는다" || fail "줄에서 폴더: $(relay_line_path '        "installPath": "/h/x/0.124.0",')"
[[ -z "$(relay_line_path '        "version": "0.124.0",')" ]] && ok "다른 줄은 빈 답" || fail "다른 줄에서 값이 나옴"
relay_same_cache /h/cache/m/scv/0.123.0 /h/cache/m/scv/0.124.0 && ok "같은 자리의 다른 버전" || fail "같은 자리"
relay_same_cache /h/cache/m/scv/0.123.0 /h/cache/other/x/0.124.0 && fail "다른 플러그인을 같은 자리라 함" || ok "다른 플러그인은 같은 자리가 아니다"
relay_same_cache /work/scv-claude-code /h/cache/m/scv/0.124.0 && fail "개발 폴더를 설치 자리라 함" || ok "개발 폴더는 설치 자리가 아니다"

# ── 가짜 설치: 버전 폴더 둘과 설치 기록 ──
CFG="$W/cfg"; CACHE="$CFG/plugins/cache/m/scv"
mkver() { # mkver <버전> <훅이 찍을 글>
  local d="$CACHE/$1"
  mkdir -p "$d/scripts" "$d/hooks" "$d/protocols" "$d/skills/small" "$d/skills/big" "$d/agents" "$d/.claude-plugin" "$d/vendor/core"
  cp "$R" "$d/scripts/relay.sh"; echo "$1" > "$d/VERSION"
  printf '#!/usr/bin/env bash\necho "ran=%s core=${SCV_CORE_ROOT:-} mode=${SCV_MODE:-} list=${SCV_LIST:-} root=${CLAUDE_PLUGIN_ROOT:-} args=$*"\ncat\nexit "${SCV_EXIT:-0}"\n' "$2" > "$d/vendor/core/hook.sh"
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"x"}]}]}}\n' > "$d/hooks/hooks.json"
  printf '{"name":"scv","version":"%s"}\n' "$1" > "$d/.claude-plugin/plugin.json"
  echo 'agent' > "$d/agents/a.md"
  printf -- '---\nname: small\ndescription: "d"\n---\n\n# /scv:small\n\n<scv-action-arguments>\n$ARGUMENTS\n</scv-action-arguments>\n\nbody %s\n' "$1" > "$d/skills/small/SKILL.md"
  printf -- '---\nname: big\ndescription: "d"\n---\n\n# /scv:big\n\nbody\n' > "$d/skills/big/SKILL.md"
  printf '# /scv:small\n\n<scv-action-arguments>\n$ARGUMENTS\n</scv-action-arguments>\n\nRun `bash "${CLAUDE_PLUGIN_ROOT}/scripts/x.sh"` — text of %s\n' "$1" > "$d/protocols/small.md"
  { printf '# /scv:big\n\nfirst line of %s\n' "$1"; local i=0; while (( i != 700 )); do echo "padding line $i ${CLAUDE_PLUGIN_ROOT:-} \${CLAUDE_PLUGIN_ROOT}/scripts/y.sh and some more words to fill the line"; i=$((i + 1)); done; echo "last line of $1"; } > "$d/protocols/big.md"
}
registry() { # registry <버전…> — 설치 기록에 그 버전들을 적는다
  { printf '{\n  "version": 2,\n  "plugins": {\n    "other@x": [\n      {\n        "scope": "user",\n        "installPath": "%s/plugins/cache/x/other/9.9.9",\n        "version": "9.9.9"\n      }\n    ],\n    "scv@m": [\n' "$CFG"
    local v first=1; for v in "$@"; do [[ -n "$first" ]] || printf ',\n'; first=; printf '      {\n        "scope": "user",\n        "installPath": "%s/%s",\n        "version": "%s"\n      }' "$CACHE" "$v" "$v"; done
    printf '\n    ]\n  }\n}\n'; } > "$CFG/plugins/installed_plugins.json"
}
mkver 0.123.0 v123; mkver 0.124.0 v124
V1="$CACHE/0.123.0"; V2="$CACHE/0.124.0"
relay() { # relay <버전 폴더> <세션 값|-> <인자…> — 그 버전 폴더의 넘김 스크립트를 세션 값과 함께 돌린다
  local from=$1 sid=$2; shift 2
  if [[ "$sid" == - ]]; then env -u CLAUDE_CODE_SESSION_ID SCV_RELAY_CONFIG_DIR="$CFG" sh "$from/scripts/relay.sh" "$@"
  else CLAUDE_CODE_SESSION_ID="$sid" SCV_RELAY_CONFIG_DIR="$CFG" sh "$from/scripts/relay.sh" "$@"; fi
}

echo "── [T3] 가장 새 버전 고르기 ──"
registry 0.123.0
[[ "$(relay "$V1" - root)" == "$V1" ]] && ok "설치된 것이 지금 버전뿐이면 지금 폴더" || fail "지금 버전뿐: $(relay "$V1" - root)"
registry 0.124.0
[[ "$(relay "$V1" - root)" == "$V2" ]] && ok "새 버전이 설치되면 새 폴더" || fail "새 버전: $(relay "$V1" - root)"
registry 0.123.0 0.124.0
[[ "$(relay "$V1" - root)" == "$V2" ]] && ok "설치 기록에 둘이 있으면 더 새 버전" || fail "둘 중 새 버전: $(relay "$V1" - root)"
registry 0.125.0
[[ "$(relay "$V1" - root)" == "$V1" ]] && ok "새 버전의 폴더가 없으면 지금 폴더로 돌아간다" || fail "폴더 없음: $(relay "$V1" - root)"
mv "$CFG/plugins/installed_plugins.json" "$CFG/plugins/gone.json"
[[ "$(relay "$V1" - root)" == "$V1" ]] && ok "설치 기록을 읽지 못하면 지금 폴더" || fail "기록 없음: $(relay "$V1" - root)"
mv "$CFG/plugins/gone.json" "$CFG/plugins/installed_plugins.json"
mkdir -p "$W/dev/scripts"; cp "$R" "$W/dev/scripts/relay.sh"; registry 0.124.0
[[ "$(relay "$W/dev" - root)" == "$W/dev" ]] && ok "개발 폴더에서 돌면 넘기지 않는다" || fail "개발 폴더: $(relay "$W/dev" - root)"

echo "── [T4] 훅 넘김 — 새 버전의 훅이 돈다 ──"
registry 0.124.0
O="$(printf 'stdin-text' | relay "$V1" - hook SCV_CORE_ROOT=@/vendor/core SCV_MODE=gate-any 'SCV_LIST=A|B=c d' -- vendor/core/hook.sh one 'two words')"; RC=$?
grep -q '^ran=v124 ' <<<"$O" && ok "옛 폴더의 넘김이 새 버전의 훅을 돌린다" || fail "새 훅: $O"
grep -q " core=$V2/vendor/core " <<<"$O" && ok "폴더를 가리키는 값은 새 폴더로 바뀐다" || fail "값의 폴더: $O"
grep -q ' mode=gate-any list=A|B=c d ' <<<"$O" && ok "그 밖의 값은 글자 그대로 넘어간다" || fail "값: $O"
grep -q " root=$V2 args=one two words\$" <<<"$O" && ok "인자와 플러그인 폴더 값도 넘어간다" || fail "인자: $O"
grep -q '^stdin-text$' <<<"$O" && [[ $RC -eq 0 ]] && ok "입력 글이 그대로 훅에 닿는다" || fail "입력($RC): $O"
SCV_EXIT=2 relay "$V1" - hook -- vendor/core/hook.sh </dev/null >/dev/null; [[ $? -eq 2 ]] && ok "훅의 끝 값이 그대로 돌아온다" || fail "끝 값"
rm "$V2/vendor/core/hook.sh"
O="$(relay "$V1" - hook -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v123 ' <<<"$O" && ok "새 버전에 그 훅이 없으면 지금 버전의 훅" || fail "훅 없음: $O"
mkver 0.124.0 v124

echo "── [T5] 턴이 시작할 때 고른 버전을 턴 끝까지 쓴다 ──"
registry 0.123.0
O="$(relay "$V1" s1 hook --turn -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v123 ' <<<"$O" && ok "턴 시작: 지금 버전" || fail "턴 시작: $O"
[[ "$(cat "$CFG/scv-live/.turn/s1" 2>/dev/null)" == "$V1" ]] && ok "고른 버전을 세션마다 적어 둔다" || fail "적어 둔 값: $(cat "$CFG/scv-live/.turn/s1" 2>&1)"
registry 0.124.0
O="$(relay "$V1" s1 hook -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v123 ' <<<"$O" && ok "턴 도중에 새 버전이 깔려도 그 턴은 고른 버전" || fail "턴 도중: $O"
[[ "$(relay "$V1" s1 root)" == "$V1" ]] && ok "명령 글도 그 턴은 고른 버전을 본다" || fail "턴 도중 root"
O="$(relay "$V1" s2 hook -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v124 ' <<<"$O" && ok "다른 세션은 따로 고른다" || fail "다른 세션: $O"
O="$(relay "$V1" s1 hook --turn -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v124 ' <<<"$O" && ok "다음 턴이 시작하면 새 버전" || fail "다음 턴: $O"
O="$(relay "$V1" s1 hook -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v124 ' <<<"$O" && ok "그 턴의 다음 훅도 새 버전" || fail "다음 턴의 훅: $O"
echo "$W/nowhere" > "$CFG/scv-live/.turn/s1"
O="$(relay "$V1" s1 hook -- vendor/core/hook.sh </dev/null)"; grep -q '^ran=v124 ' <<<"$O" && ok "적어 둔 폴더가 사라졌으면 다시 고른다" || fail "사라진 폴더: $O"
O="$(relay "$V1" '../x' hook --turn -- vendor/core/hook.sh </dev/null)"; [[ ! -e "$CFG/scv-live/x" && ! -e "$CFG/x" ]] && grep -q '^ran=v124 ' <<<"$O" && ok "이상한 세션 값으로는 파일을 쓰지 않는다" || fail "세션 값 검사: $O"

echo "── [T6] 명령 글 넘김 — 옛 버전을 읽어 둔 세션에만 새 글을 알린다 ──"
registry 0.124.0
[[ -z "$(relay "$V2" - skill small)" ]] && ok "가장 새 버전을 읽은 세션: 아무것도 내지 않는다" || fail "새 세션인데 글이 나옴"
O="$(relay "$V1" - skill small)"
grep -q 'SCV 0.123.0' <<<"$O" && grep -q 'SCV 0.124.0' <<<"$O" && ok "옛 세션: 두 버전을 밝힌 알림" || fail "알림: $O"
grep -q "bash \"$V2/scripts/x.sh\"" <<<"$O" && ok "새 글의 명령은 새 폴더를 가리킨다" || fail "명령의 폴더: $O"
grep -q 'text of 0.124.0' <<<"$O" && ! grep -q 'ARGUMENTS' <<<"$O" && ok "새 글의 본문이 들어가고 인자 칸은 다시 넣지 않는다" || fail "본문: $O"
[[ "$(tail -n 1 <<<"$O")" == *'0.123.0'*'do not follow'* ]] && ok "끝 줄이 그 아래의 옛 글을 따르지 말라고 한다" || fail "끝 줄: $(tail -n 1 <<<"$O")"
O="$(relay "$V1" - skill big)"; F="$CFG/scv-live/.body/0.124.0/big.md"
[[ "$(wc -c <<<"$O")" -lt 2000 ]] && grep -q "$F" <<<"$O" && ok "긴 글: 짧은 알림이 새 글의 파일을 가리킨다" || fail "긴 글의 알림($(wc -c <<<"$O")): $(head -c 300 <<<"$O")"
grep -q '^first line of 0.124.0$' "$F" && grep -q '^last line of 0.124.0$' "$F" && ok "그 파일에 새 글이 처음부터 끝까지 있다" || fail "긴 글의 파일"
grep -q "$V2/scripts/y.sh" "$F" && ! grep -q 'CLAUDE_PLUGIN_ROOT' "$F" && ok "파일 속 명령도 새 폴더를 가리킨다" || fail "긴 글 파일의 폴더"
[[ -z "$(relay "$V1" - skill nothing)" && -z "$(relay "$V1" - skill '../x')" ]] && ok "새 버전에 없는 명령 · 이상한 이름: 아무것도 내지 않는다" || fail "없는 명령"
registry 0.123.0; relay "$V1" s3 hook --turn -- vendor/core/hook.sh </dev/null >/dev/null; registry 0.124.0
[[ -z "$(relay "$V1" s3 skill small)" ]] && ok "턴 도중에는 그 턴이 고른 버전의 글(알림 없음)" || fail "턴 도중의 명령 글"

echo "── [T7] 다시 불러와야 하는 릴리스인지 ──"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: same" ]] && ok "본문 · 스크립트 · 버전만 다르면 same" || fail "same: $(relay "$V2" - verdict "$V1" "$V2")"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"y"}]}]}}\n' > "$V2/hooks/hooks.json"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: changed" ]] && ok "훅 목록이 다르면 changed" || fail "훅 목록"
mkver 0.124.0 v124; sed -i.bak 's/description: "d"/description: "other"/' "$V2/skills/small/SKILL.md"; rm -f "$V2/skills/small/SKILL.md.bak"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: changed" ]] && ok "명령의 설명이 다르면 changed" || fail "설명"
mkver 0.124.0 v124; mkdir -p "$V2/skills/added"; printf -- '---\nname: added\n---\nbody\n' > "$V2/skills/added/SKILL.md"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: changed" ]] && ok "명령이 새로 생기면 changed" || fail "새 명령"
rm -rf "$V2/skills/added"; printf -- '---\nname: small\nmodel: sonnet\ndescription: "d"\n---\nbody\n' > "$V1/skills/small/SKILL.md"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: same" ]] && ok "사용자가 고른 모델 줄은 견주지 않는다" || fail "모델 줄: $(relay "$V2" - verdict "$V1" "$V2")"
# 지문을 내는 도구가 없으면 같다고 하지 않는다 — 다시 불러오는 쪽이 안전하다.
mkdir -p "$W/thin"; for t in sh cat grep awk; do ln -sf "$(command -v "$t")" "$W/thin/$t"; done
[[ "$(PATH="$W/thin" sh "$V2/scripts/relay.sh" verdict "$V1" "$V2" 2>&1)" == "RELAY: changed" ]] && ok "지문을 내지 못하면 changed (same 이 아님)" || fail "도구 없음: $(PATH="$W/thin" sh "$V2/scripts/relay.sh" verdict "$V1" "$V2" 2>&1)"
mv "$V1/hooks/hooks.json" "$V1/hooks/hooks.json.off"; mv "$V2/hooks/hooks.json" "$V2/hooks/hooks.json.off"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: changed" ]] && ok "훅 목록을 읽지 못하면 changed" || fail "훅 목록 없음"
mv "$V1/hooks/hooks.json.off" "$V1/hooks/hooks.json"; mv "$V2/hooks/hooks.json.off" "$V2/hooks/hooks.json"
rm "$V1/scripts/relay.sh"
[[ "$(relay "$V2" - verdict "$V1" "$V2")" == "RELAY: none" ]] && ok "옛 버전에 넘김이 없으면 none" || fail "none"
mkver 0.123.0 v123

echo "── [T7b] 오래된 표시 치우기 ──"
mkdir -p "$CFG/scv-live/.turn" "$CFG/scv-live/.body/0.1.0"
echo x > "$CFG/scv-live/.turn/old"; echo x > "$CFG/scv-live/.turn/new"; echo x > "$CFG/scv-live/.body/0.1.0/old.md"; echo x > "$CFG/scv-live/.body/0.1.0/mid.md"
touch -t 202001010000 "$CFG/scv-live/.turn/old" "$CFG/scv-live/.body/0.1.0/old.md"
touch -t "$(date -v-10d +%Y%m%d%H%M 2>/dev/null || date -d '10 days ago' +%Y%m%d%H%M)" "$CFG/scv-live/.body/0.1.0/mid.md"
relay "$V1" - prune
[[ ! -e "$CFG/scv-live/.turn/old" && -e "$CFG/scv-live/.turn/new" ]] && ok "7일 넘은 턴 표시만 지운다" || fail "턴 표시: $(ls "$CFG/scv-live/.turn")"
[[ ! -e "$CFG/scv-live/.body/0.1.0/old.md" && -e "$CFG/scv-live/.body/0.1.0/mid.md" ]] && ok "30일 넘은 새 글 파일만 지운다" || fail "새 글 파일: $(ls "$CFG/scv-live/.body/0.1.0")"

echo "── [T8]이 저장소의 훅 목록과 명령 글이 넘김을 거친다 ──"
python3 - "$ROOT/hooks/hooks.json" <<'PY' && ok "훅 명령이 모두 넘김을 거치고, 턴을 여는 훅에만 표시가 있다" || fail "훅 목록"
import json, sys
hooks = json.load(open(sys.argv[1]))["hooks"]
head = 'sh "${CLAUDE_PLUGIN_ROOT}/scripts/relay.sh" hook '
for event, groups in hooks.items():
    for group in groups:
        for hook in group["hooks"]:
            command = hook["command"]
            assert command.startswith(head), (event, command)
            assert " -- vendor/scv-core/core/template/hooks/" in command, (event, command)
            assert command.count("${CLAUDE_PLUGIN_ROOT}") == 1, (event, command)
            assert ("--turn" in command) == (event in ("UserPromptSubmit", "UserPromptExpansion")), (event, command)
PY
N=0; BAD=""
for p in "$ROOT"/protocols/*.md; do
  a="$(basename "$p" .md)"; s="$ROOT/skills/$a/SKILL.md"
  case " update set-models mods mods-install mods-remove " in *" $a "*) continue ;; esac
  N=$((N + 1))
  [[ "$(grep -c '^!`sh "${CLAUDE_PLUGIN_ROOT}/scripts/relay.sh" skill '"$a"'`$' "$s")" -eq 1 ]] || BAD="$BAD $a(줄)"
  grep -qF "'Bash(sh \"\${CLAUDE_PLUGIN_ROOT}/scripts/relay.sh\":*)'" <<<"$(sed -n '2,/^---$/p' "$s")" || BAD="$BAD $a(허용)"
done
[[ -z "$BAD" && $N -ge 15 ]] && ok "본체의 명령 글 ${N}개에 넘김 줄과 그 허용 줄이 하나씩 있다" || fail "명령 글:$BAD"
[[ -z "$(env -u CLAUDE_CODE_SESSION_ID SCV_RELAY_CONFIG_DIR="$W/none" sh "$R" skill work)" ]] && ok "이 저장소에서 바로 돌리면 아무것도 내지 않는다" || fail "저장소에서 글이 나옴"
bash "$ROOT/scripts/project-core.sh" --check >/dev/null 2>&1 && ok "만들어진 명령 글이 본체의 글과 맞는다(생성 검사)" || fail "생성 검사: $(bash "$ROOT/scripts/project-core.sh" --check 2>&1 | head -3)"

echo
echo "═══ $PASS 통과 · $FAIL 실패 ═══"
[[ $FAIL -eq 0 ]]
