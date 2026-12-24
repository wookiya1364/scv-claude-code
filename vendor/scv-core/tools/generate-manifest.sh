#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: generate-manifest.sh --root EXPORT_ROOT" >&2
}

ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
done
[[ -d "$ROOT/core" && -f "$ROOT/VERSION" ]] || { usage; exit 2; }
ROOT="$(cd "$ROOT" && pwd)"

TOOL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../core/scripts/lib/file-hashes.sh
source "$TOOL_DIR/../core/scripts/lib/file-hashes.sh"

VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
CORE_API="$(tr -d '[:space:]' < "$ROOT/CORE_API")"
TEMPLATE_VERSION="$(tr -d '[:space:]' < "$ROOT/TEMPLATE_VERSION")"
SOURCE_COMMIT=""
SOURCE_REPOSITORY=""
if [[ -f "$ROOT/SOURCE_COMMIT" ]]; then
  SOURCE_COMMIT="$(tr -d '[:space:]' < "$ROOT/SOURCE_COMMIT")"
fi
if [[ -f "$ROOT/SOURCE_INFO" ]]; then
  SOURCE_REPOSITORY="$(sed -n 's/^source_repository:[[:space:]]*//p' "$ROOT/SOURCE_INFO" | head -1)"
fi
PROFILE_ID="canonical"
if [[ -f "$ROOT/core/host-profile.env" ]]; then
  PROFILE_ID="$(sed -n 's/^SCV_HOST_ID=//p' "$ROOT/core/host-profile.env" | head -1)"
fi

# 템플릿 지문을 다시 계산해 배포본에 싣는다.
#
# 자동 갱신은 이 값으로 판단한다 — 번호가 그대로여도 템플릿 내용이 바뀌었으면
# 지문이 달라지므로 반드시 갱신된다. 번호 올리는 것을 잊어서 생기던 어긋남이
# 여기서 구조적으로 사라진다.
#
# 매니페스트 해싱보다 반드시 먼저 해야 TEMPLATE_DIGEST 자신도 해시 목록에 들어간다.
# 이 파일은 core/template/ 바깥에 있으므로 자기 값에 영향을 주지 않는다.
TEMPLATE_DIGEST=""
if [[ -f "$ROOT/core/scripts/compute-template-digest.sh" ]]; then
  # 값을 받은 뒤에 적는다 — 지문을 내지 못해 멈출 때 있던 파일이 비지 않는다
  TEMPLATE_DIGEST="$(bash "$ROOT/core/scripts/compute-template-digest.sh" \
    --template-dir "$ROOT/core/template")"
  printf '%s\n' "$TEMPLATE_DIGEST" > "$ROOT/core/TEMPLATE_DIGEST"
fi

SUMS_TMP="$(mktemp)"
MANIFEST_TMP="$(mktemp)"
trap 'rm -f "$SUMS_TMP" "$MANIFEST_TMP"' EXIT

# 해시와 크기는 파일마다 프로그램을 띄우지 않고 한 번에 낸다(lib/file-hashes.sh). 하나라도 못 내면 여기서 멈춘다.
# 없어도 되는 것은 아래에 이름을 적은 파일뿐이다 — 찾은 파일은 빠짐없이 목록에 들어간다.
NAMES="$(
  cd "$ROOT" || exit 1
  {
    for rel in VERSION CORE_API TEMPLATE_VERSION SOURCE_COMMIT SOURCE_DATE SOURCE_INFO; do
      [[ ! -e "$rel" && ! -L "$rel" ]] || printf '%s\n' "$rel"
    done
    find core tools \
      \( -type d \( -name node_modules -o -name dist -o -name dist-deck -o -name coverage -o -name .vite -o -name .cache \) -prune \) \
      -o \( -type f -o -type l \) -print
  } | awk '
    /^core\/DeckUI\/src\/deck\/decks\/[^\/]+\/deck\.json$/ &&
      $0 != "core/DeckUI/src/deck/decks/demo-prd/deck.json" &&
      $0 != "core/DeckUI/src/deck/decks/refund/deck.json" { next }
    NF
  ' | LC_ALL=C sort -u
)"
scv_hash_files "$ROOT" "$NAMES" > "$SUMS_TMP"
# 크기는 cksum 이 내는 "검사값 크기 이름" 의 둘째 칸이다. wc 는 쓰지 않는다 — 맥에서는 지역 설정에 따라 이름의 한글을 ? 로 찍는다
SIZES="$(cd "$ROOT" && printf '%s\n' "$NAMES" | tr '\n' '\0' | xargs -0 cksum | LC_ALL=C sed 's/^[0-9]* //')"
SIZES="$(scv_rows_match "$NAMES" "$SIZES" 0-9)" || { echo "✖ no size for: $SIZES" >&2; exit 1; }

{
  echo '{'
  echo '  "schema_version": 1,'
  echo '  "name": "scv-core",'
  printf '  "version": "%s",\n' "$VERSION"
  printf '  "core_api": %s,\n' "$CORE_API"
  printf '  "template_version": "%s",\n' "$TEMPLATE_VERSION"
  printf '  "template_digest": "%s",\n' "$TEMPLATE_DIGEST"
  printf '  "source_repository": "%s",\n' "$SOURCE_REPOSITORY"
  printf '  "source_commit": "%s",\n' "$SOURCE_COMMIT"
  printf '  "profile_id": "%s",\n' "$PROFILE_ID"
  echo '  "files": ['
  # 지문 줄과 크기 줄은 같은 이름 목록에서 나와 차례가 같다. 이름은 64자리 지문과 빈칸 둘 뒤, 67번째 글자부터다
  LC_ALL=C awk '
    NR == FNR { size[FNR] = $1; next }
    { printf "%s    {\"path\": \"%s\", \"sha256\": \"%s\", \"size\": %s}", (FNR > 1 ? ",\n" : ""), substr($0, 67), $1, size[FNR] }
    END { print "" }' <(printf '%s\n' "$SIZES") "$SUMS_TMP"
  echo '  ]'
  echo '}'
} > "$MANIFEST_TMP"

mv "$SUMS_TMP" "$ROOT/SHA256SUMS"
mv "$MANIFEST_TMP" "$ROOT/core-manifest.json"
trap - EXIT
echo "manifest generated: $ROOT/core-manifest.json"
