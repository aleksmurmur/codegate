#!/bin/bash
# pre-enter-worktree.sh
# Fires before EnterWorktree. The session keeps the skills, commands, settings.json and
# CLAUDE.md of the folder it was started in (CLAUDE_PROJECT_DIR); the worktree brings its own
# phase texts and hooks (they are read from the checkout the session works in). The two must
# agree on the thin layer that ties them together — its number is `.claude/codegate/shim-version`.
# When they differ, or the worktree has none (its branch predates the layout), entering it
# would run a mix of two codegates: blocked, with what to do instead.
#
# A worktree created by name (no `path`) or one that is not a codegate checkout is let through.

INPUT=$(cat)
TARGET=$(printf '%s' "$INPUT" | sed -n 's/.*"tool_input" *: *{[^}]*"path" *: *"\([^"]*\)".*/\1/p' | sed 's/\\\\/\//g')
[ -n "$TARGET" ] || exit 0
[ -d "$TARGET" ] || exit 0   # the tool reports a bad path itself

LAUNCH="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
read_shim() { tr -d '[:space:]' < "$1/.claude/codegate/shim-version" 2>/dev/null; }
HERE=$(read_shim "$LAUNCH")
THERE=$(read_shim "$TARGET")

# Not a codegate checkout at all: nothing to mix.
[ -z "$THERE" ] && [ ! -f "$TARGET/.claude/scripts/cg_session.py" ] && exit 0
[ -n "$HERE" ] && [ "$HERE" = "$THERE" ] && exit 0

cat >&2 <<EOF
codegate: this session runs the skills and commands of $LAUNCH (codegate layout ${HERE:-none}),
and the worktree $TARGET has layout ${THERE:-none — its branch predates it}. Entered from here, its
tasks would run on a mix of two codegate versions. Do not enter it from this session: tell the
user to open a new Claude Code session in that directory and run /cg-resume there.
EOF
exit 2
