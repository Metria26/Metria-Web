# D1 Extension - Course/Section Model, Single TA Owner, and Offering -> Course Rename

> Status: Approved; documentation updates in progress, implementation not started.
> Branch: `feat/course-section-model`
> Tracker: `PROGRESS.md`
> Related plans: `plan.md` (15-day plan), `plad-d1.md` (historical W0-A D1 plan)
> Date: 2027-01-01

## 1. Goal

Replace the two-level catalog `courses` + term `course_offerings` model and the
many-to-many `offering_staff` model with a single term-scoped **Course** that
has exactly one TA/Teacher owner. The course owner creates and manages one or
more **Sections**. A TA is staff for every section they create under their own
Course, and nobody else can create Sections under someone else's Course.

The old Course Staff/catalog surface is hidden from the product flow. Rename
Offering -> Course across the database, RPCs, permissions, routes, UI,
messages, payloads, docs, and tests, and make TA + Student dual roles work
additively everywhere.

## 2. Locked decisions

1. **Course = old term offering.** A Course belongs to one university, one
   term, one department (optional), and one owner TA/Teacher. Sections belong
   to exactly one Course.
2. **One owner per Course.** No offering-wide staff, no co-TA/co-teacher, no
   `offering_staff` table, and no `offering_staff.section_id` column.
3. **Teacher parity for this feature.** Only active TA and Teacher role
   holders can own Courses and create Sections. Teacher-only permissions that
   are unrelated to Course ownership stay unchanged.
4. **Course first, then Sections.** A Course can exist with zero Sections. The
   owner creates Sections after creating the Course; the owner is implicitly
   the staff TA for every Section under that Course.
5. **Only the owner creates Sections.** Another TA/Teacher, even one with
   `academic.manage_course`, cannot add, edit, or delete Sections in a Course
   they do not own. Platform admins retain break-glass RLS access.
6. **Platform-admin override.** Platform admins can manage any Course and
   reassign ownership through an audited RPC:
   `reassign_course_owner(p_course_id uuid, p_profile_id uuid)`. Target must
   be an active member with an active TA/Teacher role. Deletion via the
   platform-admin path remains allowed.
7. **No catalog in the product flow.** Users create a Course directly (code,
   title, description, department, term), and become its owner automatically.
   The old catalog table is retained only as `public.course_catalog`
   (legacy/archive, no live app writes or reads). New `public.courses` stores
   metadata directly and is not coupled to `course_catalog`.
8. **Course Staff screen is read-only.** It shows the single owner TA plus the
   Course's Sections. It does not add, remove, or reassign staff. Ownership
   changes happen only through the platform-admin audited RPC.
9. **Full rename, including the database.** Rename tables, columns, functions,
   RPC parameters, payload keys, permissions, routes, TS symbols, labels,
   messages, docs, and tests. Old browser routes redirect to the new routes.
10. **Dual-role users see the union.** A TA in Course A and Student in Course B
    sees and can use both flows. No mutually exclusive staff/student branches.
11. **Global role capability + single Course owner scope.** Roles remain global
    capability assignments (`student`, `ta`, `teacher`, platform admin).
    Authorization for staff actions requires both ownership of the Course and
    the relevant permission; platform admins bypass RLS as before.
12. **W0-B scope changes.** W0-B still owns Terms management (admin Terms UI +
    list/create/edit/publication). Its former co-TA add/remove work is
    cancelled and replaced by the read-only Course Staff display.

## 3. Domain and rename map

### 3.1 Tables

| Old | New | Notes |
| --- | --- | --- |
| `public.courses` (catalog) | `public.course_catalog` | Legacy/archive only. Drop live catalog RLS/functions/UI usage; lock to platform-admin/service-role reads. |
| `public.course_offerings` | `public.courses` | Term-scoped Course. Copy title/description/department from old catalog (fallback to existing offering fields where present). |
| `public.offering_staff` | dropped | Backfill owner first, then drop table and all dependent policies/functions. |

New `public.courses` core columns:
`id`, `university_id`, `term_id`, `department_id` (nullable), `owner_profile_id`
(NOT NULL after backfill), `code` (from old offering `offering_code`, fallback
to catalog code), `title`, `description`, `created_by`, `created_at`,
`updated_at`. Keep any existing offering-level columns that still apply (for
example publication state if present) after inspecting the live definition.
Preflight duplicate `(university_id, term_id, code)` before adding a unique
index; resolve duplicates manually in cloud or via documented fallback.

### 3.2 Columns

- `sections.offering_id` -> `sections.course_id`
- `assessments.offering_id` -> `assessments.course_id`
- `evaluation_periods.offering_id` -> `evaluation_periods.course_id`
- `project_dashboards.offering_id` -> `project_dashboards.course_id`
- Audit/analytics: rename `page_visits_raw.offering_id` and related rollups to
  `course_id`; if the current table already has a catalog `course_id`, first
  preserve/rename the catalog reference (for example `catalog_course_id`) or
  drop it if unused. Update `page_visits_daily`/allocation snapshots and
  `record_visit` payload keys consistently.
- Ads/features: page type/permission strings `'offering'` -> `'course'` in
  seed data, ad config/version rows, TS page-type allowlists, and tests.

### 3.3 Permissions

- `academic.manage_offering` -> `academic.manage_course`
- `academic.view_offering_analytics` -> `academic.view_course_analytics`
- Update permission rows in place and update all role grants, RLS policies,
  RPC checks, seeds, TS constants, action guards, and tests. Update
  descriptions on any permission whose text mentions offerings.

### 3.4 Functions and RPCs

- `is_offering_staff` -> owner-based:
  - `private.is_course_owner(p_course_id uuid)` - caller is the Course owner in
    an active university membership (plus platform-admin bypass where used).
  - `private.is_course_staff(p_course_id uuid)` - Course owner plus active
    TA/Teacher teaching capability (`academic.manage_course`); replaces every
    former `is_offering_staff` check so revoked/unrelated roles do not inherit
    staff access.
  - `private.is_section_staff(p_section_id uuid)` - resolves the Section's
    Course and delegates to `is_course_staff`.
- `offering_marksheet` -> `course_marksheet`
- `offering_analytics` -> `course_analytics`
- `delete_course_offering` -> `delete_course`
- Rename all `p_offering_id` / `offering_id` RPC parameters and JSON payload
  keys to `p_course_id` / `course_id` across:
  announcements, analytics, marks/imports, bookings/periods/evaluators/exports,
  projects/groups/links, and `student_dashboard`.
- Rename helper/policy/function names referencing offerings and recreate every
  PL/pgSQL body that reads renamed columns/tables. Applied migrations stay
  untouched; one new migration owns the rename.
- Add `reassign_course_owner(p_course_id uuid, p_profile_id uuid)` wrapper and
  private implementation: platform-admin only, validates same-university
  active membership + active TA/Teacher role, updates only
  `courses.owner_profile_id`, writes an `audit_log` row, and returns the
  updated owner. Add a registry delta for the RPC and audit event
  (`course.owner.reassigned`, final symbol names confirmed in registry).

### 3.5 Routes, UI, contracts

- `/app/offerings` -> `/app/courses`
- `/app/offerings/new` -> `/app/courses/new`
- `/app/offerings/[offeringId]` -> `/app/courses/[courseId]`
- Redirect the old routes permanently to the corresponding new routes.
- Rename Offering page labels/headings/empty states/forms and the `Offerings`
  i18n namespace to Course/Courses; update all message keys and tests.
- `/app/courses/new`: single direct Course form (code, title, description,
  department, term). No catalog picker and no separate "open as offering"
  step. On create: caller becomes `owner_profile_id` and staff automatically.
  Show the New Course entry to TA/Teacher users (including dual-role users);
  never expose it to students, and enforce server-side.
- Course detail page: owner sees Sections, assessments, students, marks,
  announcements, analytics, etc. Section creation is owner-only in both UI
  and RLS; the owner does not need manual staff attachment.
- Course Staff panel: read-only owner TA card + Sections list. No add/remove
  controls.
- Update all TS types/contracts/actions/API responses: `offeringId` ->
  `courseId`, remove old `offeringCode` duplication, use Course fields
  consistently (`courseId`, `courseCode`, `courseTitle`, `sectionId`,
  `sectionCode`). Regenerate/update `src/lib/supabase/database.types.ts`.
- Replace old `offering_staff`/role fallback code: derive UI capabilities from
  active roles plus Course ownership, not from staff rows.

## 4. Authorization matrix

| Action | Student | Course owner TA/Teacher | Other TA/Teacher | Platform admin |
| --- | --- | --- | --- | --- |
| Read active Courses in own university | Yes | Yes | Yes | Yes |
| Create Course | No | Yes (with `academic.manage_course`) | Yes | Yes / bypass |
| Update Course details / delete Course | No | Yes, own Course + permission | No | Yes / bypass |
| Create/edit/delete Section | No | Yes, own Course + permission | No | Yes / bypass |
| Enroll/add students, assessments, announcements, marks/imports | No | Yes, own Course + relevant permission | No | Yes / bypass |
| View staff analytics/marksheet | No | Yes, own Course + `academic.view_course_analytics` / `marks.view` | No | Yes / bypass |
| Create/manage booking periods/evaluators/exports/staff move | No | Yes, own Course + relevant booking permission | No | Yes / bypass |
| Create/view/review project dashboards and groups/links | No | Yes, own Course (plus existing permissions) | No | Yes / bypass |
| Reassign Course owner | No | No | No | Yes, audited RPC |
| Student enrollment/marks/bookings/project views | Own enrolled Sections only | N/A | N/A | Read via admin paths |

Rules:
- Platform-admin bypass remains in every policy/helper where it exists today.
- Owner-only writes include `courses` creation (`owner_profile_id =
  auth.uid()`), Section creation, and all child resources. Other TA/Teacher
  accounts must get zero rows/rejected writes.
- Protect `courses.owner_profile_id` from direct UPDATE by anyone except the
  platform-admin path (trigger or RPC-only update); owner updates may change
  details but not ownership.
- Student self-read/enrollment policies stay additive so dual-role users keep
  their student views.
- `offering_staff` permission policies are removed with the table.
- Marks staff policies must require owner + teaching capability + marks
  permission, not just ownership.
- Owner reassignment keeps the Course's Sections/child resources intact and
  transfers access to the new owner atomically.

## 5. Dual-role (TA + Student) fixes

1. `/app`: return union of owned Courses and enrolled Courses (deduplicated),
   with separate owner/student role markers; no either/or query.
2. `/app/courses`: show owned Courses as owner rows and enrolled Courses as
   student rows; a dual-role user sees both.
3. Projects: remove exclusive staff/student branches in
   `/app/projects/layout.tsx` and `/app/projects/page.tsx`; show staff hub for
   owned Courses and student project flow for enrolled Courses simultaneously.
4. Marks: keep owner marksheet/results list and student marks view both
   available; all scores imported/managed by the owner (no co-TA filter).
5. Bookings: owner period management/exports and student booking flow both
   available; staff overview is scoped to owned Courses, student booking scope
   to enrolled Sections; sign-in redirect must use union, not staff-only.
6. Any gate based on a single `role` or `offering_staff` row becomes
   capability + ownership for staff features, plus independent student
   enrollment checks for student features.
7. Authentication/RLS self-read path for active roles/assignments so non-admin
   users can compute UI capability flags.

## 6. Migration and rollout plan

### 6.1 Preflight (before destructive changes)

- Capture a fresh cloud snapshot/rollback SQL under `%TEMP%\opencode`; cloud has
  no physical backups/PITR.
- Preflight queries:
  - Courses with zero or multiple eligible TA/Teacher staff rows (owner
    resolution would be ambiguous).
  - Duplicate `(university_id, term_id, offering_code)` values.
  - Null/missing catalog rows or missing title/description/department mappings.
  - Orphan/soft-check rows in all tables with `offering_id` columns.
  - Existing references to `'offering'` in ads/config/audit/page-type rows.
- Define rollback (restore snapshot + redeploy previous app commit) and a short
  maintenance window so old app code does not hit renamed tables/RPCs. Do not
  run the destructive migration before the matching app deploy is ready.

### 6.2 Migration steps (single new migration)

1. Rename old catalog `courses` -> `course_catalog` and lock it as
   legacy/archive (admin/service-role read only). Drop live catalog usage.
2. Rename `course_offerings` -> `courses`.
3. Backfill `owner_profile_id` per Course:
   - exactly one eligible active TA/Teacher staff row -> that profile;
   - otherwise if `created_by` is an eligible active TA/Teacher -> that profile;
   - otherwise fail with a clear error and require manual cleanup before apply.
4. Backfill new Course metadata (`code` from offering code/catalog code, title,
   description, department) from old catalog or existing values; validate.
5. Replace `offering_staff` policies/functions; drop `offering_staff`.
6. Rename child columns to `course_id` and update constraints/indexes/FKs
   (including project/booking/marks/audit/visits references).
7. Rename permission keys/data and page-type strings; update grants/seeds.
8. Create owner helper functions, reassign RPC, owner-protection trigger, and
   recreate all affected RLS policies/functions/views with Course semantics.
9. Add NOT NULL/unique/FK constraints after data checks.
10. Re-grant function execute privileges per existing conventions.

### 6.3 Implementation sequence

1. Update `plan-d1.md`, `PROGRESS.md`, `plan.md` (W0-B/Terms + read-only Course
   Staff), `docs/SYMBOL_REGISTRY.md`, and relevant product/user/DB docs for the
   new Course/Section ownership model. Commit docs.
2. Add preflight/rollback notes and the new migration; update `supabase/seed.sql`
   to the final schema with a TA owner Course + Sections and TA + Student
   dual-role fixtures.
3. Regenerate `src/lib/supabase/database.types.ts`; rename TS domain/action/
   feature/API files and payloads; update routes and redirects.
4. Implement direct New Course form, owner-only Section creation, read-only
   Course Staff panel, and dual-role union fixes.
5. Rename permissions/RPC calls in `src/**`, messages, contracts, tests, and
   docs; remove obsolete `offering_staff`/catalog code and messages.
6. Update pgTAP, vitest, and Playwright coverage for:
   - owner creates Course (owner auto-staff) and Sections; another TA/Teacher
     denied; platform admin override/reassign audit; student denied;
   - cross-tenant/cross-Course isolation for sections, marks, bookings,
     projects, announcements, analytics, exports/imports;
   - dual-role TA + Student dashboards/lists/projects/marks/bookings;
   - rename smoke tests for routes, RPC payload keys, and absence of old
     `offering_staff`/old permission keys.
7. Run targeted verification (lint/typecheck for changed files, unit tests,
   pgTAP if environment available), then cloud migration + Render deploy in a
   coordinated window; smoke-test production with owner QA accounts.

## 7. Relevant files (initial inventory)

- Planning/tracking: `plan-d1.md`, `PROGRESS.md`, `plan.md`, `plad-d1.md`
  (historical W0-A plan), `docs/SYMBOL_REGISTRY.md`, `docs/TRACEABILITY.md`.
- DB:
  - `supabase/migrations/20261014140937_s_foundation_auth.sql` (roles)
  - `supabase/migrations/20261015141145_a_core_academics.sql` (catalog,
    offerings, staff, core RLS/helpers)
  - `supabase/migrations/20261015190000_a_marks_import.sql`
  - `supabase/migrations/20261016120000_a_announcements_dashboard.sql`
  - `supabase/migrations/20261016180000_a_evaluation_booking.sql`
  - booking follow-ups (`20261108...`, `20261110...`, `20261125...`,
    `20261127...`, `20261201...`, `20261204...`)
  - projects (`20261111...`, `20261113...`, `20261203...`)
  - visibility/delete RPCs (`20261024100000_...`)
  - monetization/visits/ads migrations (audit `offering_id`/page type)
  - `20270101000000_s_admin_membership_roles.sql` (W0-A applied)
  - `supabase/seed.sql`, `supabase/tests/admin-management.rls.test.sql`
- App:
  - `src/app/(app)/app/page.tsx`,
    `src/app/(app)/app/offerings/**` (rename to `courses/**`),
    `src/features/academics/**` (`actions.ts`, analytics/contracts)
  - `src/app/(app)/app/marks/**`, `src/features/marks/**`
  - `src/app/(app)/app/bookings/**`, `src/features/booking/**`
  - `src/app/(app)/app/projects/**`, `src/features/projects/**`
  - `src/features/admin/management/**` (roles; no co-TA UI)
  - API routes under `src/app/api/**` (imports, exports, visits)
  - `src/components/shell/nav-items.ts`,
    `src/lib/supabase/database.types.ts`, `messages/en.json`
- Docs to revise: `README.md`, `USER_GUIDE_TA.md`,
  `USER_GUIDE_STUDENT.md`, `USER_GUIDE_ADMIN.md`,
  `docs/01-product/modules/core-academics.md` (and neighboring modules),
  `docs/03-database/{schema,rls,functions}/**`,
  `docs/05-frontend/route-map.md`, and other current-state docs mentioning
  offerings, catalog flow, or co-TA staff. Mark
  `docs/08-delivery/student-visibility-and-deletes-plan-2026-10-23.md`'s
  `offering_staff.section_id` proposal as superseded.

## 8. Done criteria

- Database has single-owner `courses` and no `offering_staff`; all affected
  columns/functions/policies/permissions/payloads use Course naming; legacy
  `course_catalog` is retained but unused.
- Owner TA creates a Course directly (auto-staff), creates/manages Sections;
  another TA/Teacher is denied everywhere; platform-admin reassign works with
  audit; deletion works for owner and platform admin.
- Course Staff UI is read-only (owner + Sections).
- Dual-role TA + Student sees and can operate both flows across dashboard,
  Courses, marks, bookings, and projects.
- No remaining live app references to `/app/offerings`, `offering_staff`,
  `offering_id` payloads, old RPC names, or old permission keys; old routes
  redirect.
- Tests, registry, docs, seed, and generated types match the final model; docs
  and plan/progress are committed before implementation commits.

## 9. Current blockers / risks

- Local Docker/Podman is unavailable, so pgTAP cannot run locally; GitHub
  Actions CI is disabled manually. W0-A's 56 pgTAP assertions remain
  unexecuted.
- Cloud project has no physical backups/PITR; a fresh snapshot/rollback is
  mandatory before the rename migration.
- Rename is broad (hundreds of SQL references and many app files); applied
  migrations must not be edited, so function/policy recreation needs careful
  review and live-schema inspection before applying.
- Existing W0-B/README/user-guide descriptions of co-TA/offering flow are stale
  and must be replaced before coding to avoid conflicting guidance.
