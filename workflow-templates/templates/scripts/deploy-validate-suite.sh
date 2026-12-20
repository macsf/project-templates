#!/usr/bin/env bash
# Chooses Deploy's CI suite: smoke when this main push is a merged PR (PR already
# ran full CI); full for workflow_dispatch, direct pushes, or failed lookup.
# Prints suite=smoke|full on stdout for $GITHUB_OUTPUT; reason on stderr.
set -euo pipefail

EVENT_NAME="${EVENT_NAME:?EVENT_NAME is required}"
HEAD_SHA="${HEAD_SHA:?HEAD_SHA is required}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
GITHUB_TOKEN="${GITHUB_TOKEN:?GITHUB_TOKEN is required}"

if [ "$EVENT_NAME" = "workflow_dispatch" ]; then
  echo "Deploy suite=full (workflow_dispatch; no PR assumed)" >&2
  echo "suite=full"
  exit 0
fi

# List PRs associated with this commit (includes squash-merge commits on main).
# Fail closed to full when the API errors or returns nothing.
api_url="https://api.github.com/repos/${GITHUB_REPOSITORY}/commits/${HEAD_SHA}/pulls"
response="$(curl -sS -w '\n%{http_code}' \
  -H "Authorization: Bearer ${GITHUB_TOKEN}" \
  -H "Accept: application/vnd.github+json" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "$api_url")" || {
  echo "Deploy suite=full (PR lookup request failed)" >&2
  echo "suite=full"
  exit 0
}

http_body="$(printf '%s\n' "$response" | sed '$d')"
http_code="$(printf '%s\n' "$response" | tail -n1)"

if [ "$http_code" != "200" ]; then
  echo "Deploy suite=full (PR lookup HTTP ${http_code})" >&2
  echo "suite=full"
  exit 0
fi

pr_count="$(printf '%s' "$http_body" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))' 2>/dev/null || echo 0)"

if [ "$pr_count" -gt 0 ] 2>/dev/null; then
  echo "Deploy suite=smoke (${pr_count} associated PR(s) for ${HEAD_SHA})" >&2
  echo "suite=smoke"
else
  echo "Deploy suite=full (no associated PR for ${HEAD_SHA})" >&2
  echo "suite=full"
fi
