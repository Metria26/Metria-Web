> Purpose: Module requirements and acceptance criteria
> Audience: founders and coding agents
> Prerequisites: `docs/00-INDEX.md`, `docs/DECISIONS.md`, `docs/SYMBOL_REGISTRY.md`
> Owner lane: A
> Last verified against SYMBOL_REGISTRY version: v1 + 2027-01-01 D1 extension delta (`plan-d1.md`)

# Core Academics

Feature IDs: 2.1-2.6. Phase: P1. Owner lane: A.

## User stories
- Given an authenticated member with the assigned role, when they use a module operation, then the server and database enforce that role and the active tenant.
- Given a TA/Teacher with an active teaching role, when they create a Course for a term, then they automatically become its single owner/staff and can create one or more Sections under it; no catalog picker or co-TA step is required.
- Given a Course owned by another TA/Teacher, when a non-owner TA/Teacher attempts to create/edit/delete Sections or manage its marks, bookings, projects, or announcements, then the request is rejected.
- Given a dual-role TA + Student, when they open `/app`, Courses, marks, bookings, or projects, then they see the union of their owned Courses and enrolled student Sections.
- Given a platform admin, when they reassign a Course owner through the audited RPC, then the target must be an active same-university TA/Teacher and every Section/child resource follows the new owner.
- Given a caller from another tenant, when they guess an identifier, then they receive no row or mutation and learn nothing about the target.
- Given a retried request, when it carries an idempotency key, then it creates one durable outcome.

## Screens, routes and rendering
Private views live under `/app/`, require an authenticated session, set `noindex`, and implement loading, empty, error, and success states. Course routes are `/app/courses`, `/app/courses/new`, and `/app/courses/[courseId]`; old `/app/offerings*` routes redirect. The New Course entry is visible only to TA/Teacher (including dual-role) users, never students. Course Staff is read-only: the single owner TA/Teacher plus Sections, with no add/remove controls. Public views read only through explicitly whitelisted `public_*` views/functions and only published content. No public response includes student names, emails, roll numbers, marks, or booking identities. Auth pages never load ad scripts.

## Data and authorization
Tables: `departments`, `terms`, `course_catalog` (legacy archive only, hidden from the product flow), `courses` (term-scoped, `owner_profile_id` NOT NULL, direct code/title/description/department), `sections` (`course_id`), `enrollments`, `grading_scales`, `assessments` (`course_id`), `marks`, `mark_history`, `import_batches`, `import_rows`, `announcements`. `offering_staff` is retired; there is no co-TA/section-level staff model. A Course has exactly one owner TA/Teacher; the owner implicitly staffs every Section and is the only non-admin user who can create Sections under that Course. Staff authorization combines Course ownership (`private.is_course_owner`/`is_course_staff`/`is_section_staff`) with the renamed global permission (`academic.manage_course`, `academic.view_course_analytics`, etc.); platform admins retain break-glass RLS access and audited owner reassignment (`reassign_course_owner`). Student self-read/enrollment policies remain additive for dual-role users. Every table has tenant scope, RLS enabled and forced, tenant-leading indexes, and timestamps. Same-tenant composite foreign keys are used for declared parent relationships. The SQL files are the schema and policy contract. Privileged writes use private RPCs; service-role credentials stay in Edge Functions/cron. Sensitive values have append-only history and immutable audit events.

## UX, notifications, audit and analytics
All inputs are Zod-validated at the server boundary. UI is mobile-first and WCAG 2.1 AA. Notifications are inserted into the outbox with dedupe keys; delivery retries exponentially and moves to DLQ after bounded attempts. Audit sensitive mutations with actor, target, timestamp, and allowlisted payload. Analytics events omit marks, message content, email, and roll number.

## Ads, SEO and feature flags
Resolve ad slots from page type and consent configuration. Reserve slot geometry to keep CLS below 0.1; isolate scripts and keep action buttons clear. Public routes define canonical, title, description, structured data, internal links and cache invalidation. P2/P3 capabilities default off using the registry flag.

## Acceptance and tests
Given allowed and denied users from two universities, when select/insert/update/delete operations run, then pgTAP proves authorized operations succeed and unauthorized/cross-tenant operations fail. Course ownership tests cover: owner creates a Course and Sections; another TA/Teacher is denied Section creation and child-resource management; a student cannot create Courses; platform-admin reassign updates owner and writes audit; dual-role TA + Student sees both owned and enrolled Courses across dashboard, Courses, marks, bookings, and projects. Unit tests cover validation and calculations; Playwright covers route states and core journey. Add explicit idempotency and concurrency tests to booking, import, swap, objection, waitlist, and payout cards.

## Self-check
- [x] Header and audience are stated.
- [x] Scope, tests, and operational constraints are present.
