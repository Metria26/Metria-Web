# PROGRESS — Metria 15-Day Pre-Semester Sprint (Jan 1–15, 2027)

> Tracks the **whole 15-day plan** in `plan.md`: every day/work package (D1–D15, all Ws) plus step-level detail for the current active W/D.
> Update after every completed step and at each day handoff: schedule status, current step/status, checklist, files touched, commits/commands/tests run, blockers, next step.
> Keep the `Done / Next / Blockers` handoff note current and mirror day status in `plan.md` §13.

## Current focus

- **Active day / package:** D1 (Fri Jan 1) — **W0-A** Admin membership activation + role assignment actions (Hassan, 1.0 VD)
- **Detailed plan:** `plad-d1.md`
- **Branch:** `feat/w0-a-admin-actions`
- **Current step:** Step 6 in progress — docs (`README.md`, `plan.md` tracker) updated; paused before opening PR to notify owner for manual test
- **Blockers:** Local pgTAP cannot run (Docker/Podman not installed); needs CI or owner environment; owner cloud backup/pre-flight required before cloud migration push

## 15-day schedule tracker

| Day | Date (2027) | Owner | Work package | Status | Handoff / notes |
|---|---|---|---|---|---|
| 1 | Fri Jan 1 | Hassan | W0-A Admin membership/role actions | In review | Steps 0–5 done; docs logged; awaiting owner manual-test go-ahead before PR/cloud push/merge; pgTAP pending CI (no local Docker) |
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
- [ ] Step 6: Docs (`README.md`, `plan.md` tracker) [done]; PR/CI, cloud migration, merge/deploy, production smoke [paused for owner manual test before PR]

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
- `docs: log W0-A admin actions` (this edit)

### Commands / gates run (current package)

- `git fetch origin` → `origin/main` at `2e3c87d`; branch 2 ahead / 0 behind; `git merge --ff-only origin/main` → already up to date (Step 0).
- `messages/en.json` parsed with `ConvertFrom-Json` → JSON OK.
- `pnpm exec eslint` on all changed admin files + `contracts.test.ts` → clean (0 warnings/errors).
- `pnpm exec tsc --noEmit` → only pre-existing missing-dependency errors (`exceljs`, `jszip` in booking/projects export); no errors in W0-A files.
- `pnpm exec vitest run src/features/admin/management/contracts.test.ts` → 1 file, 24 tests passed.
- `pnpm exec supabase status` → Docker/Podman not installed, local pgTAP could not run. SQL file assertion count checked statically (`plan(56)` = 56 assertion statements); execution pending CI/owner environment.

## Blockers / open questions (global)

- Cloud migration push is owner-gated: backup + `supabase migration list --linked` reconciliation must be green before `db push --linked`.
- Local pgTAP run requires starting local Supabase; if it cannot start within ~10 min, report as not run and rely on owner/CI.

## Day-by-day handoff log

### D1 — Fri Jan 1 — W0-A (Hassan) — In progress

- **Done:** Branch + full-plan tracker set up; `AGENTS.md` rule updated; Step 0 synced with `origin/main`; Step 1 registry delta added (`membership.status.changed`, 3 private/public RPCs, errors, TS symbols); Step 2 migration added with 3 audited RPCs, public wrappers and grants; Steps 3–4 added contracts/actions/loaders, functional client views (approve/reactivate/suspend, assign/revoke/reassign), page prop, and i18n copy; Step 5 added Vitest contracts (24 passed), eslint/tsc checked, and 56-assertion pgTAP file `admin-management.rls.test.sql`; Step 6 docs updated (`README.md` phase log, `plan.md` tracker row `In review`).
- **Next:** Owner manual-test notification/go-ahead before PR → push branch + open PR → CI (incl. `supabase test db` pgTAP) → cloud migration push after backup/pre-flight → merge/deploy → production smoke.
- **Blockers:** Local pgTAP execution blocked (Docker/Podman absent); must run in CI or owner environment; cloud migration push owner-gated after backup + `supabase migration list --linked` check.

## Overall handoff note

- **Done:** Full 15-day tracker live; W0-A Steps 0–5 complete and committed; README/plan/PROGRESS docs updated and committed.
- **Next:** Notify owner for manual test before opening PR; then PR/CI/cloud migration/merge/deploy.
- **Blockers:** Local pgTAP not runnable without Docker; cloud migration needs owner backup/pre-flight before push.
