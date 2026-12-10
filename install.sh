#!/usr/bin/env bash
# Merges the guardrails into your Claude Code user settings. Safe to re-run.
# Keeps every key and rule you already have, and backs the file up first.
set -euo pipefail

usage() {
  cat <<'U'
Usage: ./install.sh [--sandbox] [--dry-run]

  (no flags)  add the deny rules, and the sandbox exceptions they need, from settings-snippet.json
  --sandbox   also turn the sandbox on, with settings-sandbox.json
  --dry-run   show what would change and write nothing
U
}

raw=https://raw.githubusercontent.com/chuckreynolds/claude-secret-guardrails/main
files=(settings-snippet.json) dry=0
for arg in "$@"; do
  case "$arg" in
    --sandbox) files+=(settings-sandbox.json) ;;
    --dry-run) dry=1 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
command -v jq >/dev/null || { echo "Missing: jq" >&2; exit 2; }

config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
target="$config/settings.json"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Use the files next to this script. Piped from curl there are none, so download them.
here=""
if [ -n "${BASH_SOURCE[0]:-}" ]; then here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; fi
for f in "${files[@]}"; do
  if [ -n "$here" ] && [ -f "$here/$f" ]; then
    cp "$here/$f" "$tmp/$f"
  else
    curl -fsSL "$raw/$f" -o "$tmp/$f"
  fi
done

if [ -s "$target" ]; then cp "$target" "$tmp/old.json"; else echo '{}' >"$tmp/old.json"; fi
jq -e 'type == "object"' "$tmp/old.json" >/dev/null 2>&1 ||
  { echo "$target is not valid JSON. Nothing was changed." >&2; exit 1; }

# Objects merge key by key, lists gain only what is missing, other values are replaced.
jq -s '
  def merge($new):
    . as $old
    | if ($old | type) == "object" and ($new | type) == "object" then
        reduce ($new | keys_unsorted[]) as $k ($old;
          .[$k] = (if ($old | has($k)) then ($old[$k] | merge($new[$k])) else $new[$k] end))
      elif ($old | type) == "array" and ($new | type) == "array" then $old + ($new - $old)
      else $new end;
  reduce .[1:][] as $new (.[0]; merge($new))
' "$tmp/old.json" "${files[@]/#/$tmp/}" >"$tmp/new.json"

jq . "$tmp/old.json" >"$tmp/old.pretty.json"
if cmp -s "$tmp/old.pretty.json" "$tmp/new.json"; then
  echo "Already up to date: $target"
  exit 0
fi
# Changed lines only: the lines around them could hold a token.
diff -U0 "$tmp/old.pretty.json" "$tmp/new.json" | grep '^[+-] ' || true
if jq -e -s '(.[0].sandbox.filesystem.denyRead // []) - ([.[1:][].sandbox.filesystem.denyRead // []] | add) | length > 0' \
  "$tmp/old.json" "${files[@]/#/$tmp/}" >/dev/null; then
  echo "Note: you already had sandbox denyRead rules. The new allowRead entries reopen a few files inside them."
fi
if [ "$config" != "$HOME/.claude" ]; then
  echo "Note: the rules that stop Claude editing its own settings cover ~/.claude, not $config."
fi
if [ "$dry" = 1 ]; then
  echo "Dry run: nothing was written."
  exit 0
fi

mkdir -p "$config"
if [ -f "$target" ]; then
  backup="$target.bak.$(date +%Y%m%d%H%M%S)"
  cp -p "$target" "$backup"
  echo "Backup: $backup"
fi
# Written in place, so a symlinked settings file stays a symlink.
cat "$tmp/new.json" >"$target"
echo "Updated: $target"
