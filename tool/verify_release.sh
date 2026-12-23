#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  verify_release.sh version <tag> [pubspec_path]
  verify_release.sh cert <apk_path> [expected_sha256]
  verify_release.sh release-flags <tag>
EOF
}

normalize_sha256() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d ':[:space:]'
}

check_version() {
  if [[ $# -lt 1 || $# -gt 2 ]]; then
    usage
    exit 2
  fi
  local tag="$1"
  local pubspec="${2:-pubspec.yaml}"

  if [[ -z "$tag" ]]; then
    printf 'Tag must not be empty.\n' >&2
    exit 1
  fi
  if [[ ! -f "$pubspec" ]]; then
    printf 'pubspec file not found: %s\n' "$pubspec" >&2
    exit 1
  fi

  local tag_ver="${tag#v}"
  if [[ -z "$tag_ver" ]]; then
    printf 'Invalid tag (empty version after stripping v): %s\n' "$tag" >&2
    exit 1
  fi

  local raw_ver
  raw_ver="$(sed -nE 's/^version:[[:space:]]*["'\'']?([^[:space:]"'\''#]+)["'\'']?.*$/\1/p' "$pubspec" | head -n1)"
  if [[ -z "$raw_ver" ]]; then
    printf 'No version field found in %s\n' "$pubspec" >&2
    exit 1
  fi

  local pubspec_ver="${raw_ver%%+*}"
  if [[ "$tag_ver" != "$pubspec_ver" ]]; then
    printf 'Version mismatch: tag %s (%s) != %s (%s)\n' "$tag" "$tag_ver" "$pubspec" "$pubspec_ver" >&2
    exit 1
  fi

  printf 'Version check passed: %s matches %s\n' "$tag" "$raw_ver"
}

resolve_apksigner() {
  if [[ -n "${APKSIGNER:-}" ]]; then
    if [[ -x "$APKSIGNER" ]]; then
      printf '%s\n' "$APKSIGNER"
      return 0
    fi
    printf 'APKSIGNER is not executable: %s\n' "$APKSIGNER" >&2
    return 1
  fi

  if [[ -n "${ANDROID_HOME:-}" && -x "${ANDROID_HOME}/build-tools/36.0.0/apksigner" ]]; then
    printf '%s\n' "${ANDROID_HOME}/build-tools/36.0.0/apksigner"
    return 0
  fi

  if command -v apksigner >/dev/null 2>&1; then
    command -v apksigner
    return 0
  fi

  printf 'apksigner not found (set APKSIGNER or ANDROID_HOME).\n' >&2
  return 1
}

check_cert() {
  if [[ $# -lt 1 || $# -gt 2 ]]; then
    usage
    exit 2
  fi
  local apk="$1"
  local expected_raw
  if [[ $# -eq 2 ]]; then
    expected_raw="$2"
  else
    expected_raw="${MRBS_CERT_SHA256:-}"
  fi

  local expected
  expected="$(normalize_sha256 "$expected_raw")"
  if [[ -z "$expected" ]]; then
    printf 'Expected certificate SHA-256 (MRBS_CERT_SHA256) is empty.\n' >&2
    exit 1
  fi
  if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
    printf 'Invalid expected SHA-256 digest (must be 64 hex chars): %s\n' "$expected_raw" >&2
    exit 1
  fi
  if [[ -z "$apk" || ! -f "$apk" ]]; then
    printf 'APK not found: %s\n' "$apk" >&2
    exit 1
  fi

  local apksigner_bin
  apksigner_bin="$(resolve_apksigner)"

  local cert_out
  if ! cert_out="$("$apksigner_bin" verify --print-certs "$apk")"; then
    printf 'apksigner verification failed for %s\n' "$apk" >&2
    exit 1
  fi

  local -a digests=()
  local line
  while IFS= read -r line; do
    digests+=("$(normalize_sha256 "$line")")
  done < <(printf '%s\n' "$cert_out" | sed -nE 's/^Signer #[0-9]+ certificate SHA-256 digest:[[:space:]]*([0-9a-fA-F:]+).*$/\1/p')

  if [[ "${#digests[@]}" -eq 0 ]]; then
    printf 'Could not parse signer SHA-256 digest from apksigner output.\n' >&2
    exit 1
  fi
  if [[ "${#digests[@]}" -ne 1 ]]; then
    printf 'Expected exactly 1 APK signer, found %d.\n' "${#digests[@]}" >&2
    exit 1
  fi

  local actual="${digests[0]}"
  if [[ "$actual" != "$expected" ]]; then
    printf 'Signer SHA-256 mismatch: actual=%s expected=%s\n' "$actual" "$expected" >&2
    exit 1
  fi

  printf 'Signer SHA-256 verified: %s\n' "$actual"
}

release_flags() {
  if [[ $# -ne 1 || -z "$1" ]]; then
    usage
    exit 2
  fi
  if [[ "$1" == *-* ]]; then
    printf '%s\n' '--prerelease'
  fi
}

if [[ $# -lt 1 ]]; then
  usage
  exit 2
fi

cmd="$1"
shift
case "$cmd" in
  version) check_version "$@" ;;
  cert) check_cert "$@" ;;
  release-flags) release_flags "$@" ;;
  *)
    usage
    exit 2
    ;;
esac
