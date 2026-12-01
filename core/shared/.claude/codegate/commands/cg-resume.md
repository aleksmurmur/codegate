# Resume Session

Use this when returning to an interrupted session after context compaction,
a new Claude Code window, or an unexpected stop.

## Steps

1. **Find the active session**

   `python3 .claude/scripts/cg_session.py dir` → the session of the branch checked out here
   (restored from the shared copy if this worktree lost it). Not this branch's task? `/cg-tasks`
   lists all of them; move to that task's worktree first (`EnterWorktree`). Without `EnterWorktree`, or when its hook refuses the move (that worktree has another codegate layout than this session), do not `cd` there — sub-agents would stay in this folder: tell the user to open a conversation in that directory and run `/cg-resume` there.
   If the file doesn't exist or is empty: say "No active session found. Start a new
   task with /cg-feature, /cg-bugfix, or /cg-refactor."

2. **Read session state**

   Read these files (skip any that don't exist):
   - `.ai/sessions/{id}/state` — current phase
   - `.ai/sessions/{id}/task.md` — original task description
   - `.ai/sessions/{id}/path`, `short-path.md`, `requirements.md` — the short path, when the
     task took it (no PLAN.md then)
   - `.ai/sessions/{id}/elicitation.md` — Q&A answers
   - `.ai/sessions/{id}/design.md` — the design draft, its critique and the dispositions (Phase 1 names the step to resume when one is missing)
   - `.ai/sessions/{id}/PLAN.md` — implementation plan with checklist
   - `.ai/sessions/{id}/decisions/` — directory of ADR files, one per non-obvious decision (filename pattern: `NNN-slug.md`)
   - `.ai/sessions/{id}/audit.log` — last few lines for recent activity

3. **Report where things stand**

   Tell the user clearly:
   - What the task is
   - Its state and the phase it means — any of the states in `CLAUDE.md`, read as `/cg-status`
     reads them (`.claude/codegate/commands/cg-status.md`, "Next step by state")
   - What has been done (completed checklist items, if in IMPLEMENTING)
   - What comes next (the exact next action)

   Example output:
   ```
   Active session: 20260412-143022-add-weekly-digest
   Task: Add weekly email digest for uptime summary
   State: IMPLEMENTING

   Completed:
   [x] 1. Add digest_sent_at column — V21__add_digest_fields.sql
   [x] 2. Modify DigestScheduler.kt — add weekly job

   Remaining:
   [ ] 3. Add opt-out column to users table — V22__digest_optout.sql
   [ ] 4. Update DigestScheduler to check opt-out before sending
   [ ] 5. Add tests for opt-out logic

   Next step: Continue implementation from item 3.
   I'll pick up from where we left off.
   ```

4. **Resume**

   After reporting, immediately continue from the next step without waiting for the
   user to say "continue" — they ran /cg-resume because they want to keep going.

   Load the skill of the current phase (`cg-phase-N`, or `cg-rework` after the PR/MR) and follow it.
   A closed task (MERGED / ABANDONED) has nothing to resume: say so; new work is a new task.
