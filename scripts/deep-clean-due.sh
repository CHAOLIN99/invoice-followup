#!/bin/sh
# Counts PRs merged since the last deep-clean issue. With --open, opens a new
# deep-clean issue listing them once there are at least $DEEP_CLEAN_EVERY (default 5).
# Needs the GitHub CLI (gh) signed in, or GH_TOKEN in CI.
set -e
EVERY=${DEEP_CLEAN_EVERY:-5}
LABEL=deep-clean

if [ "$(gh issue list --label "$LABEL" --state open --json number --jq length)" -gt 0 ]; then
  echo "A deep-clean issue is already open."
  exit 0
fi

base=$(gh repo view --json defaultBranchRef --jq .defaultBranchRef.name)
since=$(gh issue list --label "$LABEL" --state all --limit 1 --json createdAt --jq '.[0].createdAt // "1970-01-01T00:00:00Z"')
# Deep-clean PRs themselves do not count toward the next one.
prs=$(gh pr list --state merged --base "$base" --limit 200 --json number,title,mergedAt,labels --jq \
  ".[] | select(.mergedAt > \"$since\" and ([.labels[].name] | index(\"$LABEL\") | not)) | \"- #\(.number) \(.title)\"")
count=$(printf '%s' "$prs" | grep -c '^- #' || true)
echo "$count of $EVERY merged PRs since the last deep clean."

[ "$1" = "--open" ] && [ "$count" -ge "$EVERY" ] || exit 0

url=$(gh repo view --json url --jq .url)
gh label create "$LABEL" --color 5319e7 --description "Periodic cleanup pass" --force >/dev/null
gh issue create --label "$LABEL" --title "Deep clean after $count merged PRs" --body "$(cat <<BODY
Time for a deep clean. Follow [docs/deep-clean.md]($url/blob/HEAD/docs/deep-clean.md), in one PR labelled \`$LABEL\` that closes this issue.

Scope: the files these PRs touched.

$prs
BODY
)"
