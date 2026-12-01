#!/bin/bash
# hook.sh <name> — the one entry settings.json gives every codegate hook.
#
# Claude Code reads settings.json, skills and hooks from the folder the session was started
# in, and keeps doing so after the session moves into a worktree (EnterWorktree). Codegate is
# versioned with the project's branch, so that folder may hold another codegate than the
# checkout the session works in. This file runs `.claude/hooks/<name>.sh` of the checkout the
# session works in instead: the hook process starts in the session's current directory.
#
# The checkout's hook runs when that checkout belongs to the same repository as this file
# (the main checkout or one of its worktrees) and has the hook. Otherwise — another
# repository, a branch from before the hook existed, outside any repository — this file's own
# checkout runs its hook, as before this file existed: a guard is never skipped silently.
#
# stdin, stdout, stderr and the exit code are the hook's own (exec). Keep this file small and
# stable: it is part of the layout `shim-version` numbers.

NAME=$1
case "$NAME" in ""|*/*|*..*) echo "codegate: hook.sh needs a hook name, got '$NAME'" >&2; exit 0 ;; esac

OWN_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HOOK="$OWN_ROOT/.claude/hooks/$NAME.sh"

if ROOT=$(git rev-parse --show-toplevel 2>/dev/null) && ROOT=$(cd "$ROOT" && pwd) \
   && [ "$ROOT" != "$OWN_ROOT" ] && [ -f "$ROOT/.claude/hooks/$NAME.sh" ]; then
  COMMON=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  OWN_COMMON=$(git -C "$OWN_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  if [ -n "$COMMON" ] && [ "$(cd "$COMMON" 2>/dev/null && pwd)" = "$(cd "$OWN_COMMON" 2>/dev/null && pwd)" ]; then
    HOOK="$ROOT/.claude/hooks/$NAME.sh"
  fi
fi

[ -f "$HOOK" ] || { echo "codegate: no hook '$NAME' in $(dirname "$HOOK"), skipped" >&2; exit 0; }
exec bash "$HOOK"
