#!/usr/bin/env bash
# Decides whether a push to main should deploy. Prints `skip_deploy=true|false`
# on stdout (append it to $GITHUB_OUTPUT) and the reason on stderr.
#
# Inputs (env): EVENT_NAME, BEFORE_SHA, HEAD_SHA
#
# Every push to main deploys (the workflow's path filter already ignores docs-only pushes), unless any
# commit in the push (BEFORE_SHA..HEAD_SHA) contains "[skip deploy]" or every commit in the push is
# a non-shipping commit (`chore`, `ci`, `docs`, `test` or `build`, e.g. `chore: ...` or `ci(scope): ...`). Scanning the whole push, not only the head, keeps a --no-ff merge commit from
# hiding the marker. Manual runs always deploy.
set -euo pipefail

EVENT_NAME="${EVENT_NAME:?EVENT_NAME is required}"
HEAD_SHA="${HEAD_SHA:?HEAD_SHA is required}"
BEFORE_SHA="${BEFORE_SHA:-}"

if [ "$EVENT_NAME" = "workflow_dispatch" ]; then
  echo "Manual run: deploying" >&2
  echo "skip_deploy=false"
  exit 0
fi

# A new branch or force-push has no usable "before"; fall back to the head commit.
if [ -n "$BEFORE_SHA" ] \
  && [ "$BEFORE_SHA" != "0000000000000000000000000000000000000000" ] \
  && git cat-file -e "${BEFORE_SHA}^{commit}" 2>/dev/null; then
  range=("${BEFORE_SHA}..${HEAD_SHA}")
else
  range=(-1 "$HEAD_SHA")
fi

messages="$(git log --format=%B "${range[@]}")"
subjects="$(git log --format=%s "${range[@]}")"

if grep -qiF '[skip deploy]' <<<"$messages"; then
  echo "Skipping deploy: a commit in this push contains [skip deploy]" >&2
  echo "skip_deploy=true"
elif [ -n "$subjects" ] && ! grep -qvE '^(chore|ci|docs|test|build)(\([^)]*\))?!?:' <<<"$subjects"; then
  echo "Skipping deploy: all commits in this push are chore, ci, docs, test or build commits" >&2
  echo "skip_deploy=true"
else
  echo "Deploying: push to main" >&2
  echo "skip_deploy=false"
fi
