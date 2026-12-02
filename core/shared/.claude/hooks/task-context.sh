#!/bin/bash
# task-context.sh
# Fires on every user message (UserPromptSubmit); stdout reaches the model as context.
# One line: which task this checkout holds and in what state, so the agent can tell whether
# the message continues it, concerns its open PR/MR, or is another task. It also records which
# chat works in this folder, and warns when another chat did so recently.

SCRIPTS="$(cd "$(dirname "$0")" && pwd)/../scripts"  # this hook's own checkout (hook.sh runs the checkout's hook)
PY=$(command -v python3 2>/dev/null)
"${PY:-false}" -c "" 2>/dev/null || PY=$(command -v python 2>/dev/null)
"${PY:-false}" -c "" 2>/dev/null || exit 0

INPUT=$(cat)
FIELDS=$("$PY" -c "
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    d = {}
print(d.get('session_id') or '-')
print(d.get('cwd') or '-')
" <<< "$INPUT" 2>/dev/null)
CHAT=$(printf '%s\n' "$FIELDS" | sed -n 1p)
CWD=$(printf '%s\n' "$FIELDS" | sed -n 2p)
[ -n "$CWD" ] && [ "$CWD" != "-" ] && cd "$CWD" 2>/dev/null
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
cd "$ROOT" || exit 0
[ -f .claude/scripts/plan-integrity.py ] || [ -f .claude/scripts/cg_session.py ] || exit 0  # not a codegate checkout

"$PY" "$SCRIPTS"/cg_session.py sync >/dev/null 2>&1
BRANCH=$(git branch --show-current 2>/dev/null)
REL_DIR=$("$PY" "$SCRIPTS"/cg_session.py dir 2>/dev/null)

if [ -n "$REL_DIR" ]; then
  STATE=$(cat "$REL_DIR/state" 2>/dev/null | tr -d '[:space:]')
  TICKET=$(cat "$REL_DIR/ticket" 2>/dev/null | tr -d '[:space:]')
  NAME=${TICKET:-$(basename "$REL_DIR")}
  case "$STATE" in
    MERGED|ABANDONED)
      LINE="codegate: task $NAME on '$BRANCH' is closed ($STATE). Code changes need a new task (skill cg-phase-0)." ;;
    PR_CREATED|PR_UPDATED|REWORK)
      LINE="codegate: task $NAME on '$BRANCH', state $STATE (PR/MR open). A fix to that PR/MR is rework (skill cg-rework); other code changes are a new task (skill cg-phase-0)." ;;
    *)
      LINE="codegate: task $NAME on '$BRANCH', state ${STATE:-IDLE}. Other code changes are a new task (skill cg-phase-0)." ;;
  esac
else
  LINE="codegate: no task on '${BRANCH:-detached HEAD}'. Code changes start with a task (skill cg-phase-0)."
fi

if [ -n "$CHAT" ] && [ "$CHAT" != "-" ]; then
  OTHER=$("$PY" "$SCRIPTS"/cg_session.py claim --chat "$CHAT" 2>/dev/null)
  case "$OTHER" in
    *minutes_ago*)
      MIN=$(printf '%s' "$OTHER" | sed -E 's/.*"minutes_ago": ?([0-9]+).*/\1/')
      LINE="$LINE Another chat worked in this folder $MIN min ago: if it may still be busy, start new tasks in a new worktree." ;;
  esac
fi

# The session was started in another checkout (it entered this one as a worktree): its skills,
# commands and CLAUDE.md come from there. Say so when that mixes two codegates.
LAUNCH="${CLAUDE_PROJECT_DIR:-}"
if [ -n "$LAUNCH" ] && LAUNCH=$(cd "$LAUNCH" 2>/dev/null && pwd) && [ "$LAUNCH" != "$(pwd)" ]; then
  SHIM_L=$(tr -d '[:space:]' < "$LAUNCH/.claude/codegate/shim-version" 2>/dev/null)
  SHIM_C=$(tr -d '[:space:]' < .claude/codegate/shim-version 2>/dev/null)
  if [ "$SHIM_L" != "$SHIM_C" ]; then
    LINE="$LINE codegate: skills layout ${SHIM_L:-none} ≠ checkout layout ${SHIM_C:-none} — tell the user to open a new session in $ROOT and run /cg-resume."
  elif [ -f CLAUDE.md ] && ! cmp -s CLAUDE.md "$LAUNCH/CLAUDE.md"; then
    # Once per chat (a new id after /clear or compaction gets it again).
    MARK="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/codegate/claude-md-seen"
    KEY="$CHAT $ROOT $(git hash-object CLAUDE.md 2>/dev/null)"
    if ! grep -qxF "$KEY" "$MARK" 2>/dev/null; then
      mkdir -p "$(dirname "$MARK")" 2>/dev/null && printf '%s\n' "$KEY" >> "$MARK"
      LINE="$LINE The CLAUDE.md loaded at session start is $LAUNCH's; this checkout's differs — Read $ROOT/CLAUDE.md now, its rules apply here."
    fi
  fi
fi

# An old branch runs its own old codegate and project config. origin/<base> is refreshed at most
# hourly, detached, so the hook never waits on the network.
BASE=$(bash "$SCRIPTS/cg-option.sh" base_branch main 2>/dev/null | tr -d '[:space:]')
if [ -n "$BRANCH" ] && [ "$BRANCH" != "$BASE" ]; then
  STAMP="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/codegate/base-fetched"
  if [ -z "$(find "$STAMP" -mmin -60 2>/dev/null)" ] && git remote get-url origin >/dev/null 2>&1; then
    mkdir -p "$(dirname "$STAMP")" && touch "$STAMP"
    (GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never git fetch -q origin "$BASE" </dev/null >/dev/null 2>&1 &)
  fi
  if [ -n "$(git log -1 --format=%h "HEAD..origin/$BASE" -- .claude CLAUDE.md 2>/dev/null)" ]; then
    LINE="$LINE The workflow files (.claude/, CLAUDE.md) on '$BRANCH' are behind origin/$BASE — tell the user to merge $BASE into this branch before working on it."
  fi
fi

echo "$LINE"
exit 0
