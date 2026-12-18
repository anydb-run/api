#!/usr/bin/env bash

set -euo pipefail

DIR=$(realpath "$0") && DIR=${DIR%/*}
cd "$DIR"

origin_url=$(git remote get-url origin)
repo_base="${origin_url%.git}"
doc_url="${API_DOC_URL:-${repo_base}.doc.git}"
conf_url="${API_CONF_URL:-${repo_base}.conf.git}"

sync_repo() {
  local dir="$1"
  local url="$2"
  local hint="${3:-}"

  if [ -d "$dir/.git" ]; then
    git -C "$dir" pull --ff-only
  elif [ ! -e "$dir" ]; then
    if ! git clone --depth=1 "$url" "$dir"; then
      if [ -n "$hint" ]; then
        echo "error: $hint" >&2
      fi
      return 1
    fi
  else
    echo "skip: $dir already exists without .git" >&2
  fi
}

skills_dir=.agents/skills
mkdir -p "$skills_dir"
if [ ! -d "$skills_dir/moonbit-agent-guide" ]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  git clone --depth=1 https://github.com/moonbitlang/skills.git "$tmp/skills"
  cp -R "$tmp/skills/skills/." "$skills_dir/"
fi

sync_repo doc "$doc_url"
sync_repo conf "$conf_url" "private conf repo unavailable; copy conf.example/ to conf/ or set API_CONF_URL"

if [ -d .git ] && [ -f .githooks/pre-commit ]; then
  git config core.hooksPath .githooks
  chmod +x .githooks/pre-commit
fi

if [ -f package.json ] && command -v bun >/dev/null 2>&1; then
  bun i --ignore-scripts
fi
