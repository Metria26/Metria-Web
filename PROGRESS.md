# PROGRESS — W0-A Admin Membership Activation + Role Assignment

> Plan: `plad-d1.md` · Branch: `feat/w0-a-admin-actions` · Started: 2027-01-01
> Maintain this file throughout: update status, checklist, files touched, commands/tests run, blockers and next step after every step.

## Current status

- **Current step:** Step 1 — Registry delta (`docs/SYMBOL_REGISTRY.md`)
- **Overall:** 0/6 implementation steps complete (setup done)
- **Blockers:** none

## Step checklist

- [x] Setup: created branch `feat/w0-a-admin-actions`, saved plan `plad-d1.md`, created `PROGRESS.md`, added progress-tracking rule to root `AGENTS.md`
- [ ] Step 0: Sync with `origin/main` and confirm pre-flight assumptions
- [ ] Step 1: Registry delta in `docs/SYMBOL_REGISTRY.md` (commit)
- [ ] Step 2: Additive migration `20270101000000_s_admin_membership_roles.sql` with 3 audited RPCs + wrappers/grants (commit)
- [ ] Step 3: `contracts.ts`, `actions.ts`, `data.ts` loaders (commit)
- [ ] Step 4: Membership and roles UI + pages + `messages/en.json` (commit)
- [ ] Step 5: Minimal tests — pgTAP `admin-management.rls.test.sql`, vitest `contracts.test.ts`, targeted eslint + tsc (commit)
- [ ] Step 6: Docs (`README.md`, `plan.md` tracker), PR/CI, cloud migration, merge/deploy, production smoke

## Files touched

_None yet (setup only)._

## Commands / gates run

- Setup: branch created from `hassan-dev` at `2e3c87d`; no tests run yet.

## Blockers / open questions

- Cloud migration push is owner-gated (backup + `supabase migration list --linked` reconciliation must be green before `db push --linked`).
- Local pgTAP run requires starting local Supabase; if it cannot start within ~10 min, report not-run and rely on owner/CI.

## Handoff note

- **Done:** D1 plan saved, branch + progress tracker set up.
- **Next:** Step 1 registry delta, then Step 2 migration.
- **Blockers:** none yet.
