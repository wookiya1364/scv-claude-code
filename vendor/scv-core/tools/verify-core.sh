#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: verify-core.sh [--root EXPORT_ROOT]" >&2
}

ROOT="."
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
done
ROOT="$(cd "$ROOT" && pwd -P)"

for path in VERSION CORE_API TEMPLATE_VERSION core/manifest.json core/actions.json \
  core/contracts/host-profile.md core/protocols core/scripts core/template \
  core/DeckUI core/assets core/docs core/tests core-manifest.json SHA256SUMS; do
  [[ -e "$ROOT/$path" ]] || { echo "missing core artifact: $path" >&2; exit 1; }
done

# 본체를 한 번 싣는 동안 이 도구가 아홉 번쯤 돈다. 그래서 프로그램을 되도록 띄우지 않는다 —
# 작은 파일은 셸이 바로 읽고, 폴더는 한 번만 훑는다.
# @effect plain_text
# 이유: 파일 하나를 읽어 빈칸과 줄바꿈을 뺀 글을 TEXT 에 둔다
plain_text() { TEXT=""; IFS= read -r -d '' TEXT < "$1" || true; TEXT="${TEXT//[[:space:]]/}"; }
plain_text "$ROOT/VERSION"; VERSION="$TEXT"
plain_text "$ROOT/CORE_API"; CORE_API="$TEXT"
plain_text "$ROOT/TEMPLATE_VERSION"; TEMPLATE_VERSION="$TEXT"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "invalid VERSION: $VERSION" >&2; exit 1; }
[[ "$CORE_API" == "1" ]] || { echo "unsupported CORE_API: $CORE_API" >&2; exit 1; }
[[ "$TEMPLATE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || { echo "invalid TEMPLATE_VERSION: $TEMPLATE_VERSION" >&2; exit 1; }

# 살펴볼 것만 찾는다: 링크 · 있으면 안 되는 폴더 · 만들어진 문서 · 지시문
found="$(cd "$ROOT" && find core tools \
  -type l -o \
  -type d \( -name node_modules -o -name dist -o -name dist-deck -o -name coverage -o -name .vite -o -name .cache \) -o \
  -type f \( -path 'core/DeckUI/src/deck/decks/*/deck.json' -o -path 'core/protocols/*.md' \) | LC_ALL=C sort)"
links=() protocol_count=0
while IFS= read -r rel; do
  if [[ -L "$ROOT/$rel" ]]; then links+=("$rel"); continue; fi
  case "$rel" in
    "") ;;
    core/protocols/*/*.md|core/DeckUI/src/deck/decks/*/*/deck.json) ;;   # 한 칸 더 깊은 것은 보지 않는다
    core/protocols/*.md) protocol_count=$((protocol_count + 1)) ;;
    core/DeckUI/src/deck/decks/demo-prd/deck.json|\
    core/DeckUI/src/deck/decks/refund/deck.json) ;;
    core/DeckUI/src/deck/decks/*/deck.json) echo "generated DeckUI deck leaked into export: $rel" >&2; exit 1 ;;
    *) echo "development directory leaked into export: $rel" >&2; exit 1 ;;
  esac
done <<< "$found"

for link in ${links[@]+"${links[@]}"}; do
  target="$(readlink "$ROOT/$link")"
  [[ "$target" != /* ]] || { echo "absolute symlink is forbidden: $link" >&2; exit 1; }
  [[ ! -d "$ROOT/$link" ]] \
    || { echo "directory symlink is forbidden: $link -> $target" >&2; exit 1; }
  link_dir="$(dirname "$ROOT/$link")"
  target_dir="$(cd "$link_dir/$(dirname "$target")" 2>/dev/null && pwd -P)" \
    || { echo "broken symlink: $link" >&2; exit 1; }
  resolved="$target_dir/$(basename "$target")"
  case "$resolved" in
    "$ROOT"|"$ROOT"/*) ;;
    *) echo "symlink escapes export root: $link -> $target" >&2; exit 1 ;;
  esac
  [[ -e "$resolved" ]] || { echo "broken symlink: $link" >&2; exit 1; }
done

if command -v sha256sum >/dev/null 2>&1; then
  (cd "$ROOT" && sha256sum -c SHA256SUMS >/dev/null)
elif command -v shasum >/dev/null 2>&1; then
  (cd "$ROOT" && shasum -a 256 -c SHA256SUMS >/dev/null)
else
  echo "sha256sum or shasum is required" >&2
  exit 1
fi

# 액션 수와, 어댑터가 맡아야 하는 두 액션의 주인(그 액션의 이름 줄부터 넷째 줄 아래까지)을 한 번에 읽는다
actions="$(awk '
  /"id":/ { n++ }
  /"id": "update"/ { update = NR + 4 }
  /"id": "set-models"/ { models = NR + 4 }
  /"owner": "adapter"/ { if (NR <= update) update_ok = 1; if (NR <= models) models_ok = 1 }
  END { print n + 0, update_ok + 0, models_ok + 0 }' "$ROOT/core/actions.json")"
[[ "${actions%% *}" -eq 23 ]] || { echo "expected 23 actions, got ${actions%% *}" >&2; exit 1; }
[[ "$protocol_count" -eq 23 ]] || { echo "expected 23 protocols, got $protocol_count" >&2; exit 1; }
[[ "${actions#* }" == "1 1" ]] || { echo "update and set-models must be owned by the adapter" >&2; exit 1; }
[[ ! -e "$ROOT/core/scripts/update.sh" && ! -e "$ROOT/core/scripts/apply-model-policy.sh" ]] \
  || { echo "adapter-owned entrypoint leaked into core scripts" >&2; exit 1; }

if [[ -f "$ROOT/core/host-profile.env" ]]; then
  "$ROOT/tools/validate-host-profile.sh" --profile "$ROOT/core/host-profile.env" >/dev/null
fi

if [[ -f "$ROOT/core.lock.json" ]]; then
  artifact_value="$(awk 'sub(/^[ \t]*"artifact_sha256":[ \t]*/, "") { sub(/,[ \t]*$/, ""); print; exit }' "$ROOT/core.lock.json")"
  [[ "$artifact_value" == "null" || "$artifact_value" =~ ^\"[0-9a-f]{64}\"$ ]] \
    || { echo "invalid artifact_sha256 in core.lock.json" >&2; exit 1; }
fi

echo "SCV Core verified: v$VERSION (API $CORE_API, 23 actions)"
