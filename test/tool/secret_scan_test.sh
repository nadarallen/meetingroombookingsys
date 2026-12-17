#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCAN_SCRIPT="$REPO_ROOT/tool/secret_scan.sh"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

init_repo() {
  local dir="$1"
  mkdir -p "$dir"
  git -C "$dir" init -q
  git -C "$dir" config user.name "Asha Example"
  git -C "$dir" config user.email "asha@example.com"
}

assert_passes() {
  local dir="$1"
  local label="$2"
  local out
  if ! out="$(cd "$dir" && bash "$SCAN_SCRIPT" 2>&1)"; then
    printf 'FAIL (%s): expected pass, got exit != 0:\n%s\n' "$label" "$out" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$label"
}

assert_fails_redacted() {
  local dir="$1"
  local label="$2"
  local full_secret="$3"
  local expected_prefix="${full_secret:0:6}"
  local out=""
  local rc=0

  set +e
  out="$(cd "$dir" && bash "$SCAN_SCRIPT" 2>&1)"
  rc=$?
  set -e

  if [[ "$rc" -ne 1 ]]; then
    printf 'FAIL (%s): expected exit 1, got %d:\n%s\n' "$label" "$rc" "$out" >&2
    exit 1
  fi
  if [[ "$out" == *"$full_secret"* ]]; then
    printf 'FAIL (%s): output was not redacted:\n%s\n' "$label" "$out" >&2
    exit 1
  fi
  if [[ "$out" != *"$expected_prefix"* ]]; then
    printf 'FAIL (%s): expected redacted prefix "%s" in output:\n%s\n' "$label" "$expected_prefix" "$out" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$label"
}

# 1. Clean tree passes
clean_dir="$TMP_ROOT/clean"
init_repo "$clean_dir"
printf 'hello world\n' > "$clean_dir/README.md"
git -C "$clean_dir" add README.md
assert_passes "$clean_dir" "clean tree passes"

# 2. Planted fake PEM header fails and is redacted
pem_dir="$TMP_ROOT/pem"
init_repo "$pem_dir"
pem_header="-----BEGIN ""RSA PRIVATE KEY-----"
printf '%s\nfake\n' "$pem_header" > "$pem_dir/leak.txt"
git -C "$pem_dir" add leak.txt
assert_fails_redacted "$pem_dir" "planted fake PEM header fails" "$pem_header"

# 3. AIza key in google-services.json allowed, elsewhere fails
aiza_prefix="AIza"
aiza_suffix="SyFakeKeyForUnitTest000000000000001"
fake_aiza="${aiza_prefix}${aiza_suffix}"

gs_dir="$TMP_ROOT/gs_only"
init_repo "$gs_dir"
mkdir -p "$gs_dir/android/app"
printf '{"api_key":[{"current_key":"%s"}]}\n' "$fake_aiza" > "$gs_dir/android/app/google-services.json"
git -C "$gs_dir" add android/app/google-services.json
assert_passes "$gs_dir" "AIza key in google-services.json allowed"

elsewhere_dir="$TMP_ROOT/aiza_elsewhere"
init_repo "$elsewhere_dir"
printf 'const key = "%s";\n' "$fake_aiza" > "$elsewhere_dir/config.dart"
git -C "$elsewhere_dir" add config.dart
assert_fails_redacted "$elsewhere_dir" "AIza key elsewhere fails" "$fake_aiza"

# 4. Planted sk- key fails and is redacted
sk_dir="$TMP_ROOT/sk_leak"
init_repo "$sk_dir"
sk_prefix="sk-"
sk_suffix="test0123456789abcdef"
fake_sk="${sk_prefix}${sk_suffix}"
printf 'OPENAI=%s\n' "$fake_sk" > "$sk_dir/env.txt"
git -C "$sk_dir" add env.txt
assert_fails_redacted "$sk_dir" "planted fake sk- key fails" "$fake_sk"

# 5. Tracked keystore fails
jks_dir="$TMP_ROOT/jks_tracked"
init_repo "$jks_dir"
printf 'dummy\n' > "$jks_dir/release.jks"
git -C "$jks_dir" add release.jks
out_jks=""
rc_jks=0
set +e
out_jks="$(cd "$jks_dir" && bash "$SCAN_SCRIPT" 2>&1)"
rc_jks=$?
set -e
if [[ "$rc_jks" -ne 1 ]]; then
  printf 'FAIL (tracked .jks fails): expected exit 1, got %d:\n%s\n' "$rc_jks" "$out_jks" >&2
  exit 1
fi
printf 'PASS: tracked .jks fails\n'
