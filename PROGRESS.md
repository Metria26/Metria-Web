# PROGRESS — Metria 15-Day Pre-Semester Sprint (Jan 1–15, 2027)

> Tracks the **whole 15-day plan** in `plan.md`: every day/work package (D1–D15, all Ws) plus step-level detail for the current active W/D.
> Update after every completed step and at each day handoff: schedule status, current step/status, checklist, files touched, commits/commands/tests run, blockers, next step.
> Keep the `Done / Next / Blockers` handoff note current and mirror day status in `plan.md` §13.

## Current focus

- **Active day / package:** D1 (Fri Jan 1) — **W0-A** Admin membership activation + role assignment actions (Hassan, 1.0 VD)
- **Detailed plan:** `plad-d1.md`
- **Branch:** `feat/w0-a-admin-actions`
- **Current step:** Step 6d — W0-A merged to `main` (PR #37, merge `63469bb`), cloud migration applied, Render redeploy detected and `/api/health` 200; awaiting owner production smoke test
- **Blockers:** Local pgTAP cannot run (Docker/Podman not installed) and repo GitHub Actions workflow `CI` is `disabled_manually`, so the 56 pgTAP assertions are still unexecuted; production manual QA is the remaining verification. Cloud project has no physical backups/PITR (`backups list` empty) and local `db dump` needs Docker; pre-push schema snapshot + rollback SQL saved under `%TEMP%\opencode` instead; migration is additive functions only.

## 15-day schedule tracker

| Day | Date (2027) | Owner | Work package | Status | Handoff / notes |
|---|---|---|---|---|---|
| 1 | Fri Jan 1 | Hassan | W0-A Admin membership/role actions | Deployed; owner QA pending | PR #37 merged (`63469bb`); cloud history reconciled + W0-A migration applied/verified; Render redeployed (assets changed, health 200); owner production smoke pending; pgTAP unexecuted (no local Docker; repo Actions workflow disabled) |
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

### D1 — Fri Jan 1 — W0-A (Hassan) — In progress

- **Done:** Branch + full-plan tracker set up; `AGENTS.md` rule updated; Step 0 synced with `origin/main`; Step 1 registry delta added (`membership.status.changed`, 3 private/public RPCs, errors, TS symbols); Step 2 migration added with 3 audited RPCs, public wrappers and grants; Steps 3–4 added contracts/actions/loaders, functional client views (approve/reactivate/suspend, assign/revoke/reassign), page prop, and i18n copy; Step 5 added Vitest contracts (24 passed), eslint/tsc checked, and 56-assertion pgTAP file `admin-management.rls.test.sql`; Step 6 docs updated and cloud pre-flight completed: remote history repaired for 17 functionally-verified migrations (`20261125100000`–`20261206000000`), pre-push snapshot/rollback saved, W0-A migration applied to cloud and verified; PR #37 merged (`63469bb`) and Render redeployed (health 200).
- **Next:** Owner production smoke test (pending signup approve/suspend/reactivate, role assign/revoke/duplicate error, audit rows). pgTAP remains unexecuted until Docker or GitHub Actions is enabled.
- **Blockers:** Local pgTAP execution blocked (Docker/Podman absent); GitHub Actions `CI` workflow disabled manually, so no CI pgTAP run. Physical cloud backups/PITR unavailable; additive-only migration applied with local schema snapshot/rollback SQL.

## Overall handoff note

- **Done:** Full 15-day tracker live; W0-A Steps 0–6c complete and committed; cloud migration `20270101000000` applied/verified; PR #37 merged (`63469bb`); Render redeployed and health 200; docs updated.
- **Next:** Owner production smoke test on `https://metria-web.onrender.com` (admin memberships/roles actions + audit rows).
- **Blockers:** Local pgTAP and CI pgTAP not runnable (no Docker locally; Actions workflow disabled manually); no physical cloud backups available (snapshot + rollback saved).
