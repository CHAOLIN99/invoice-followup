#!/bin/sh
# AGENTS.md is the one agent-instruction file; CLAUDE.md must be a symlink to it,
# and it must stay short (every line loads into every agent session).
set -e
BUDGET=${AGENT_DOC_BUDGET:-80}
lines=$(wc -l < AGENTS.md)
[ "$lines" -le "$BUDGET" ] || { echo "AGENTS.md is $lines lines (budget $BUDGET)"; exit 1; }
[ "$(readlink CLAUDE.md)" = "AGENTS.md" ] || { echo "CLAUDE.md must be a symlink to AGENTS.md"; exit 1; }
echo "agent docs ok ($lines/$BUDGET lines)"
