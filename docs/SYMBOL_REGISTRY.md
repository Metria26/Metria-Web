> Purpose: Canonical symbol inventory
> Audience: founders and implementation agents
> Prerequisites: `docs/00-INDEX.md`, `docs/DECISIONS.md`, `docs/SYMBOL_REGISTRY.md`
> Owner lane: Shared
> Last verified against SYMBOL_REGISTRY version: v1

# Symbol Registry v1

Names in this file are canonical. SQL, API, UI, tests and task cards must use these exact spellings. Registry changes require a reviewed registry delta before dependent implementation.

## Tables by module
### Foundation & Auth
`universities`, `university_domains`, `profiles`, `university_memberships`, `roles`, `permissions`, `role_permissions`, `role_assignments`, `role_assignment_history`, `platform_admins`, `invites`, `platform_settings`, `feature_flags`.

### Core Academics
`departments`, `terms`, `course_catalog` (legacy/archive only; no live app flow), `courses` (term-scoped, one `owner_profile_id`), `sections` (`course_id`), `enrollments`, `grading_scales`, `assessments` (`course_id`), `marks`, `mark_history`, `import_batches`, `import_rows`, `announcements`. Former `offering_staff` is retired. Other modules' `offering_id` columns are renamed `course_id` (see 2027-01-01 D1 extension delta).

### Evaluation Booking
`evaluation_periods`, `slots`, `bookings`, `waitlist_entries`, `swap_requests`.

### Marks Objections
`objections`, `objection_messages`.

### Messaging
`conversations`, `conversation_participants`, `messages`, `blocks`, `mutes`, `reports`, `moderation_actions`, `bans`.

### Coursework
`assignments`, `assignment_guides`, `submissions`, `course_info_pages`.

### Timetable & Calendar
`timetable_entries`, `calendar_tokens`.

### TA Features
`ta_reviews`, `ta_review_authors`, `public_profiles`, `review_aggregates`.

### Teacher Reviews
`teacher_reviews`, `teacher_review_authors`.

### Monetization
`ad_networks`, `ad_formats`, `page_types`, `ad_placements`, `ad_config_versions`, `ad_kill_switches`, `sponsors`, `sponsor_creatives`, `sponsor_slots`, `page_visits_raw`, `page_visits_daily`, `attribution_rules`, `earnings_entries`, `revenue_share_models`, `revenue_allocations`, `payout_accounts`, `payouts`, `payout_events`.

### Public SEO & Traffic
`content_pages`, `help_articles`, `redirects`, `seo_overrides`, `calculators`.

### Chatbot
`ai_usage`.

### Notifications & Mobile
`notification_events`, `notification_deliveries`, `notification_preferences`, `push_subscriptions`, `email_log`, `outbox_jobs`, `dead_letters`.

### Platform Admin
`audit_log`, `rate_limit_counters`, `data_deletion_requests`.

### Projects & Groups (registry delta 2026-11-11, owner request; notifications removed 2026-11-12)
`project_dashboards`, `project_dashboard_fields`, `project_group_id_ledger`, `project_groups`, `project_group_members`, `project_member_requests`, `project_submissions`, `project_submission_responses`, `project_links`, `project_reviews`, `project_activity_logs`. (`project_notifications` was dropped before rollout — the platform has no notification engine; activity logs are the in-page history.)

### Cross-cutting tables
`audit_log`, `outbox_jobs`, `dead_letters`, `rate_limit_counters`, `data_deletion_requests`, `course_meetings`, `consent_records`, `objection_rate_limits`, `ad_impressions`. Internal (private schema, not API-exposed): `auth_security_events`.

## Shared columns and types
All tenant-owned tables: `id uuid`, `university_id uuid`, `created_at timestamptz`, `updated_at timestamptz`; relevant actor field `created_by uuid`; soft-deletable records `deleted_at timestamptz`. Money: `amount_minor bigint`, `currency_code char(3)`. Core table references include same-tenant composite FK `(university_id, parent_id)`. Core identifiers and tenant IDs are UUID. JSONB is limited to documented `settings`, `metadata`, sanitized rich-text extension points and immutable input snapshots.

## Status domains
Text plus CHECK/lookup: publication (`draft`, `pending_review`, `published`, `unpublished`); booking (`active`, `cancelled`, `completed`); objection (`open`, `under_review`, `resolved`, `rejected`); payout (`pending`, `approved`, `paid`, `failed`, `cancelled`); notification channel (`in_app`, `email`, `web_push`); content moderation (`queued`, `visible`, `hidden`, `removed`); import rows (`ready`, `not_found`, `duplicate`, `invalid`, `applied`, `skipped`). Project dashboards (registry delta 2026-11-11): `draft`, `published`, `closed`, `archived`; project groups: `draft`, `submitted`, `under_review`, `revision_required`, `approved`, `in_progress`, `completed`, `rejected`, `archived`; project submission status: `not_submitted`, `submitted`, `resubmitted`, `late`; project review visibility: `public`, `private`.

## Route prefixes
Public `/`, `/about`, `/contact`, `/legal/*`, `/universities/[universitySlug]/*`, `/courses/*`, `/ta/*`, `/guides/*`, `/blog/*`, `/help/*`, `/calculators/*`, `/tools/*`. Auth `/auth/*`. Private `/app/*`; admin `/admin/*`; endpoints `/api/*`. Auth pages are noindex and load no ad scripts.

## Permissions
`platform.manage_universities`, `platform.manage_roles`, `platform.moderate_content`, `platform.manage_ads`, `platform.manage_flags`, `platform.view_audit`, `platform.manage_revenue`, `academic.manage_course`, `academic.view_course_analytics`, `marks.manage`, `marks.view_own`, `booking.manage_period`, `booking.manage_own`, `objection.manage_assigned`, `coursework.manage`, `coursework.submit_own`, `messaging.participate`, `review.moderate`, `review.submit`, `calendar.manage_own`, `projects.manage`, `projects.submit_own` (registry delta 2026-11-11; `projects.manage` granted to ta/teacher, `projects.submit_own` to student). Roles are data scoped to tenant; staff capabilities are global role permissions scoped to Courses the caller owns (`courses.owner_profile_id`), and `platform_admins` grants platform scope/break-glass.

## Functions and public contracts
Private schema `private`: `current_university_ids()`, `has_role(p_university_id uuid,p_role text)`, `has_permission(p_university_id uuid,p_permission text)` (registry delta 2026-10-15, T-A003: permission check across role_assignments→roles→role_permissions→permissions), `is_course_owner(p_course_id uuid)`, `is_course_staff(p_course_id uuid)`, `is_section_staff(p_section_id uuid)`, `is_enrolled(p_section_id uuid)`, `is_platform_admin()`, `bootstrap_admin_email()`, `record_auth_denial(p_email text,p_event_code text,p_details jsonb)`, `assert_signup_email_allowed()`, `sync_auth_user_profile()`, `book_slot(p_university_id uuid,p_period_id uuid,p_slot_id uuid)` (registry delta 2026-10-16, T-A006: implemented; capacity under period-row lock + safety trigger, one active booking per period via partial unique index; HTTP via public wrapper, D-k), `cancel_booking(p_booking_id uuid)` (registry delta 2026-10-16, T-A006: implemented; per-period cutoff vs slot start, D11; HTTP via public wrapper, D-k), `confirm_mark_import(p_batch_id uuid)` (registry delta 2026-10-15, T-A004: implemented; PostgREST surface is a public wrapper of the same name, D-k), `course_marksheet(p_course_id uuid)` (registry delta 2026-10-15, T-A004: student marksheet; class stats + own rank only when cohort >= 5 per D10/P14; HTTP via public wrapper, D-k), `period_booking_overview(p_period_id uuid)` (registry delta 2026-10-16, T-A006: period detail for enrolled students (per-slot availability counts + own booking only) and the Course owner (all bookings, names only); HTTP via public wrapper, D-k), `change_mark_from_objection(p_objection_id uuid,p_new_score numeric,p_reason text)`, `request_slot_swap(p_booking_id uuid,p_target_booking_id uuid)`, `respond_slot_swap(p_swap_request_id uuid,p_accept boolean)`, `promote_waitlist(p_slot_id uuid)`, `close_revenue_month(p_university_id uuid,p_month date)`, `build_ad_config(p_university_id uuid)` (registry delta 2026-10-16, T-B002: sanitized live ad registry assembly for the resolver; internal only, no execute grants), `ad_config_snapshot(p_university_id uuid)` (registry delta 2026-10-16, T-B002: active immutable ad_config_versions payload else live assembly; auth page types excluded (R3); HTTP via public wrapper, anon+authenticated), `ad_kill_state(p_university_id uuid)` (registry delta 2026-10-16, T-B002: whitelisted ads.* flags + global/network kill switch state; HTTP via public wrapper, anon+authenticated), `page_sponsor_slots(p_university_id uuid,p_page_type text)` (registry delta 2026-10-17, T-B003: active unexpired direct-sponsor creatives targeted at a page type; sanitized `image_url`/`target_url`/`priority` only, auth page types excluded, http(s)-only links; HTTP via public wrapper, anon+authenticated, D-k). Note: `current_university_ids()`/`is_platform_admin()`/`has_role()` resolve the caller via `profiles.auth_user_id = auth.uid()` (T-A003 correction; signatures unchanged). Security definer functions set empty search_path, validate caller, and grant only intended roles. Public reads only through named `public_*` views/functions; student records never appear. Auth trigger contract: `platform_settings` key `bootstrap_admin_email` (jsonb string) is exempt from the university-domain allowlist (D20 + founder decision 2026-10-14). Registry delta 2026-11-11 (owner request, Projects & Groups): public wrappers `create_project_dashboard(university_id,offering_id,section_id,title,description,instructions,opens_at,deadline_at,late_allowed,allow_edit_after_submission,allow_member_changes_after_submission,require_member_change_approval,allow_individual,allow_student_groups,min_members,max_members,group_id_prefix)`, `update_project_dashboard(dashboard_id,title,description,instructions,late_allowed,allow_edit_after_submission,allow_member_changes_after_submission,require_member_change_approval,allow_individual,allow_student_groups,min_members,max_members,group_id_prefix)`, `set_project_dashboard_status(dashboard_id,status)`, `set_project_deadline(dashboard_id,opens_at,deadline_at,late_allowed)`, `duplicate_project_dashboard(dashboard_id)`, `delete_project_dashboard(dashboard_id)`, `next_project_group_id(dashboard_id)` (preview; consumes nothing), `create_project_group(dashboard_id,group_id,project_title,members jsonb)`, `update_project_group(group_id,project_title,group_label,deadline_override_at)`, `add_project_group_members(group_id,members jsonb)`, `remove_project_group_member(group_id,member_id)`, `transfer_project_member(member_id,target_group_id)`, `set_project_group_leader(group_id,member_id)`, `set_project_group_status(group_id,status)`, `archive_project_group(group_id)`, `delete_project_group(group_id)`, `request_project_member_change(group_id,request_type,member jsonb,member_id)`, `decide_project_member_request(request_id,approve boolean)`, `submit_project(group_id,responses jsonb,links jsonb)`, `upsert_project_link(group_id,link_id,title,url,description)`, `delete_project_link(group_id,link_id)`, `create_project_review(group_id,review_type,general_comments,approval_explanation,rejection_reason,required_changes,suggestions,visibility,new_status)`, `update_project_review(review_id,general_comments,approval_explanation,rejection_reason,required_changes,suggestions,visibility)`, `delete_project_review(review_id)` (soft; history kept). Form-field CRUD/reorder and notification read-marks are direct RLS-guarded table writes from server actions (no RPCs): `project_dashboard_fields` (staff manage policy; system fields never deleted by clients), `project_notifications` UPDATE restricted to `read_at`. Group IDs are issued transactionally under the dashboard row lock from the TA prefix (`COAL_P1` → `COAL_P1_01`); issued IDs live in `project_group_id_ledger` and are never reused after delete/archive; the preview RPC is pure. Registry delta 2026-11-13 (owner request, section-scoped group formation): public wrapper `list_project_eligible_students(dashboard_id)` returns `(profile_id, display_name, roll_no, email)` for active students in the dashboard's section (or offering when `section_id` IS NULL), excluding the caller and students already grouped for the offering (private `project_eligible_students`, D-k, authenticated only). `create_project_group` is student-only (staff raises `forbidden`; Group ID always server-issued) and member items may carry `profile_id`, in which case names/roll numbers are derived from `profiles`; `request_project_member_change` pre-validation follows the same path. Registry delta 2027-01-01 (W0-A): private RPCs `set_membership_status`, `assign_role`, `revoke_role` added (audited, platform-admin only, tenant derived from caller, HTTP through public wrappers of the same name per D-k; see deltas).

## Feature flag keys
`booking.social.enabled`, `booking.waitlist.enabled`, `messaging.enabled`, `coursework.enabled`, `calendar.enabled`, `calendar.free_busy.enabled`, `ta.reviews.enabled`, `ta.public_profile.enabled`, `ta.eligibility.enabled`, `teacher.reviews.enabled`, `ads.enabled`, `ads.public.enabled`, `ads.private.enabled`, `ads.popunder.enabled`, `ads.global_kill`, `analytics.visits.enabled`, `revenue.share.enabled`, `payouts.enabled`, `ta.tools.enabled`, `sharing.enabled`, `chatbot.faq.enabled`, `chatbot.ai.enabled`, `notifications.push.enabled`. P2/P3 flags default off.

## Environment variables
`NEXT_PUBLIC_PRODUCT_NAME`, `NEXT_PUBLIC_SITE_URL`, `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` (server only), `SUPABASE_DB_URL`, `BOOTSTRAP_ADMIN_EMAIL`, `RESEND_API_KEY`, `SENTRY_DSN`, `NEXT_PUBLIC_SENTRY_DSN`, `NEXT_PUBLIC_GA_ID`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `AD_CONFIG_CACHE_TTL_SECONDS`, `CRON_SECRET`, `CONSENT_POLICY_VERSION`. No secret may be prefixed `NEXT_PUBLIC_`.

## Event names
Audit: `mark.changed`, `role.assignment.changed` (reused by W0-A 2027-01-01), `membership.status.changed` (2027-01-01 delta), `ad.config.changed`, `ad.kill_switch.changed`, `payout.status.changed`, `moderation.action`, `data.deletion.completed`, `academics.section.deleted`, `academics.assessment.deleted`, `academics.enrollment.deleted`, `academics.announcement.deleted`, `academics.course.deleted`, `course.owner.reassigned`, `booking.period.deleted`, `booking.slot.deleted` (2026-11-08 delta), `project.dashboard.deleted`, `project.group.deleted` (2026-11-11 delta). Analytics: `page.view`, `calculator.completed`, `share.clicked`, `signup.completed`, `booking.created`, `assignment.submitted`, `ad.slot.rendered`. Notification: `booking.reminder`, `objection.status.changed`, `announcement.published`, `mark.published`, `submission.reviewed` (2026-11-11 delta: the Projects module ships no notification events — notifications removed at owner request; `project_activity_logs` carries its history).

## Registry delta protocol
Any later symbol addition or correction must be listed in the generating file's `REGISTRY DELTA`, mirrored here, then checked against all references.

## Registry deltas
### 2027-01-01 - D1 extension: Course/Section single-owner model + Offering -> Course rename (approved; implementation pending)

Approved in `plan-d1.md`. A term-scoped Course has exactly one owner TA/Teacher; the owner alone creates Sections; old catalog is archived; no co-TA/offering staff. Historical deltas below keep old names for historical migrations; the new migration recreates/renames all live contracts to the names here.

- Tables/columns:
  - old catalog `courses` -> `course_catalog` (legacy/archive only; locked from live app reads/writes);
  - old `course_offerings` -> `courses` with `owner_profile_id uuid NOT NULL` (one TA/Teacher), direct `code`, `title`, `description`, `department_id`, `term_id`; unique `(university_id, term_id, code)` after preflight;
  - `offering_staff` dropped;
  - `sections.course_id`, `assessments.course_id`, `evaluation_periods.course_id`, `project_dashboards.course_id`, audit/page-visit `offering_id` -> `course_id` (preserve/rename any old catalog reference separately); page-type value `'offering'` -> `'course'`.
- Permissions: `academic.manage_offering` -> `academic.manage_course`; `academic.view_offering_analytics` -> `academic.view_course_analytics` (rows updated in place; TA and Teacher hold both).
- Helpers (private): `is_offering_staff(p_offering_id)` removed; replaced by `is_course_owner(p_course_id uuid)` (active member + owner), `is_course_staff(p_course_id uuid)` (owner + active TA/Teacher teaching capability), and `is_section_staff(p_section_id uuid)` (delegates to the Section's Course). Platform-admin checks remain bypass.
- RPCs/contracts renamed: `offering_marksheet` -> `course_marksheet`; `offering_analytics` -> `course_analytics`; `delete_course_offering` -> `delete_course`; all `p_offering_id`/`offering_id` parameters and payload keys -> `p_course_id`/`course_id` (marks, imports, booking period/evaluator/export/staff-move, projects/groups/links, announcements, dashboard, analytics). `delete_cascade_preview` kind `offering` -> `course`.
- New RPC: `reassign_course_owner(p_course_id uuid, p_profile_id uuid)` (private audited implementation + public wrapper per D-k; platform-admin only; validates same-university active membership + active TA/Teacher role; updates only `courses.owner_profile_id`; returns updated owner id). Direct client UPDATE must not change `owner_profile_id`.
- New/renamed audit events: `course.owner.reassigned` (new); `academics.offering.deleted` -> `academics.course.deleted`.
- Routes: `/app/offerings` -> `/app/courses`; `/app/offerings/new` -> `/app/courses/new`; `/app/offerings/[offeringId]` -> `/app/courses/[courseId]`; old routes redirect permanently. Client symbols/contracts use `courseId`/`courseCode`/`courseTitle` (old `offeringId`/`offeringCode` removed) and the `Offerings` i18n namespace -> `Courses`.
- Course Staff UI: read-only single owner TA/Teacher + Sections; no add/remove/reassign UI. New Course form is direct (no catalog picker); TA/Teacher (including dual-role) sees it, students do not.

### 2027-01-01 - W0-A Admin membership activation + role assignment
- Private RPCs (`private`, SECURITY DEFINER, empty `search_path`, platform-admin only via `private.is_platform_admin()`, tenant derived from the caller's `profiles.university_id`, all HTTP through public SECURITY INVOKER wrappers of the same name per D-k, `authenticated` only, `REVOKE ALL ... FROM PUBLIC, anon`):
  - `set_membership_status(p_membership_id uuid, p_status text)` — approve/reactivate (`pending|suspended -> active`) or suspend (`active -> suspended`) a membership in the caller's university; writes a `membership.status.changed` audit row and returns the membership id. Errors: `unauthenticated`, `forbidden`, `invalid_input`, `not_found`, `invalid_transition`, `cannot_suspend_self`.
  - `assign_role(p_profile_id uuid, p_role_name text)` — assign allowlisted role `student|ta|teacher` to a profile in the caller's university; inserts `role_assignments` and `role_assignment_history` (`assigned`) plus an audit row and returns the assignment id. Errors: `unauthenticated`, `forbidden`, `invalid_input`, `not_found`, `already_assigned`.
  - `revoke_role(p_assignment_id uuid)` — set `revoked_at = now()` on an active assignment in the caller's university; inserts history (`revoked`) plus an audit row and returns the assignment id. Errors: `unauthenticated`, `forbidden`, `invalid_input`, `not_found`, `not_active`.
- New audit event: `membership.status.changed` (target_type `university_membership`, payload `{profile_id, from, to}`). Existing `role.assignment.changed` reused (target_type `role_assignment`, payload `{action, profile_id, role}`).
- Stable UI error codes surfaced to mappings: `already_assigned`, `cannot_suspend_self`, `invalid_transition` (plus existing `not_active`, `invalid_input`, `not_found`, `forbidden`, `unauthenticated`).
- Client symbols: `src/features/admin/management/contracts.ts` (`ROLE_NAMES`, `membershipStatusSchema`, `assignRoleSchema`, `revokeRoleSchema`, `AdminErrorKey`, `ActionResult`, `mapAdminRpcError`) and `actions.ts` (`setMembershipStatusAction`, `assignRoleAction`, `revokeRoleAction`); migration `20270101000000_s_admin_membership_roles.sql`.

### 2026-11-08 - Academics + booking upgrade (deletes, bulk slots, switch)
- Private RPCs (`private`, SECURITY DEFINER, empty `search_path`, all HTTP through public wrappers of the same name per D-k):
  - `create_slots_bulk(p_university_id uuid, p_period_id uuid, p_from_date date, p_to_date date, p_daily_start time, p_daily_end time, p_slot_minutes integer, p_gap_minutes integer, p_capacity integer, p_location text, p_slots_per_day integer DEFAULT NULL)` — atomic multi-day slot generation for offering staff with `booking.manage_period`; rejects `slot_overlap` against existing period slots, `too_many_slots` above 500 inserts, validates the schedule inside the period window and returns the created count.
  - `switch_booking(p_period_id uuid, p_target_slot_id uuid)` — atomic move of the caller's active booking in that period to a free target slot (period-row lock, capacity of the target, D11 cutoff measured against the CURRENT slot start; cancel + create in one transaction so the student never ends with zero or two bookings). Errors: `not_found`, `forbidden`, `no_active_booking`, `slot_ended`, `cutoff_passed`, `slot_full`.
  - `update_slot_capacity(p_slot_id uuid, p_capacity integer)` — staff capacity edit; refuses `capacity_below_bookings` when capacity < current active bookings.
  - `delete_course_offering(p_offering_id uuid, p_force boolean DEFAULT false)` — removes an offering plus its sections (cascade per `delete_section_cascade`), offering-wide assessments/marks/import data, announcements, offering_staff rows and periods/slots/bookings; refuses `marks_protected` when released marks exist unless `p_force`.
  - `delete_cascade_preview(p_kind text, p_target_id uuid)` — one bounded JSONB of auth-checked child counts (`{enrollments, assessments, marks, announcements, periods, slots, bookings, invites}` subset per kind) powering exact delete-confirmation copy; kinds `section|offering|assessment|period|slot`; non-staff get `forbidden`.
- Delete RPC signatures extended with the same audit+guard behaviour (in-place, same names): `delete_announcement(uuid)`, `delete_enrollment(uuid)`, `delete_assessment(uuid, p_force boolean DEFAULT false)`, `delete_section_cascade(uuid, p_force boolean DEFAULT false)`, `delete_slot(uuid)`, `delete_evaluation_period(uuid)`. Every successful delete now writes one append-only `audit_log` row; `delete_assessment`/`delete_section_cascade`/`delete_course_offering` refuse `marks_protected` when released marks (assessments `visibility='students'` with scored marks) would be destroyed unless `p_force=true`.
- SQL ordering helper: `private.natural_sort_key(p_text text) RETURNS text` — IMMUTABLE; case-insensitive numeric-aware sort key (digit runs zero-padded) for email ordering.
- `period_booking_overview` payload (in place, same signature): staff-only `students` rows gain `student_email` and `booked_at`, ordered by slot start then `natural_sort_key(email)`; students keep counts + own booking only (emails never leave staff views).
- New audit event names: `academics.section.deleted`, `academics.assessment.deleted`, `academics.enrollment.deleted`, `academics.announcement.deleted`, `academics.offering.deleted`, `booking.period.deleted`, `booking.slot.deleted`.
- New stable error codes surfaced to UI maps: `slot_overlap`, `too_many_slots`, `outside_period`, `no_active_booking`, `marks_protected`, `capacity_below_bookings` (plus the existing `invalid_input`, `not_found`, `forbidden`, `unauthenticated`, `slot_full`, `already_booked`, `cutoff_passed`, `slot_ended`, `not_active`).
- Client helpers: `src/lib/student-sort.ts` (`naturalCompare`, `studentEmailLocalPart`, `compareStudentsByEmail`), `src/lib/time-format.ts` (12-hour `Asia/Karachi` formatters), `src/features/booking/bulk-slots.ts` (pure slot planner + zod contract) and `src/features/booking/slot-view.ts` (day grouping).
- UI: `ConfirmDeleteDialogButton` (`src/components/ui/confirm-delete-dialog.tsx`) — confirmation dialog with exact cascade copy, optional typed-name gate; replaces `window.confirm` prompts on delete buttons. The dialog owns its form and receives every id via `hiddenFields`.

### 2026-11-07 - Monetag Vignette Banner
- Client component `MonetagVignette` (`src/features/ads/monetag-vignette.tsx`), mounted once in the root layout; no new cookie.
- Pure gate helpers `isMonetagVignettePathAllowed(pathname)`, `monetagVignetteAllowed({ pathname, surfaceOpen, consentGranted })` and `monetagVignetteSurface(pathname)` (`src/features/ads/monetag-vignette-rules.ts`).
- Constants `MONETAG_VIGNETTE_ZONE` (`12211513`), `MONETAG_VIGNETTE_SCRIPT_URL` (`https://n6wxm.com/vignette.min.js`) and `MONETAG_VIGNETTE_SCRIPT_MARKER` (`monetag-vignette`).
- Consent event `CONSENT_CHANGED_EVENT` (`metria:consent-changed`), dispatched by the existing consent banner so already-mounted loaders react to an accept/reject without a timer.
- Read-only gate endpoint `GET /api/ads/monetag-vignette` returning `{ allowed: boolean }` with `Cache-Control: no-store`; it reuses `loadPublicAdSurface` / `loadPrivateAdSurface`.
- Test seam `clearMonetagVignetteState()`.
- No new database table, function, feature flag or environment variable.

### 2026-11-11 - HilltopAds Video VAST
- Client component `HilltopVastPlayer` (`src/features/ads/hilltop/vast-player.tsx`), replacing the Adsterra native banner at its three reviewed mounts: landing page, legal/trust pages and the authenticated `/app` shell; Social Bar and Popunder mounts are unchanged.
- Pure parser `parseVastXml(xml)`, `selectVastMediaFile(files)` and `parseVastOffsetSeconds(value)` (`src/features/ads/hilltop/vast.ts`); `VastAd.mediaFiles` lists every HTTPS creative (selected first) so the video element can fall back across MP4/WebM sources.
- Path gate `isHilltopVastPathAllowed(pathname)` and public constant `HILLTOP_VAST_TAG_URL` (`src/features/ads/hilltop/config.ts`).
- Consent reuse: `CONSENT_CHANGED_EVENT` plus the existing `metria_consent` cookie; no new cookie, database table, function or feature flag.
- CSP report-only hosts: `https://expensive-pollution.com` (+ subdomains), `https://dismal-library.pro` (+ subdomains) and its `https://irresponsible-smoke.com` media redirect (+ subdomains) in connect-src/img-src/media-src.
- Site verification: `public/6b8ad6b8ba15e46e3362.txt` and meta tag `6b8ad6b8ba15e46e3362c8647781def3845ac949` in the root layout.

### 2026-11-12 - Independent Hilltop kill/enable switch
- `HILLTOP_NETWORK_KEY` constant plus per-network gate helpers `publicHilltopAllowed(surface, pathname, allowed)` and `privateHilltopAllowed(surface)`; `PublicAdSurface`/`PrivateAdSurface` gained `hilltopOpen` (same flag/kill/layer/page-type chain keyed on the hilltop network instead of adsterra).
- The three HilltopVastPlayer mounts now key on the hilltop gate: killing or disabling Adsterra leaves the video unit standing and vice versa; app-shell units mount per-network (`app-units.tsx` returns null only when both gates are closed).
- DB: migration `20261112140000_b_ads_hilltop_network.sql` seeds the `hilltop` row in `ad_networks` (idempotent; seed.sql matches). The /admin/ads console renders the Hilltop kill button and enable toggle from that row with no console changes; "All" remains the global kill row.

## Self-check
- [x] Purpose, audience, prerequisites, owner lane, and registry version are stated.
- [x] Scope and implementation constraints are explicit.
