#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY="$SCRIPT_DIR/verify_release.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_pass() {
  local desc="$1"
  shift
  if ! "$@" >/dev/null 2>&1; then
    fail "$desc (expected exit 0)"
  fi
}

assert_fail() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    fail "$desc (expected non-zero exit)"
  fi
}

# --- Version checks ---
cat > "$TMP_DIR/pubspec.yaml" <<'EOF'
name: test_app
version: 1.0.0+2
EOF

cat > "$TMP_DIR/pubspec_no_build.yaml" <<'EOF'
name: test_app
version: 1.0.0
EOF

cat > "$TMP_DIR/pubspec_missing.yaml" <<'EOF'
name: test_app
EOF

assert_pass "version: v1.0.0 matches 1.0.0+2" \
  bash "$VERIFY" version "v1.0.0" "$TMP_DIR/pubspec.yaml"
assert_pass "version: 1.0.0 matches 1.0.0+2" \
  bash "$VERIFY" version "1.0.0" "$TMP_DIR/pubspec.yaml"
assert_pass "version: v1.0.0 matches 1.0.0" \
  bash "$VERIFY" version "v1.0.0" "$TMP_DIR/pubspec_no_build.yaml"
assert_fail "version: mismatch v1.0.1 vs 1.0.0+2" \
  bash "$VERIFY" version "v1.0.1" "$TMP_DIR/pubspec.yaml"
assert_fail "version: empty tag" \
  bash "$VERIFY" version "" "$TMP_DIR/pubspec.yaml"
assert_fail "version: bare v tag" \
  bash "$VERIFY" version "v" "$TMP_DIR/pubspec.yaml"
assert_fail "version: missing version field in pubspec" \
  bash "$VERIFY" version "v1.0.0" "$TMP_DIR/pubspec_missing.yaml"

# --- Certificate SHA-256 checks ---
DUMMY_APK="$TMP_DIR/app-release.apk"
printf 'dummy-apk' > "$DUMMY_APK"

CERT_A="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
CERT_A_COLONS="01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:AB:CD:EF"
CERT_B="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

MOCK_APKSIGNER="$TMP_DIR/apksigner"
cat > "$MOCK_APKSIGNER" <<EOF
#!/usr/bin/env bash
if [[ "\${MOCK_APKSIGNER_FAIL:-0}" == "1" ]]; then
  echo "DOES NOT VERIFY" >&2
  exit 1
fi
cat <<OUT
Signer #1 certificate DN: CN=MRBS Test
Signer #1 certificate SHA-256 digest: $CERT_A
Signer #1 certificate SHA-1 digest: 0000000000000000000000000000000000000000
OUT
if [[ "\${MOCK_APKSIGNER_SECOND:-0}" == "1" ]]; then
  cat <<OUT
Signer #2 certificate DN: CN=MRBS Second
Signer #2 certificate SHA-256 digest: $CERT_B
OUT
fi
EOF
chmod +x "$MOCK_APKSIGNER"

assert_pass "cert: exact lowercase SHA-256 match via env" \
  env APKSIGNER="$MOCK_APKSIGNER" MRBS_CERT_SHA256="$CERT_A" \
  bash "$VERIFY" cert "$DUMMY_APK"

assert_pass "cert: uppercase colon-separated SHA-256 match via arg" \
  env APKSIGNER="$MOCK_APKSIGNER" \
  bash "$VERIFY" cert "$DUMMY_APK" "$CERT_A_COLONS"

assert_fail "cert: SHA-256 mismatch" \
  env APKSIGNER="$MOCK_APKSIGNER" MRBS_CERT_SHA256="$CERT_B" \
  bash "$VERIFY" cert "$DUMMY_APK"

assert_fail "cert: empty MRBS_CERT_SHA256 env" \
  env APKSIGNER="$MOCK_APKSIGNER" MRBS_CERT_SHA256="" \
  bash "$VERIFY" cert "$DUMMY_APK"

assert_fail "cert: empty SHA-256 arg" \
  env APKSIGNER="$MOCK_APKSIGNER" \
  bash "$VERIFY" cert "$DUMMY_APK" ""

assert_fail "cert: malformed SHA-256" \
  env APKSIGNER="$MOCK_APKSIGNER" MRBS_CERT_SHA256="not-a-sha256" \
  bash "$VERIFY" cert "$DUMMY_APK"

assert_fail "cert: apksigner failure" \
  env APKSIGNER="$MOCK_APKSIGNER" MOCK_APKSIGNER_FAIL=1 MRBS_CERT_SHA256="$CERT_A" \
  bash "$VERIFY" cert "$DUMMY_APK"

assert_fail "cert: second signer" \
  env APKSIGNER="$MOCK_APKSIGNER" MOCK_APKSIGNER_SECOND=1 MRBS_CERT_SHA256="$CERT_A" \
  bash "$VERIFY" cert "$DUMMY_APK"

# --- Release flags checks ---
if [[ "$(bash "$VERIFY" release-flags "v1.0.0-rc1")" != "--prerelease" ]]; then
  fail "release-flags: expected --prerelease for v1.0.0-rc1"
fi

if [[ -n "$(bash "$VERIFY" release-flags "v1.0.0")" ]]; then
  fail "release-flags: expected empty output for v1.0.0"
fi

assert_fail "release-flags: empty tag" \
  bash "$VERIFY" release-flags ""

printf 'All verify_release.sh tests passed.\n'
