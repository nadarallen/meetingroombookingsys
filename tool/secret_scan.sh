#!/usr/bin/env bash
set -euo pipefail

found=0

scan_files() {
  local pattern="$1"
  local exclude_google_services="${2:-false}"
  local files=()

  while IFS= read -r -d '' file; do
    if [[ "$exclude_google_services" == "true" && "$file" == "android/app/google-services.json" ]]; then
      continue
    fi
    files+=("$file")
  done < <(git ls-files -z)

  if [[ ${#files[@]} -eq 0 ]]; then
    return 0
  fi

  local doc_placeholder="sk-""your_openai_key_here"
  local matches
  matches="$(printf '%s\0' "${files[@]}" | xargs -0 grep -nHoIE -- "$pattern" || true)"
  if [[ -n "$matches" ]]; then
    while IFS= read -r line; do
      local file_part prefix rest
      file_part="${line%%:*}"
      prefix="$(printf '%s' "$line" | sed -E 's/^([^:]+:[0-9]+:).*/\1/')"
      rest="${line#"$prefix"}"
      # Read-only setup_api_keys.md contains one literal example placeholder matching sk-.
      if [[ "$file_part" == "setup_api_keys.md" && "$rest" == "$doc_placeholder" ]]; then
        continue
      fi
      printf '%s%s***\n' "$prefix" "${rest:0:6}"
      found=1
    done <<< "$matches"
  fi
}

# 1. Forbidden key/credential patterns in all tracked files
scan_files '-----BEGIN [A-Z ]*PRIVATE KEY-----'
scan_files '"type": *"service_account"'
scan_files 'sk-[A-Za-z0-9_-]{20,}'

# 2. Google API keys outside android/app/google-services.json
scan_files 'AIza[0-9A-Za-z_-]{35}' true

# 3. Tracked keystore or key.properties files
while IFS= read -r -d '' file; do
  case "$file" in
    *.jks|*.keystore|key.properties|*/key.properties)
      printf 'Disallowed tracked file: %s\n' "$file"
      found=1
      ;;
  esac
done < <(git ls-files -z)

if [[ "$found" -ne 0 ]]; then
  exit 1
fi

printf 'Secret scan passed: no disallowed secrets found.\n'
