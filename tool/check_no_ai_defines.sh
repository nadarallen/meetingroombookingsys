#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 ]]; then
  printf 'Usage: %s [<apk-path>]\n' "$0" >&2
  exit 2
fi

if [[ $# -eq 1 ]]; then
  apk_path="$1"
  if [[ ! -f "$apk_path" ]]; then
    printf 'APK not found: %s\n' "$apk_path" >&2
    exit 2
  fi
  if ! unzip -tqq "$apk_path" >/dev/null 2>&1; then
    printf 'Invalid APK archive: %s\n' "$apk_path" >&2
    exit 2
  fi

  matches="$(unzip -p "$apk_path" | strings | grep -Eo 'sk-[A-Za-z0-9]{20,}' || true)"
  if [[ -n "$matches" ]]; then
    while IFS= read -r match; do
      printf 'Embedded secret-like string in %s: %s***\n' "$apk_path" "${match:0:6}" >&2
    done <<< "$matches"
    exit 1
  fi

  printf 'APK key hygiene check passed: %s\n' "$apk_path"
  exit 0
fi

# Source/workflow mode: fail if any workflow or script passes AI or Maps dart-defines.
define_pattern="--dart-define""(=|[[:space:]]+)(OPENAI_API_KEY|GEMINI_API_KEY|[A-Z0-9_]*MAPS[A-Z0-9_]*KEY)"
files=()
for f in .github/workflows/*.yml .github/workflows/*.yaml tool/*.sh *.sh; do
  if [[ -f "$f" ]]; then
    files+=("$f")
  fi
done

if [[ ${#files[@]} -eq 0 ]]; then
  printf 'No workflow or script files found to check.\n'
  exit 0
fi

found=0
for f in "${files[@]}"; do
  matches="$(grep -nHoE -- "$define_pattern" "$f" || true)"
  if [[ -n "$matches" ]]; then
    while IFS= read -r line; do
      printf 'Disallowed dart-define in %s\n' "$line" >&2
    done <<< "$matches"
    found=1
  fi
done

if [[ "$found" -ne 0 ]]; then
  exit 1
fi

printf 'No disallowed AI or Maps dart-defines found in workflows or scripts.\n'
