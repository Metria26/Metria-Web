# PROGRESS — Metria 15-Day Pre-Semester Sprint (Jan 1–15, 2027)

> Tracks the **whole 15-day plan** in `plan.md`: every day/work package (D1–D15, all Ws) plus step-level detail for the current active W/D.
> Update after every completed step and at each day handoff: schedule status, current step/status, checklist, files touched, commits/commands/tests run, blockers, next step.
> Keep the `Done / Next / Blockers` handoff note current and mirror day status in `plan.md` §13.

## Current focus

- **Active day / package:** D1 (Fri Jan 1) — **D1 extension: Course/Section single-owner model + Offering -> Course rename** (approved by user; W0-A admin actions already deployed with owner QA pending)
- **Detailed plan:** `plan-d1.md` (new approved plan); `plad-d1.md` is the historical W0-A D1 plan
- **Branch:** `feat/course-section-model`
- **Current step:** Step 0 docs complete — saved `plan-d1.md`; updated `PROGRESS.md`, `plan.md`, registry, product/user/DB docs for Course/Section/TA ownership and cancelled co-TA scope; next: commit docs, then Step 1 preflight/snapshot before the migration
- **Blockers:** Local pgTAP cannot run (Docker/Podman not installed) and repo GitHub Actions workflow `CI` is `disabled_manually`, so the 56 W0-A pgTAP assertions remain unexecuted. Cloud project has no physical backups/PITR (`backups list` empty) and local `db dump` needs Docker; fresh schema snapshot/rollback SQL is mandatory before the destructive Course rename migration. The approved Course rename needs a short maintenance window (old app code breaks immediately on table/RPC renames).

## 15-day schedule tracker

| Day | Date (2027) | Owner | Work package | Status | Handoff / notes |
|---|---|---|---|---|---|
| 1 | Fri Jan 1 | Hassan | W0-A Admin membership/role actions + D1 Course model/rename extension | W0-A deployed; D1 extension docs in progress | W0-A: PR #37 merged (`63469bb`), cloud migration applied/verified, Render healthy, owner QA pending. D1 extension: `plan-d1.md` saved, docs updates in progress; implementation not started. pgTAP unexecuted (no local Docker; repo Actions workflow disabled) |
| 2 | Sat Jan 2 | Zohaib | W0-B Terms + read-only Course Staff | Not started | Co-TA add/remove scope cancelled; see `plan-d1.md` |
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

## Current package detail — D1 extension: Course/Section single-owner model + rename

### Step checklist

- [x] Setup: branched `feat/course-section-model`; saved approved plan in `plan-d1.md`
- [x] Step 0 docs: updated `PROGRESS.md`, `plan.md`, `docs/SYMBOL_REGISTRY.md`, `docs/DECISIONS.md` (ADR-014), `docs/01-product/modules/{core-academics,projects}.md`, DB/backend/frontend docs notes, `README.md`, `USER_GUIDE_{TA,STUDENT,ADMIN}.md`, `plad-d1.md` historical note; marked old `offering_staff.section_id` plan superseded
- [ ] Step 1: Preflight queries (zero/multiple eligible owner rows, duplicate course codes, orphan `offering_id` refs, page-type strings) + fresh cloud snapshot/rollback
- [ ] Step 2: Migration — rename old catalog `courses` -> `course_catalog`; `course_offerings` -> `courses`; add/backfill `owner_profile_id`; drop `offering_staff`; rename child columns to `course_id`; rename permissions/RPCs/params/payloads/page types; recreate affected functions/RLS with owner helpers; add audited admin `reassign_course_owner`
- [ ] Step 3: Update `supabase/seed.sql` (owner Course + Sections, TA + Student fixtures) and generated `database.types.ts`
- [ ] Step 4: Rename routes `/app/offerings` -> `/app/courses` + redirects; TS/actions/contracts/messages; direct New Course form (TA/Teacher only, owner auto-staff); owner-only Section creation; read-only Course Staff panel; remove catalog/co-TA UI
- [ ] Step 5: Dual-role union fixes (`/app`, `/app/courses`, marks, bookings, projects) + active-role self-read path for UI capabilities
- [ ] Step 6: API/import/export owner checks; update pgTAP, vitest, Playwright tests and registry/traceability
- [ ] Step 7: Targeted verification, PR/merge, cloud migration + Render deploy in coordinated window, production smoke after snapshot

### Files touched (current package)

- Docs (Step 0): `plan-d1.md` (new), `PROGRESS.md`, `plan.md`, `plad-d1.md` (historical note), `README.md`, `USER_GUIDE_{TA,STUDENT,ADMIN}.md`, `docs/SYMBOL_REGISTRY.md`, `docs/DECISIONS.md` (ADR-014), `docs/00-INDEX.md`, `docs/TRACEABILITY.md`, `docs/01-product/modules/{core-academics,projects}.md`, `docs/03-database/{migration-plan.md,schema/core-academics.sql,schema/evaluation-booking.sql,schema/projects.sql,rls/core-academics.sql,functions/core-academics.sql}`, `docs/04-backend/{api-contracts.md,analytics-and-revenue-engine.md}`, `docs/05-frontend/route-map.md`, `docs/08-delivery/student-visibility-and-deletes-plan-2026-10-23.md` (superseded note)
- Pending: new `supabase/migrations/*` Course model migration, `supabase/seed.sql`, `supabase/tests/*`, `src/lib/supabase/database.types.ts`, `src/app/(app)/app/courses/**` (renamed from `offerings/**`), `src/features/{academics,marks,booking,projects,admin}/**`, `src/app/api/**`, `messages/en.json`, tests

### Commands / gates run (current package)

- `git checkout -b feat/course-section-model` (from clean `main` at `7037487`).
- Created `plan-d1.md`; updated docs; `git diff --check` clean.

### Blockers (current package)

- Local pgTAP unavailable; fresh cloud snapshot/rollback required before destructive rename migration; short maintenance window needed for schema + app deploy.

---

## Previous package detail — D1 / W0-A (deployed; owner QA pending)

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
- [x] Step 6c: Pushed branch → opened PR #37 → merged to `main` (`63469bb`) → Render auto-redeploy detected after ~106s → `/api/health` 200 (PR checks: Netlify preview passed; GitHub Actions `CI` workflow is disabled manually, so no pgTAP CI run)
- [ ] Step 6d: Owner production smoke test (pending)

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
- `d597ed1` docs: record W0-A cloud migration reconciliation
- PR #37 merged as `63469bb` (Render auto-deployed)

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
- `git push -u origin feat/w0-a-admin-actions`; `gh pr create` → PR #37; `gh pr checks 37` → only Netlify preview checks ran (`gh workflow list` → `CI disabled_manually`, so pgTAP CI did not run); `gh pr merge 37 --merge` → `63469bb`; Render redeploy detected via changed production `/_next/static/*` assets after ~106s; post-deploy `/api/health` → `200 {"status":"ok"}`.

## Blockers / open questions (global)

- Local pgTAP run requires Docker (not installed); repo GitHub Actions workflow `CI` is `disabled_manually`, so the new 56-assertion pgTAP file remains unexecuted. Production manual smoke is the current verification.
- Cloud physical backups/PITR are unavailable on the current plan; schema snapshot + explicit rollback SQL captured locally before the additive push.

## Day-by-day handoff log

### D1 — Fri Jan 1 — W0-A + D1 Course model extension (Hassan) — In progress

- **Done:** W0-A: branch + tracker set up; registry delta added (`membership.status.changed`, 3 private/public RPCs, errors, TS symbols); migration added with 3 audited RPCs, public wrappers and grants; contracts/actions/loaders/views/i18n added; Vitest contracts 24 passed + eslint/tsc checked; 56-assertion pgTAP file authored; remote history repaired for 17 migrations, pre-push snapshot/rollback saved, W0-A migration applied to cloud and verified; PR #37 merged (`63469bb`) and Render redeployed (health 200). D1 extension: user approved new Course/Section single-owner TA model + full Offering -> Course rename; `plan-d1.md` saved; branch `feat/course-section-model` created; doc updates in progress.
- **Next:** Finish Step 0 docs updates and commit; then preflight/snapshot, migration, app rename/dual-role fixes, tests. Owner production smoke test for W0-A still pending (signup approve/suspend/reactivate, role assign/revoke/duplicate error, audit rows).
- **Blockers:** Local pgTAP execution blocked (Docker/Podman absent); GitHub Actions `CI` workflow disabled manually, so no CI pgTAP run. Physical cloud backups/PITR unavailable; W0-A additive migration applied with local schema snapshot/rollback SQL; D1 extension destructive rename needs fresh snapshot/rollback + maintenance window.

## Overall handoff note

- **Done:** Full 15-day tracker live; W0-A Steps 0–6c complete and committed; cloud migration `20270101000000` applied/verified; PR #37 merged (`63469bb`); Render redeployed and health 200. D1 extension approved plan saved in `plan-d1.md`; branch `feat/course-section-model`; docs updates in progress.
- **Next:** Finish and commit Step 0 docs updates (registry, plan, guides/module docs) before starting the Course model migration/app rename; owner production smoke test for W0-A still pending.
- **Blockers:** Local pgTAP and CI pgTAP not runnable (no Docker locally; Actions workflow disabled manually); no physical cloud backups available (snapshot + rollback saved; fresh snapshot required before destructive Course rename migration).
