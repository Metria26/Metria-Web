# PROGRESS — Metria 15-Day Pre-Semester Sprint (Jan 1–15, 2027)

> Tracks the **whole 15-day plan** in `plan.md`: every day/work package (D1–D15, all Ws) plus step-level detail for the current active W/D.
> Update after every completed step and at each day handoff: schedule status, current step/status, checklist, files touched, commits/commands/tests run, blockers, next step.
> Keep the `Done / Next / Blockers` handoff note current and mirror day status in `plan.md` §13.

## Current focus

- **Active day / package:** D1 (Fri Jan 1) — **W0-A** Admin membership activation + role assignment actions (Hassan, 1.0 VD)
- **Detailed plan:** `plad-d1.md`
- **Branch:** `feat/w0-a-admin-actions`
- **Current step:** Step 6 in progress — cloud pre-flight reconciled, W0-A migration applied to cloud and verified; owner requested PR + Render redeploy for direct production testing (PR/CI/merge/deploy pending)
- **Blockers:** Local pgTAP cannot run (Docker/Podman not installed); CI is the pgTAP gate. Cloud project has no physical backups/PITR (`backups list` empty) and local `db dump` needs Docker; pre-push schema snapshot + rollback SQL saved under `%TEMP%\opencode` instead; migration is additive functions only.

## 15-day schedule tracker

| Day | Date (2027) | Owner | Work package | Status | Handoff / notes |
|---|---|---|---|---|---|
| 1 | Fri Jan 1 | Hassan | W0-A Admin membership/role actions | In progress | Cloud history reconciled + W0-A migration applied/verified; PR/CI/merge + Render deploy pending for owner production test; pgTAP pending CI (no local Docker) |
| 2 | Sat Jan 2 | Zohaib | W0-B Terms + offering staff | Not started | |
| 3 | Sun Jan 3 | Hassan | W1-A Objections pt 1 | Not started | |
| 4 | Mon Jan 4 | Zohaib | W1-B Coursework pt 1 | Not started | |
| 5 | Tue Jan 5 | Hassan | W1-A Objections pt 2 | Not started | |
| 6 | Wed Jan 6 | Zohaib | W1-B Coursework pt 2 | Not started | |
| 7 | Thu Jan 7 | Hassan | W1-C Notifications pt 1 | Not started | |
| 8 | Fri Jan 8 | Zohaib | W1-B Coursework pt 3 + W1-D Calendar pt 1 | Not started | |
| 9 | Sat Jan 9 | Hassan | W1-C Notifications pt 2 | Not started | |
| 10 | Sun Jan 10 | Zohaib | W1-D Calendar pt 2 | Not started | |
| 11 | Mon Jan 11 | Hassan | W2-A Revenue share pt 1 | Not started | |
| 12 | Tue Jan 12 | Zohaib | W0-C Profile + nav/copy + W3 reserve | Not started | |
| 13 | Wed Jan 13 | Hassan | W2-A Revenue share pt 2 + W3 reserve (feature freeze) | Not started | |
| 14 | Thu Jan 14 | Zohaib | W3 Ops + docs | Not started | |
| 15 | Fri Jan 15 | Joint | Release gate + flag activation | Not started | |

## Current package detail — D1 / W0-A

### Step checklist

- [x] Setup: created branch `feat/w0-a-admin-actions`, saved plan `plad-d1.md`, created `PROGRESS.md`, added progress-tracking rule to root `AGENTS.md`
- [x] Step 0: Sync with `origin/main` and confirm pre-flight assumptions
- [x] Step 1: Registry delta in `docs/SYMBOL_REGISTRY.md` (commit)
- [x] Step 2: Additive migration `20270101000000_s_admin_membership_roles.sql` with 3 audited RPCs + wrappers/grants (commit)
- [x] Step 3: `contracts.ts`, `actions.ts`, `data.ts` loaders (commit with Step 4)
- [x] Step 4: Membership and roles UI + pages + `messages/en.json` (commit)
- [x] Step 5: Minimal tests — pgTAP `admin-management.rls.test.sql`, vitest `contracts.test.ts`, targeted eslint + tsc (commit; pgTAP execution pending CI/owner — no Docker locally)
- [x] Step 6a: Docs (`README.md`, `plan.md` tracker) updated
- [x] Step 6b: Cloud pre-flight reconciled — verified all 17 post-Nov-13 migrations (`20261125100000`–`20261206000000`) functionally applied in cloud, repaired remote migration history, saved pre-push schema snapshot/rollback SQL, pushed `20270101000000_s_admin_membership_roles.sql`, verified 6 functions + grants + SECURITY DEFINER/invoker + search_path + migration history
- [ ] Step 6c: Push branch → open PR → CI (incl. pgTAP) → merge → Render deploy → production smoke/owner test

### Files touched (current package)

- Setup: `plad-d1.md`, `PROGRESS.md`, `AGENTS.md`
- Step 1: `docs/SYMBOL_REGISTRY.md` (event name, functions list, new 2027-01-01 registry delta section)
- Step 2: `supabase/migrations/20270101000000_s_admin_membership_roles.sql` (3 audited RPCs + public wrappers + grants)
- Steps 3–4: `src/features/admin/management/{contracts.ts,actions.ts,data.ts}`, `ui/{memberships-admin-view.tsx,roles-admin-view.tsx}`, `src/app/(admin)/admin/memberships/page.tsx`, `messages/en.json`
- Step 5: `src/features/admin/management/contracts.test.ts`, `supabase/tests/admin-management.rls.test.sql`
- Step 6: `README.md` (phase log entry), `plan.md` (§13 D1 row `In review`), `PROGRESS.md`

### Commits (current package)

- `2803aa7` chore: add W0-A D1 plan and progress tracking
- `efebf12` docs: expand PROGRESS.md to track full 15-day plan
- `eb3f93f` docs(registry): add W0-A admin RPCs and membership audit event
- `b43064d` feat(db): add audited admin membership and role RPCs
- `c80175c` feat(admin): wire membership and role management actions and UI
- `a9c1879` test(admin): cover membership/role RPC guards and contracts
- `b5a2514` docs: log W0-A admin actions
- (`docs: ...` cloud reconciliation state update pending)

### Commands / gates run (current package)

- `git fetch origin` → `origin/main` at `2e3c87d`; branch 2 ahead / 0 behind; `git merge --ff-only origin/main` → already up to date (Step 0).
- `messages/en.json` parsed with `ConvertFrom-Json` → JSON OK.
- `pnpm exec eslint` on all changed admin files + `contracts.test.ts` → clean (0 warnings/errors).
- `pnpm exec tsc --noEmit` → only pre-existing missing-dependency errors (`exceljs`, `jszip` in booking/projects export); no errors in W0-A files.
- `pnpm exec vitest run src/features/admin/management/contracts.test.ts` → 1 file, 24 tests passed.
- `pnpm exec supabase status` → Docker/Podman not installed, local pgTAP could not run. SQL file assertion count checked statically (`plan(56)` = 56 assertion statements); execution pending CI/owner environment.
- `pnpm exec supabase migration list --linked` → remote history stopped at `20261113000000`; 17 repo migrations `20261125100000`–`20261206000000` were functionally applied in cloud but unrecorded. Verified all expected tables/columns/constraints/functions/grants/security-definer bodies and latest function signatures present; `migration repair --linked --status applied` recorded the 17 versions.
- Pre-push safety: `supabase backups list` showed no physical backups/PITR; `supabase db dump` failed without Docker. Saved local catalog/function/row-count snapshot (`150,566` bytes) + W0-A rollback SQL in `%TEMP%\opencode`; `plan` verified migration is additive functions only.
- `pnpm exec supabase db push --linked --dry-run --skip-vault` → only `20270101000000_s_admin_membership_roles.sql`; `db push --linked --skip-vault --yes` applied successfully.
- Post-push cloud check → all 6 functions exist, `authenticated` execute on all, `anon` execute on none, private functions `SECURITY DEFINER`, public wrappers invoker, all `search_path=""`, migration history row `20270101000000` present.
- `GET https://metria-web.onrender.com/api/health` → `200 {"status":"ok"}` before W0-A deploy.

## Blockers / open questions (global)

- Local pgTAP run requires Docker (not installed); CI `supabase test db` is the execution gate for the new 56-assertion pgTAP file.
- Cloud physical backups/PITR are unavailable on the current plan; schema snapshot + explicit rollback SQL captured locally before the additive push.

## Day-by-day handoff log

### D1 — Fri Jan 1 — W0-A (Hassan) — In progress

- **Done:** Branch + full-plan tracker set up; `AGENTS.md` rule updated; Step 0 synced with `origin/main`; Step 1 registry delta added (`membership.status.changed`, 3 private/public RPCs, errors, TS symbols); Step 2 migration added with 3 audited RPCs, public wrappers and grants; Steps 3–4 added contracts/actions/loaders, functional client views (approve/reactivate/suspend, assign/revoke/reassign), page prop, and i18n copy; Step 5 added Vitest contracts (24 passed), eslint/tsc checked, and 56-assertion pgTAP file `admin-management.rls.test.sql`; Step 6 docs updated and cloud pre-flight completed: remote history repaired for 17 functionally-verified migrations (`20261125100000`–`20261206000000`), pre-push snapshot/rollback saved, W0-A migration applied to cloud and verified.
- **Next:** Push branch + open PR → CI (incl. `supabase test db` pgTAP) → merge → Render auto-deploy → owner production smoke test.
- **Blockers:** Local pgTAP execution blocked (Docker/Podman absent); CI is the gate. Physical cloud backups/PITR unavailable; additive-only migration applied with local schema snapshot/rollback SQL.

## Overall handoff note

- **Done:** Full 15-day tracker live; W0-A Steps 0–6a/6b complete and committed; cloud migration `20270101000000` applied and verified; docs updated.
- **Next:** Open PR, wait CI, merge to trigger Render redeploy, confirm health, hand off production smoke checklist to owner.
- **Blockers:** Local pgTAP not runnable without Docker (CI covers); no physical cloud backups available (snapshot + rollback saved).
