#!/bin/bash
# Tests for the thin layer that lets a session follow the checkout it works in:
#   - codegate/hook.sh runs the hook of the session's checkout (same repository), else its own;
#   - hooks/pre-enter-worktree.sh refuses a worktree with another codegate layout;
#   - task-context.sh says when the session's skills come from another layout;
#   - skills/*/SKILL.md and commands/*.md are thin: frontmatter plus the line that loads the
#     body from the checkout; the shim (thin files, settings.json, hook.sh) is pinned by
#     core/tests/shim.lock, so changing it without bumping shim-version fails here.
#
#   core/tests/run-dispatch-tests.sh          (from the cg-core checkout)
#
# Exits 0 if all assertions hold, 1 otherwise.

set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_SRC="$(cd "$SCRIPT_DIR/../shared/.claude" && pwd)"
PASS=0
FAIL=0
pass() { echo "PASS  $1"; PASS=$((PASS + 1)); }
fail() { echo "FAIL  $1"; FAIL=$((FAIL + 1)); }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# probe hook: prints its label, then what came on stdin; exits with $PROBE_EXIT.
probe() {
  mkdir -p "$1/.claude/hooks"
  printf '#!/bin/bash\necho "%s"\ncat\necho "probe-err" >&2\nexit ${PROBE_EXIT:-0}\n' "$2" > "$1/.claude/hooks/probe.sh"
}
newrepo() {
  mkdir -p "$1" && git -C "$1" init -q -b main && git -C "$1" config user.email t@t && git -C "$1" config user.name t
  git -C "$1" config core.autocrlf false
}

MAIN="$T/main"; newrepo "$MAIN"
mkdir -p "$MAIN/.claude/codegate"
cp "$CLAUDE_SRC/codegate/hook.sh" "$MAIN/.claude/codegate/"
probe "$MAIN" MAIN
git -C "$MAIN" add -A && git -C "$MAIN" commit -qm base
git -C "$MAIN" worktree add -q -b wt "$MAIN/.claude/worktrees/wt" 2>/dev/null
WT="$MAIN/.claude/worktrees/wt"; probe "$WT" WT; mkdir -p "$WT/sub/deeper"
git -C "$MAIN" worktree add -q -b old "$T/old" 2>/dev/null
OLD="$T/old"; rm -f "$OLD/.claude/hooks/probe.sh"           # a branch without the hook
OTHER="$T/other"; newrepo "$OTHER"; probe "$OTHER" OTHER    # another repository
OUTSIDE="$T/outside"; mkdir -p "$OUTSIDE"
DISPATCH="$MAIN/.claude/codegate/hook.sh"

# run <dir> <name> [stdin] → sets OUT, ERR, RC
run() {
  local errf="$T/err"
  OUT=$(printf '%s' "${3:-{\}}" | ( cd "$1" && bash "$DISPATCH" "$2" 2>"$errf" ))
  RC=$?; ERR=$(cat "$errf")
}
expect_label() {  # <name> <dir> <label>
  run "$2" probe
  [ "$(printf '%s\n' "$OUT" | head -1)" = "$3" ] && [ "$RC" = 0 ] && pass "$1" || fail "$1 (got '$(printf '%s' "$OUT" | head -1)', exit $RC)"
}

echo "-- hook.sh picks the checkout --"
expect_label "main checkout runs its own hook"            "$MAIN"              MAIN
expect_label "worktree runs the worktree's hook"          "$WT"                WT
expect_label "subdirectory of the worktree too"           "$WT/sub/deeper"     WT
expect_label "worktree without the hook falls back"       "$OLD"               MAIN
expect_label "another repository: own hook, not theirs"   "$OTHER"             MAIN
expect_label "outside any repository: own hook"           "$OUTSIDE"           MAIN

echo ""
echo "-- hook.sh is transparent --"
run "$WT" probe '{"cwd":"x","tool_input":{"command":"git push"}}'
printf '%s' "$OUT" | grep -qF '{"cwd":"x","tool_input":{"command":"git push"}}' && pass "stdin reaches the hook unchanged" || fail "stdin reaches the hook unchanged"
[ "$ERR" = "probe-err" ] && pass "stderr is the hook's" || fail "stderr is the hook's (got '$ERR')"
OUT=$(printf '{}' | ( cd "$WT" && PROBE_EXIT=2 bash "$DISPATCH" probe 2>/dev/null )); RC=$?
[ "$RC" = 2 ] && pass "a blocking exit 2 survives" || fail "a blocking exit 2 survives (got $RC)"
run "$WT" no-such-hook
[ "$RC" = 0 ] && printf '%s' "$ERR" | grep -q "no hook 'no-such-hook'" && pass "missing hook: exit 0, said on stderr" || fail "missing hook: exit 0, said on stderr (exit $RC, '$ERR')"
run "$WT" "../hooks/probe"
[ "$RC" = 0 ] && [ -z "$OUT" ] && pass "a name with a path is refused" || fail "a name with a path is refused"

echo ""
echo "-- pre-enter-worktree.sh --"
GUARD="$CLAUDE_SRC/hooks/pre-enter-worktree.sh"
mkshim() { mkdir -p "$1/.claude/codegate" "$1/.claude/scripts"; echo "$2" > "$1/.claude/codegate/shim-version"; touch "$1/.claude/scripts/cg_session.py"; }
L="$T/g-launch"; S="$T/g-same"; D="$T/g-diff"; N="$T/g-none"; X="$T/g-plain"
mkshim "$L" 3; mkshim "$S" 3; mkshim "$D" 4
mkdir -p "$N/.claude/scripts" && touch "$N/.claude/scripts/cg_session.py"   # codegate, before the layout
mkdir -p "$X"                                                              # not codegate at all
guard() {  # <name> <json> <want_exit>
  local got
  printf '%s' "$2" | CLAUDE_PROJECT_DIR="$L" bash "$GUARD" >/dev/null 2>"$T/gerr"; got=$?
  [ "$got" = "$3" ] && pass "$1" || fail "$1 (want $3, got $got: $(cat "$T/gerr"))"
}
guard "same layout: enter"                 "{\"tool_input\":{\"path\":\"$S\"}}" 0
guard "other layout: refused"              "{\"tool_input\":{\"path\":\"$D\"}}" 2
guard "branch before the layout: refused"  "{\"tool_input\":{\"path\":\"$N\"}}" 2
guard "not a codegate checkout: enter"     "{\"tool_input\":{\"path\":\"$X\"}}" 0
guard "new worktree by name: enter"        '{"tool_input":{"name":"x"}}'       0
WIN=$(cd "$D" && pwd -W 2>/dev/null | sed 's|/|\\\\|g')
[ -n "$WIN" ] && guard "windows backslash path: refused" "{\"tool_input\":{\"path\":\"$WIN\"}}" 2
printf '{"tool_input":{"path":"%s"}}' "$D" | CLAUDE_PROJECT_DIR="$L" bash "$GUARD" 2>&1 >/dev/null | grep -q "/cg-resume" \
  && pass "refusal says what to do" || fail "refusal says what to do"

echo ""
echo "-- task-context.sh: skills from another layout --"
PYOK=; for P in python3 python; do "$P" -c "" 2>/dev/null && PYOK=1 && break; done
if [ -n "$PYOK" ]; then
  for C in "$MAIN" "$WT"; do
    mkdir -p "$C/.claude/scripts" "$C/.claude/codegate"
    cp "$CLAUDE_SRC/scripts/cg_session.py" "$C/.claude/scripts/"
  done
  echo 1 > "$MAIN/.claude/codegate/shim-version"; echo 2 > "$WT/.claude/codegate/shim-version"
  CTX="$CLAUDE_SRC/hooks/task-context.sh"
  LINE=$(printf '{"cwd":"%s"}' "$WT" | CLAUDE_PROJECT_DIR="$MAIN" bash "$CTX" 2>/dev/null)
  printf '%s' "$LINE" | grep -q "layout 1 ≠ checkout layout 2" && pass "layout mismatch is on the codegate: line" || fail "layout mismatch is on the codegate: line ('$LINE')"
  echo 2 > "$MAIN/.claude/codegate/shim-version"
  echo "rules A" > "$MAIN/CLAUDE.md"; echo "rules B" > "$WT/CLAUDE.md"
  LINE=$(printf '{"cwd":"%s","session_id":"c1"}' "$WT" | CLAUDE_PROJECT_DIR="$MAIN" bash "$CTX" 2>/dev/null)
  printf '%s' "$LINE" | grep -q "Read .*CLAUDE.md now" && pass "different CLAUDE.md: pointer once" || fail "different CLAUDE.md: pointer once ('$LINE')"
  LINE=$(printf '{"cwd":"%s","session_id":"c1"}' "$WT" | CLAUDE_PROJECT_DIR="$MAIN" bash "$CTX" 2>/dev/null)
  printf '%s' "$LINE" | grep -q "CLAUDE.md" && fail "pointer not repeated in the same chat" || pass "pointer not repeated in the same chat"
  LINE=$(printf '{"cwd":"%s","session_id":"c1"}' "$MAIN" | CLAUDE_PROJECT_DIR="$MAIN" bash "$CTX" 2>/dev/null)
  printf '%s' "$LINE" | grep -q "layout\|CLAUDE.md" && fail "started here: nothing extra" || pass "started here: nothing extra"
else
  echo "SKIP  task-context cases (no python)"
fi

echo ""
echo "-- the thin layer --"
INJ='!`cat "$(git rev-parse --show-toplevel)/.claude/codegate/%s/%s.md"`'
check_thin() {  # <file> <kind> <name>
  local want body
  want=$(printf "$INJ" "$2" "$3")
  body=$(awk 'NR==1&&/^---$/{p=1;next} p&&/^---$/{p=0;b=1;next} b' "$1" | sed 's/\r$//' | grep -v '^Arguments: \$ARGUMENTS$' | grep -v '^$')
  if [ "$body" = "$want" ] && [ -f "$CLAUDE_SRC/codegate/$2/$3.md" ]; then pass "thin: $2/$3"
  else fail "thin: $2/$3 — after the frontmatter only the loading line (and Arguments:), and codegate/$2/$3.md must exist"; fi
}
for f in "$CLAUDE_SRC"/skills/*/SKILL.md; do check_thin "$f" skills "$(basename "$(dirname "$f")")"; done
for f in "$CLAUDE_SRC"/commands/*.md; do check_thin "$f" commands "$(basename "$f" .md)"; done
for f in "$CLAUDE_SRC"/codegate/skills/*.md; do n=$(basename "$f" .md); [ -f "$CLAUDE_SRC/skills/$n/SKILL.md" ] || fail "body without a skill: $n"; done
for f in "$CLAUDE_SRC"/codegate/commands/*.md; do n=$(basename "$f" .md); [ -f "$CLAUDE_SRC/commands/$n.md" ] || fail "body without a command: $n"; done
grep -l '\$ARGUMENTS' "$CLAUDE_SRC"/codegate/commands/*.md 2>/dev/null | while read -r f; do echo "FAIL  \$ARGUMENTS in a body is never filled in: $f"; done | grep -q . && fail "bodies use \$ARGUMENTS" || pass "no \$ARGUMENTS in bodies"

# The shim: what a session takes from the folder it started in. Descriptions are left out —
# a stale description only words a trigger differently.
shim_hash() {
  ( cd "$CLAUDE_SRC" && for f in settings.json codegate/hook.sh $(ls skills/*/SKILL.md commands/*.md | sort); do
      echo "== $f"; sed 's/\r$//' "$f" | grep -v '^description:'
    done ) | sha256sum | awk '{print $1}'
}
LOCK="$SCRIPT_DIR/shim.lock"
VER=$(tr -d '[:space:]' < "$CLAUDE_SRC/codegate/shim-version")
GOT="$VER $(shim_hash)"
if [ "$(cat "$LOCK" 2>/dev/null | tr -d '\r')" = "$GOT" ]; then pass "shim.lock matches"
else
  fail "shim.lock: the thin layer changed (or shim-version did). Bump .claude/codegate/shim-version if sessions on the old layout must not enter worktrees on the new one, then write: echo \"\$VER \$(hash)\" > core/tests/shim.lock — now: $GOT"
fi

echo ""
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" = 0 ]
