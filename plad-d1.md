# W0-A Implementation Plan — Admin Membership Activation + Role Assignment (D1, Hassan, 1 VD)

> Execution plan for the D1 work package in `plan.md`. Branch: `feat/w0-a-admin-actions`.
> Tracker: `PROGRESS.md` (must be maintained throughout).
> Historical note (2027-01-01): W0-A is deployed; the subsequent approved D1 extension (Course/Section single-owner model, full Offering -> Course rename, W0-B revised to Terms + read-only Course Staff) lives in `plan-d1.md`.

## 0. Decisions locked

- **Backend style:** audited `SECURITY DEFINER` RPCs in `private` + thin `public` wrappers (D-k), one additive migration (`s_` lane). Mutation + `audit_log` (+ `role_assignment_history`) are atomic in one transaction.
- **Gate:** `private.is_platform_admin()`. Do **not** check `platform.manage_roles` via `has_permission` — it is unmapped to roles and would always deny.
- **Tenant:** resolved inside SQL from the caller's `profiles.university_id`; never trust client-supplied tenant IDs. Cross-tenant targets return `not_found`.
- **Role allowlist:** `student`, `ta`, `teacher` only; enforced in Zod and SQL.
- **UI:** keep existing `/admin/memberships` and `/admin/roles` pages, convert views to client forms with `useActionState` (same pattern as `/admin/ads`). Remove the inert "View Details" button.
- **Testing (minimal essential per owner request):** new pgTAP file run targeted + tiny vitest for Zod/error map + targeted eslint/tsc. **No Playwright, no local build** — PR CI is the build gate; owner validates production manually.
- **Fallback if cloud migration push is blocked:** replace Step 2/3 RPC calls with direct platform-admin table writes + audit/history inserts (ads-admin pattern); everything else stays unchanged.

---

## 1. Files

| Action | Path |
|---|---|
| Edit | `docs/SYMBOL_REGISTRY.md` (delta first, before code) |
| New | `supabase/migrations/20270101000000_s_admin_membership_roles.sql` |
| New | `supabase/tests/admin-management.rls.test.sql` |
| New | `src/features/admin/management/contracts.ts` |
| New | `src/features/admin/management/contracts.test.ts` |
| New | `src/features/admin/management/actions.ts` |
| Edit | `src/features/admin/management/data.ts` |
| Edit | `src/features/admin/management/ui/memberships-admin-view.tsx` |
| Edit | `src/features/admin/management/ui/roles-admin-view.tsx` |
| Edit | `src/app/(admin)/admin/memberships/page.tsx` (pass `currentProfileId`) |
| Edit | `messages/en.json` (`AdminMemberships`, `AdminRoles`) |
| Edit | `README.md` phase log, `plan.md` tracker row 1 (end of day) |

---

## 2. Step-by-step execution

### Step 0 — Sync (10 min)

```powershell
git fetch origin
git status
git branch --show-current   # feat/w0-a-admin-actions
git merge --ff-only origin/main
```

Pre-flight assumption (owner): cloud backup + `supabase migration list --linked` reconciled per `plan.md` §4/§4.1. Do not push a migration if cloud history shows drift.

### Step 1 — Registry delta first (20 min)

Edit `docs/SYMBOL_REGISTRY.md` (before code, per repo rule):

1. In **Event names → Audit**, add `membership.status.changed` (2027-01-01 delta).
2. In **Functions** private list and **Registry deltas**, add a new subsection `### 2027-01-01 - W0-A Admin membership activation + role assignment`:
   - Private RPCs (`private`, SECURITY DEFINER, empty `search_path`, public wrappers same name per D-k, `authenticated` only):
     - `set_membership_status(p_membership_id uuid, p_status text)` — platform admin only; tenant-scoped; transitions `pending|suspended -> active`, `active -> suspended`; rejects invalid transitions (`invalid_transition`) and self-suspension (`cannot_suspend_self`); writes `membership.status.changed` audit row.
     - `assign_role(p_profile_id uuid, p_role_name text)` — platform admin only; allowlist `student|ta|teacher`; rejects duplicate active (`already_assigned`); writes `role_assignment_history` + `role.assignment.changed` audit row.
     - `revoke_role(p_assignment_id uuid)` — platform admin only; sets `revoked_at`; rejects already-revoked (`not_active`); writes history + audit.
   - New audit event: `membership.status.changed`.
   - New stable errors: `already_assigned`, `cannot_suspend_self`, `invalid_transition`, `not_active` (+ existing `unauthenticated`, `forbidden`, `not_found`, `invalid_input`).

Commit: `docs(registry): add admin membership/role RPCs and membership audit event`

### Step 2 — Migration (60–75 min)

File: `supabase/migrations/20270101000000_s_admin_membership_roles.sql`

Header must include: lane `s`, purpose, registry delta reference, **expand/contract** (additive functions only, no table changes), **rollback** (revoke + drop public wrappers then private functions; UI revert is independent, no data rollback).

Implement 3 functions (bare `RAISE EXCEPTION '<code>'` → SQLSTATE `P0001`, messages pass through PostgREST verbatim like booking RPCs). Common prologue in each:

```sql
IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
IF NOT private.is_platform_admin() THEN RAISE EXCEPTION 'forbidden'; END IF;
SELECT p.id, p.university_id INTO v_actor, v_uni
FROM public.profiles p
WHERE p.auth_user_id = auth.uid() AND p.deleted_at IS NULL;
IF v_actor IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
```

**`private.set_membership_status(p_membership_id uuid, p_status text) RETURNS uuid`**
- `IF p_status IS NULL OR p_status NOT IN ('active','suspended') THEN RAISE EXCEPTION 'invalid_input'; END IF;`
- `SELECT m.* INTO v_m FROM public.university_memberships m WHERE m.id = p_membership_id AND m.university_id = v_uni FOR UPDATE;`
- Not found → `not_found`.
- Self guard: `IF v_m.profile_id = v_actor AND p_status = 'suspended' THEN RAISE EXCEPTION 'cannot_suspend_self'; END IF;`
- State machine: target `active` requires `v_m.status IN ('pending','suspended')`; target `suspended` requires `v_m.status = 'active'`; else `invalid_transition`.
- `UPDATE public.university_memberships SET status = p_status WHERE id = v_m.id;`
- Insert `audit_log`: `university_id=v_m.university_id`, `created_by=v_actor`, `actor_id=v_actor`, `event_type='membership.status.changed'`, `target_type='university_membership'`, `target_id=v_m.id`, `payload=jsonb_build_object('profile_id', v_m.profile_id, 'from', v_m.status, 'to', p_status)`.
- Return `v_m.id`.

**`private.assign_role(p_profile_id uuid, p_role_name text) RETURNS uuid`**
- `IF p_role_name IS NULL OR p_role_name NOT IN ('student','ta','teacher') THEN RAISE EXCEPTION 'invalid_input'; END IF;`
- Resolve `v_role_id` from `public.roles` where `university_id=v_uni AND name=p_role_name`; missing → `invalid_input`.
- Lock `public.profiles` row `WHERE id=p_profile_id AND university_id=v_uni AND deleted_at IS NULL FOR UPDATE`; not found → `not_found`.
- Duplicate active check on `role_assignments (university_id, profile_id, role_id, revoked_at IS NULL)` → `already_assigned`.
- Insert `role_assignments (university_id, created_by, profile_id, role_id, assigned_by)` values `(v_uni, v_actor, p_profile_id, v_role_id, v_actor)` returning id.
- Insert `role_assignment_history (university_id, created_by, role_assignment_id, action, actor_id, before_state, after_state)` = `(v_uni, v_actor, v_id, 'assigned', v_actor, NULL, p_role_name)`.
- Insert `audit_log`: event `role.assignment.changed`, `target_type='role_assignment'`, `target_id=v_id`, payload `jsonb_build_object('action','assigned','profile_id',p_profile_id,'role',p_role_name)`.
- Return `v_id`.

**`private.revoke_role(p_assignment_id uuid) RETURNS uuid`**
- Lock `role_assignments` row `WHERE id=p_assignment_id AND university_id=v_uni FOR UPDATE`; missing → `not_found`.
- `v_ra.revoked_at IS NOT NULL` → `not_active`.
- Resolve `v_role_name` from `roles` (same tenant).
- `UPDATE public.role_assignments SET revoked_at = now() WHERE id = v_ra.id;`
- Insert history: `action='revoked'`, `before_state=v_role_name`, `after_state=NULL`.
- Insert audit `role.assignment.changed`, payload `{'action':'revoked','profile_id':v_ra.profile_id,'role':v_role_name}`.
- Return `v_ra.id`.

**Grants/wrappers** (mirror `book_slot` pattern):

```sql
REVOKE ALL ON FUNCTION private.set_membership_status(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.set_membership_status(uuid,text) TO authenticated;
-- same for private.assign_role(uuid,text), private.revoke_role(uuid)

CREATE OR REPLACE FUNCTION public.set_membership_status(p_membership_id uuid, p_status text) RETURNS uuid
LANGUAGE sql SET search_path = '' AS $$ SELECT private.set_membership_status(p_membership_id, p_status) $$;
-- same thin invoker wrappers for assign_role / revoke_role

GRANT EXECUTE ON FUNCTION public.set_membership_status(uuid,text) TO authenticated;
-- ...
REVOKE ALL ON FUNCTION public.set_membership_status(uuid,text) FROM PUBLIC, anon;
```

Commit: `feat(db): add audited admin membership and role RPCs`

### Step 3 — TS contracts + actions + loaders (45–60 min)

**`contracts.ts`**

```ts
export const ROLE_NAMES = ["student", "ta", "teacher"] as const;

export const membershipStatusSchema = z.object({
  membershipId: z.string().uuid(),
  status: z.enum(["active", "suspended"]),
});
export const assignRoleSchema = z.object({
  profileId: z.string().uuid(),
  roleName: z.enum(ROLE_NAMES),
});
export const revokeRoleSchema = z.object({ assignmentId: z.string().uuid() });

export type ActionResult = { ok: true } | { ok: false; error: AdminErrorKey };
export type AdminErrorKey = "notAuthorized" | "invalidInput" | "notFound" | "alreadyAssigned"
  | "invalidTransition" | "cannotSuspendSelf" | "notActive" | "serviceUnavailable" | "generic";

export function mapAdminRpcError(message: string | null | undefined): AdminErrorKey { ... }
```

Map exact messages: `unauthenticated|forbidden|permission denied|row-level security` → `notAuthorized`; `not_found` → `notFound`; `already_assigned` → `alreadyAssigned`; `invalid_transition` → `invalidTransition`; `cannot_suspend_self` → `cannotSuspendSelf`; `not_active` → `notActive`; `invalid_input|violates check constraint|violates not-null` → `invalidInput`; `could not find the function|schema cache` → `serviceUnavailable`; default `generic`.

**`actions.ts`** (`"use server"`): 3 exported actions `(formData: FormData) => Promise<ActionResult>`:
1. `setMembershipStatusAction`
2. `assignRoleAction`
3. `revokeRoleAction`

Each: `requireAdmin()`; FormData → `emptyToUndefined` → `schema.safeParse`; call `rpcTransport(ctx.supabase).rpc("<public fn>", { p_... })`; `!error` → `revalidatePath("/admin/memberships" | "/admin/roles")`; return `{ ok: true }` else `{ ok: false, error: mapAdminRpcError(error.message) }`. RPC writes audit — no second audit insert.

**`data.ts`**
- `MembershipRow = { membershipId, profileId, email, displayName, status, createdAt, roles }`.
- Loader: fetch memberships (`id, profile_id, status, created_at`), profiles, roles, active assignments in parallel; join in TS; skip orphan memberships; sort pending → active → suspended, then newest.
- `RolesAdminData = { assignments: RoleAssignmentRow[]; profiles: { id, email, displayName }[]; roles: { id, name }[] }`.
- `RoleAssignmentRow = { id, profileId, email, roleName, createdAt, revokedAt }`.
- Load roles filtered to allowlist, ordered student/ta/teacher; assignments newest first (active before revoked optional).
- Keep `requireAdmin()` unchanged.

Commit: `feat(admin): add admin management contracts, actions and loaders`

### Step 4 — UI + i18n (90 min)

**`memberships-admin-view.tsx`** — `"use client"`; props `{ data: MembershipRow[]; currentProfileId: string }`.
- Small local `ActionForm` using `useActionState` + server revalidation; renders `role="alert"` error (`t(\`errors.${state.error}\`)`) and `role="status"` "Saved." on success; pending disables button.
- Row: email + display name, status badge, active roles or "No roles", created date.
- Buttons by state:
  - `pending` → Approve form (`membershipId`, `status=active`), testid `approve-member-button`.
  - `suspended` → Reactivate form (`status=active`), testid `reactivate-member-button`.
  - `active` → Suspend form (`status=suspended`), testid `suspend-member-button`; hide if `profileId === currentProfileId` and show "You" badge.
- Remove inert "View Details" button. Empty state text.

**`roles-admin-view.tsx`** — `"use client"`; props `{ data: RolesAdminData }`.
- Assign form (testid `assign-role-form`): `<select name="profileId">` of tenant profiles (`Display Name — email`), `<select name="roleName">` from allowlisted roles with translated labels, submit `assign-role-submit`; error/success states.
- Assignment list: email, role badge, active/revoked label, created/revoked timestamps.
  - Active → Revoke form hidden `assignmentId`, testid `revoke-role-button`.
  - Revoked → optional "Assign again" form with hidden `profileId` + `roleName`, testid `assign-role-button` (reuses `assignRoleAction`).
- Empty state.

**Pages:** memberships page passes `currentProfileId={ctx.profileId}`; keep `connection()`, `instant = false`, metadata/noindex.

**`messages/en.json`** under both namespaces:
- Same `errors` object keys: `notAuthorized`, `invalidInput`, `notFound`, `alreadyAssigned`, `invalidTransition`, `cannotSuspendSelf`, `notActive`, `serviceUnavailable`, `generic`.
- `AdminMemberships`: `status.*`, `rolesLabel`, `noRoles`, `you`, `actions.{approve,reactivate,suspend,saving}`, `saved`, `empty`.
- `AdminRoles`: `assignTitle`, `assignHint`, `profileLabel`, `roleLabel`, `roleOptions.{student,ta,teacher}`, `actions.{assign,revoke,reassign,saving}`, `saved`, `active`, `revoked`, `empty`.

Commit: `feat(admin): wire membership and role management UI`

### Step 5 — Minimal essential tests (60–75 min)

**Vitest** `contracts.test.ts`: valid/invalid schemas, role enum rejects `admin`, error mapping for each stable code + schema-cache fallback.

```powershell
pnpm exec vitest run src/features/admin/management/contracts.test.ts
```

**pgTAP** `supabase/tests/admin-management.rls.test.sql` (superuser fixtures + `SET ROLE authenticated` + JWT claim GUCs, mirror `evaluation-booking.rls.test.sql`):
- Structural/grants: 3 wrappers exist; anon denied; authenticated granted.
- Fixtures: fast tenant admin (platform_admins row), pending member, active member, second pending, other university member/membership/role/assignment.
- Non-admin (active member): all 3 RPCs → `P0001` `forbidden`.
- Pending member sees no `current_university_ids()` before approval; after admin `set_membership_status(...,'active')`: status active, audit row `membership.status.changed` with from/to, member now resolves tenant.
- Suspend + reactivate work; active→active and pending→suspended → `invalid_transition`; invalid status → `invalid_input`; self-suspend → `cannot_suspend_self`; cross-tenant membership → `not_found`.
- Assign TA: row inserted (`assigned_by` admin), history `assigned`, audit row `role.assignment.changed`; duplicate → `already_assigned`; invalid role → `invalid_input`; cross-tenant profile → `not_found`.
- Member with TA role: `private.has_permission(fast, 'academic.manage_offering')` true; after revoke false.
- Revoke: `revoked_at` set, history `revoked`, second revoke → `not_active`; cross-tenant assignment revoke → `not_found`.
- `plan(N)` must equal exact assertion count — count before running.

Run targeted (only if local stack needed; prefer applying just the new migration if DB exists):

```powershell
pnpm exec supabase start
pnpm exec supabase migration up --local   # or: pnpm exec supabase db reset
pnpm exec supabase test db supabase/tests/admin-management.rls.test.sql
pnpm exec supabase stop
```

If local stack cannot start within ~10 min, do not fake success — mark pgTAP as not run and rely on owner/CI.

**Lint/typecheck changed surface:**

```powershell
pnpm exec eslint src/features/admin/management "src/app/(admin)/admin/memberships/page.tsx" "src/app/(admin)/admin/roles/page.tsx"
pnpm exec tsc --noEmit
```

Commit: `test(admin): cover membership/role RPC guards and contracts`

### Step 6 — Docs, merge, deploy, handoff (45–60 min)

1. Update `README.md` phase log (append one W0-A entry) and `plan.md` tracker row 1 (`Done / Next / Blockers`). Commit `docs: log W0-A admin actions`.
2. Push `feat/w0-a-admin-actions`; open PR → `main`; wait for CI (lint/typecheck/unit/build/migration lint/secret guard/pgTAP).
3. **Cloud migration before merge/deploy** (owner action, backup first):

   ```powershell
   pnpm exec supabase migration list --linked
   pnpm exec supabase db push --linked --dry-run
   pnpm exec supabase db push --linked
   ```

   If history drift appears, stop and reconcile per `plan.md` §4.2; never `--include-all` blindly.

4. Merge PR → Render auto-deploys `main`. Check `GET https://metria-web.onrender.com/api/health` → 200.
5. Owner production checks (manual):
   - New Google signup → pending; admin `/admin/memberships` → Approve; user sees `/app` content (not empty).
   - Suspend → user loses tenant access; Reactivate restores.
   - `/admin/roles`: assign TA → user can create an offering; revoke → denied; duplicate assign shows `alreadyAssigned`.
   - Self-suspend button hidden; impossible transitions show errors.
   - Audit rows exist (`membership.status.changed`, `role.assignment.changed`).

---

## 3. Timebox (7–8 h)

| Slot | Work |
|---|---|
| 0:00–0:20 | Sync, confirm pre-flight assumptions, registry delta |
| 0:20–1:35 | Migration SQL + wrappers/grants |
| 1:35–2:35 | contracts + actions + data loaders |
| 2:35–4:05 | Both views + pages + i18n |
| 4:05–5:20 | pgTAP file + vitest + targeted runs/fixes |
| 5:20–6:00 | eslint + tsc, docs/tracker, commits |
| 6:00–7:00 | PR/CI, cloud migration, merge/deploy, health check |
| 7:00–8:00 | Buffer / owner production smoke support |

## 4. Pitfalls checklist

- Do not gate on `platform.manage_roles`/`has_permission` — use `is_platform_admin()` only.
- Never accept `university_id`, `created_by`, `assigned_by`, or `actor_id` from the client.
- `p_role_name`/`p_status` must reject `NULL` explicitly (`IS NULL OR NOT IN (...)`).
- Lock target rows (`FOR UPDATE`) before transition/duplicate checks.
- Keep `target_type` values and audit payload keys exactly as in registry delta.
- `REVOKE ... FROM PUBLIC, anon` on **both** private and public functions; grant `authenticated`.
- Do not touch ads config/flags, schema tables, or existing RLS policies.
- No `db:types` needed: use `rpcTransport` (existing pattern for new RPCs). Only regenerate if local stack is already running and diff is clean.
- Keep page `connection()`, `instant = false`, noindex metadata; keep existing page/test IDs.
- Do not commit `.env*` or ops SQL; stage explicit paths and inspect `git diff --staged`.

## 5. Done when

- Pending member approved/suspended/reactivated and roles assigned/revoked from admin UI with visible success/error states.
- All guards enforced in SQL (non-admin, cross-tenant, self-suspend, invalid transitions, duplicates) and audit/history rows written atomically.
- New pgTAP + vitest pass, eslint/tsc clean, PR CI green.
- Migration applied to cloud (after backup), merged to `main`, Render healthy, docs/tracker updated.
