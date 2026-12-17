#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECK_SCRIPT="$REPO_ROOT/tool/check_no_ai_defines.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

assert_passes() {
  local dir="$1"
  local label="$2"
  shift 2
  local out
  if ! out="$(cd "$dir" && bash "$CHECK_SCRIPT" "$@" 2>&1)"; then
    printf 'FAIL (%s): expected pass, got non-zero exit:\n%s\n' "$label" "$out" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$label"
}

assert_fails() {
  local dir="$1"
  local label="$2"
  shift 2
  local out=""
  local rc=0
  set +e
  out="$(cd "$dir" && bash "$CHECK_SCRIPT" "$@" 2>&1)"
  rc=$?
  set -e
  if [[ "$rc" -ne 1 ]]; then
    printf 'FAIL (%s): expected exit 1, got %d:\n%s\n' "$label" "$rc" "$out" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$label"
}

# 1. Clean workflows and scripts pass
clean_dir="$TMP_ROOT/clean"
mkdir -p "$clean_dir/.github/workflows" "$clean_dir/tool"
printf 'run: flutter build apk --release\n' > "$clean_dir/.github/workflows/ci.yml"
printf '#!/usr/bin/env bash\necho ok\n' > "$clean_dir/tool/build.sh"
assert_passes "$clean_dir" "clean workflows and scripts pass"

# 2. Disallowed OPENAI_API_KEY, GEMINI_API_KEY, and Maps dart-defines fail
for key in OPENAI_API_KEY GEMINI_API_KEY MAPS_API_KEY; do
  bad_dir="$TMP_ROOT/bad_$key"
  mkdir -p "$bad_dir/.github/workflows"
  printf 'run: flutter build apk --dart-define=%s=placeholder\n' "$key" \
    > "$bad_dir/.github/workflows/ci.yml"
  assert_fails "$bad_dir" "workflow passing $key fails"
done

script_bad_dir="$TMP_ROOT/bad_script"
mkdir -p "$script_bad_dir/tool"
printf '#!/usr/bin/env bash\nflutter build apk %s %s=placeholder\n' "--dart-define" "GEMINI_API_KEY" \
  > "$script_bad_dir/tool/release.sh"
assert_fails "$script_bad_dir" "script passing GEMINI_API_KEY fails"

# 3. APK mode: clean APK passes, embedded sk- string fails (redacted)
apk_dir="$TMP_ROOT/apk"
mkdir -p "$apk_dir/payload"
printf 'normal binary content\n' > "$apk_dir/payload/classes.dex"
(cd "$apk_dir/payload" && zip -q "$apk_dir/clean.apk" classes.dex)
assert_passes "$apk_dir" "clean APK passes" "$apk_dir/clean.apk"

sk_prefix="sk-"
sk_body="0123456789abcdefghij"
fake_sk="${sk_prefix}${sk_body}"
printf 'embedded=%s\n' "$fake_sk" > "$apk_dir/payload/classes.dex"
(cd "$apk_dir/payload" && zip -q "$apk_dir/dirty.apk" classes.dex)

out_dirty=""
rc_dirty=0
set +e
out_dirty="$(bash "$CHECK_SCRIPT" "$apk_dir/dirty.apk" 2>&1)"
rc_dirty=$?
set -e
if [[ "$rc_dirty" -ne 1 ]]; then
  printf 'FAIL (dirty APK fails): expected exit 1, got %d:\n%s\n' "$rc_dirty" "$out_dirty" >&2
  exit 1
fi
if [[ "$out_dirty" == *"$fake_sk"* ]]; then
  printf 'FAIL (dirty APK redacted): unredacted key printed:\n%s\n' "$out_dirty" >&2
  exit 1
fi
printf 'PASS: dirty APK fails with redacted output\n'
