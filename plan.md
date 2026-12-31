# Metria - 15-Day Pre-Semester Sprint Plan (Jan 1-15, 2027)

> Purpose: executable cycle plan for the two-founder sprint before next semester (intake ~Jan 15-20, 2027). Replaces the completed MVP plan (kept in git history; living record stays `README.md`).
> Audience: both owners + any coding agent executing a work package.
> Status: ACTIVE - approved 2026-12-31 (Tier-0 blockers approved; public calculators/SEO included).
> Baseline: `main` = `7251c7d` (merge of `origin/main@3ab940d` + local sync, 2026-12-31), tree clean.
> Speed basis: 1 VD ("vibe-day") = one owner, full day (6-7 h), AI-assisted. Calibrated to recent repo velocity (Projects module ~2-3 calendar days; evaluator assignment/restructure/export suite ~4-5 days). Estimates include tests, docs, and merges - not code only.

---

## 1. Objective

1. **Unblock real users before semester start.** Today a non-admin signup is a `pending` membership (sees an empty app) and the admin Memberships/Roles buttons are inert; terms exist only in seed; only an offering's creator can be staff. Fix these first.
2. **Ship the highest-usage semester features** from `docs/NOT_FOR_DEV/features.md`: marks objections, coursework + link submissions, notifications (in-app + email), calendar + ICS.
3. **Start the public traffic/ads engine**: SEO calculators + sitemap/robots/canonical basics.
4. **Do it without hurting production** (Render Free + single cloud Supabase = staging-as-prod; production not in active use, must stay healthy).

Baseline shipped today (for reference): auth + allowlist, roles/permissions + RLS, academics catalog + enrollment + bulk invites, marks + CSV importer + marksheets + analytics + announcements + dashboard, advanced booking (slots, capacity, cutoff, bulk generation, switch, evaluator seats/assignment, restructure, exports, group booking, staff move), Projects & Group Management module, ads (Adsterra/Hilltop/Monetag, consent, kill switches, admin), legal pages, read-only admin memberships/roles pages.

Not built yet: objections, coursework, messaging, calendar, notifications, public calculators/SEO (no sitemap/robots), TA public pages/reviews, visit analytics/revenue/payouts, chatbot, admin flags/audit/moderation UI.

---

## 2. Operating assumptions

- **Capacity:** 15 calendar days, 14 owner-days (7 per founder, alternating) + 1 joint release day. Total = 14.0 VD (7.0 each).
- **Owner mapping (assumed):** Hassan on odd days (1,3,5,7,9,11,13); Zohaib on even days (2,4,6,8,10,12,14); Day 15 joint. If actual schedules are reversed, swap names - work packages stay whole and balanced (7.0 / 7.0).
- **Dates:** Day 1 = Fri 2027-01-01 ... Day 15 = Fri 2027-01-15. If you start later, shift dates; sequence stays.
- **One active owner per day.** Every owner-day ends merged to `main` so the next owner starts from latest `main`. Work packages are assigned to one owner; the other owner never edits the same files that day.
- **Low-RAM rules (AGENTS.md):** one heavy process at a time; stop Docker/Supabase when idle; targeted lint/typecheck/tests; heavy Playwright specs `--workers=1`; no dev server/build unless a gate needs it.
- **Repo rules still apply:** docs > plan; new symbols -> `docs/SYMBOL_REGISTRY.md` delta first; one migration per feature/PR with lane prefix + rollback note + expand/contract; RLS default-deny; zod at boundaries; i18n via `messages/en.json`; never commit secrets; conventional commits; PRs from `hassan-dev` / `zohaib-dev` into `main`.

---

## 3. Selected scope and estimates

| Work package | features.md IDs | Docs / cards to load | Owner | Est. VD | Window |
|---|---|---|---|---|---|
| **W0-A** Admin activation + role assignment actions | 1.2, 14.2 | `docs/01-product/modules/admin.md`, `docs/09-ai-agent-setup/AGENTS.md`; `curr_plan_limitations.md` L1/L2 | Hassan | 1.0 | D1 |
| **W0-B** Terms management + offering staff management | 1.3, 2.1 | `docs/01-product/modules/core-academics.md`; schema docs | Zohaib | 1.0 | D2 |
| **W1-A** Marks objections (raise, thread, statuses, audited mark change) | 4.1-4.3 | T-A008; `modules/marks-objections.md`; `schema|rls|functions/marks-objections.sql` | Hassan | 2.0 | D3, D5 |
| **W1-B** Coursework + link submissions + course info | 6.1-6.4 | T-A010; `modules/coursework.md`; `schema|rls/functions coursework.sql` | Zohaib | 2.5 | D4, D6, D8 (half) |
| **W1-C** Notifications: in-app inbox + email (no push) | 13.1 subset | T-A012 (partial); `modules/notifications-mobile.md`; schema docs; SYMBOL_REGISTRY event keys | Hassan | 2.0 | D7, D9 |
| **W1-D** Calendar + timetable + ICS subscribe | 7.1 | T-A011 (partial); `modules/timetable-calendar.md`; schema docs | Zohaib | 1.5 | D8 (half), D10 |
| **W2-A** Public SEO calculators + sitemap/robots/canonical | 11.3, 11.5 | T-B004; `docs/06-growth-and-ads/calculators-spec.md`; `docs/05-frontend/seo-master-spec.md` | Hassan | 1.5 | D11, D13 (half) |
| **W0-C** Profile page + nav/copy cleanup | 1.4, 15.2 | features.md 1.4; limitations L3/L14/L15 | Zohaib | 0.5 | D12 (half) |
| **W3** Reserve: hardening, ops, docs, security upgrade | - | README, DEP-2, AGENTS.md | H 0.5 / Z 1.5 | 2.0 | D12 half, D13 half, D14 |
| **TOTAL** | | | **H 7.0 / Z 7.0** | **14.0** | D1-D14 + D15 joint |

**Milestones**
- **M1 (end D2):** Real-user path works end to end - admin can approve a signup, assign TA role, create a term, attach a co-TA to an offering.
- **M2 (end D6):** Objections complete; coursework core complete.
- **M3 (end D10):** Coursework, notifications, and calendar complete (all behind flags).
- **M4 (end D13):** Feature freeze - calculators/SEO complete, profile/nav done, security upgrade done, docs caught up.
- **D14:** Production prep (cloud migrations, backup, hosted smoke, Spring 2027 term, guides).
- **D15:** Release gate + flag activation + handover.

**Descope ladder (if a work package slips, cut in this order; never cut Tier-0, RLS/authz tests, migrations safety, flags, release gate):**
1. W2-A: ship GPA/CGPA + attendance + finals-needed, drop FAST relative/absolute (or keep absolute only); skip JSON-LD extras.
2. W1-C: drop email, keep in-app inbox (keep email flag OFF).
3. W1-D: keep personal entries + ICS; drop coursework-deadline aggregation into calendar if needed.
4. W1-B: drop assignment guides + course info page editor; keep assignments + submissions + review.
5. W1-A: keep raise + thread + statuses; drop the "resolve with mark change" UI (TA edits mark via existing marks entry, still logged by existing mark_history).
6. W2-A: delay calculators entirely to post-release only if everything else is at risk; sitemap/robots can ship independently (tiny).

---

## 4. Production-safety rules (non-negotiable)

Production = Render (`https://metria-web.onrender.com`, auto-deploys `main`) + single cloud Supabase project `tixpnfbfordadffhqsqs` (staging-as-prod). Ads are ON and must stay ON. Kill switches are incident-only.

1. **Additive migrations only.** No renames/drops in this cycle. Every migration has lane prefix (`a_`, `b_`, `s_` or `c_` for cross-lane fixes), UTC timestamp, rollback note, and an expand/contract statement.
2. **Reconcile cloud migration state first.** Pre-flight: owner runs `pnpm exec supabase migration list --linked` (or equivalent) and confirms cloud includes all repo migrations through `20261206000000_a_marks_section_scope.sql`. If the cloud history is drifted/behind (post-Nov-6 work may not be applied), repair history per repo precedent (idempotent migrations; ops SQL via `db query --linked -f`; never dashboard edits) and apply pending additive migrations before any new work lands. Take a backup/snapshot first.
3. **Main and cloud stay in sync.** Same-day rule: merge to `main` only when its migration is applied to cloud immediately after (or was already applied). Never leave `main` depending on unapplied schema. Feature code stays flag-gated OFF until D15.
4. **Backup before every cloud schema push** (at minimum pre-flight and D14; take one before each new migration push if the CLI supports it quickly). Never run destructive SQL on cloud.
5. **Flags default OFF.** New P2 capabilities: migration inserts flag rows default `false`; UI/routes/services check the flag server-side and fail closed (safe 404/empty state, no queries against missing tables when off). No queries to new tables on pages reachable when the flag is OFF.
6. **Do not touch ads configuration.** No changes to `ads.*` flags, kill switches, networks, placements, CSP ad hosts, or consent. Do not switch ads off. New public pages may mount existing ad units only through the existing consent/kill-gated components, and only after verifying they don't alter current ad behavior.
7. **No secrets in tracked files.** Stage files explicitly; `git diff --staged` before every commit. Never set `E2E_MODE` in production. Service role stays server-only.
8. **No destructive data ops; no changes to real existing data.** Creating demo data in production for smoke tests is allowed only with clearly marked test records, removed after the smoke if practical (or use read-only checks + a test account planned with owner).
9. **Owner-side ops SQL is not committed.** Document the exact flags/ops statements in the release notes (no secrets).

### 4.1 Pre-flight checklist (before Day 1 - owner ops, ~30 min)

- [ ] Cloud backup taken; `supabase migration list --linked` reconciled with repo (all files through 2026-12-06 accounted for).
- [ ] Render service healthy: `GET https://metria-web.onrender.com/api/health` -> 200; env vars unchanged; `NEXT_PUBLIC_SITE_URL` correct.
- [ ] Resend: account/domain/sender verified and `RESEND_API_KEY` valid (needed by D9; if not ready by D9, email stays flag-OFF and in-app ships alone).
- [ ] Both founders can start local stack + run tests (Docker up when needed; stop when done).
- [ ] Confirm Google OAuth still signs in a test admin account.

---

## 5. 15-day schedule (overview)

| Day | Date (2027) | Owner | Work package (VD) | Done when |
|---|---|---|---|---|
| 1 | Fri Jan 1 | Hassan | W0-A Admin actions (1.0) | Pending user approved + TA role assigned via UI; audit rows; tests green; merged + cloud pushed |
| 2 | Sat Jan 2 | Zohaib | W0-B Terms + offering staff (1.0) | Spring 2027 term creatable; co-TA added to offering; tests green; merged + pushed |
| 3 | Sun Jan 3 | Hassan | W1-A Objections pt 1 (1.0) | Migration + RPCs + RLS + student raise/thread UI working locally; pgTAP green |
| 4 | Mon Jan 4 | Zohaib | W1-B Coursework pt 1 (1.0) | Migration + RPCs + RLS + TA assignment management UI working locally; pgTAP green |
| 5 | Tue Jan 5 | Hassan | W1-A Objections pt 2 (1.0) | TA inbox/thread/status + audited mark change; e2e journey green; merged + pushed |
| 6 | Wed Jan 6 | Zohaib | W1-B Coursework pt 2 (1.0) | Student link submission (late flag) + TA review status/feedback working; e2e green |
| 7 | Thu Jan 7 | Hassan | W1-C Notifications pt 1 (1.0) | Tables + emitter + in-app inbox + unread count; test event lands for right recipient; merged + pushed |
| 8 | Fri Jan 8 | Zohaib | W1-B Coursework pt 3 (0.5) + W1-D Calendar pt 1 (0.5) | Coursework e2e + docs done and merged + pushed; personal timetable entries CRUD on `/app/calendar` works locally |
| 9 | Sat Jan 9 | Hassan | W1-C Notifications pt 2 (1.0) | Email adapter + preferences + logging; graceful failure; notifications merged + pushed; docs |
| 10 | Sun Jan 10 | Zohaib | W1-D Calendar pt 2 (1.0) | Calendar aggregates bookings + coursework deadlines + entries; ICS export/subscribe route works; merged + pushed |
| 11 | Mon Jan 11 | Hassan | W2-A Calculators pt 1 (1.0) | 4 calculator libs + pages render; spec test vectors green; metadata/canonical in place |
| 12 | Tue Jan 12 | Zohaib | W0-C Profile + nav/copy (0.5) + W3 reserve (0.5) | Profile editable + opt-in links; no dead nav links; stale copy fixed; tier-0 regression checks green; merged |
| 13 | Wed Jan 13 | Hassan | W2-A Calculators pt 2 (0.5) + W3 reserve (0.5) | sitemap/robots/canonical live; calculators finished; Next security upgrade + docs done; **feature freeze**; merged + pushed |
| 14 | Thu Jan 14 | Zohaib | W3 Ops + docs (1.0) | Cloud == repo migrations; backup; hosted smoke green; Spring 2027 term + guides/README updated |
| 15 | Fri Jan 15 | Joint | Release gate + flag activation | Section 12 checklist complete; flags ON; production smoke green; handover note written |

---

## 6. Work package specifications

Each package: read its docs/task card first; add registry delta before code for any new symbol; small commits; PR to `main`; end-of-day merged. Routes under `/app/*` are noindex + authenticated (existing layout); auth/admin pages stay ad-free.

### W0-A - Admin membership activation + role assignment actions (Hassan, D1, 1.0 VD)

Why: non-admin signups are `pending` (`university_memberships`); `private.current_university_ids()` returns only active memberships, so new students see nothing. `role_assignments` is seed-only, so TAs cannot get `academic.manage_offering`. Current admin pages render inert buttons (`MembershipsAdminView`, `RolesAdminView`).

Scope:
- Wire real server actions behind `requireAdmin()` (`src/features/admin/management/`):
  - Membership: approve (`pending -> active`), reactivate (`suspended -> active`), suspend (`active -> suspended`). Refuse impossible transitions; never allow suspending/deactivating the caller's own bootstrap admin row (guard).
  - Roles: assign existing role (`student`/`ta`/`teacher`) to a member by email/profile (insert `role_assignments`, reject duplicate active assignment), revoke (`revoked_at = now()`).
- Backing: RLS already allows platform admin writes on both tables via `private.is_platform_admin()`. Prefer audited SECURITY DEFINER RPCs (`private` + public wrappers per D-k) or audited actions consistent with the ads admin pattern; write `audit_log` rows (`role.assignment.changed` exists in registry; add `membership.status.changed` via registry delta first). All writes tenant-scoped to the admin's university.
- UI: functional buttons + role-assign form (email/profile + role select) on the existing admin pages; show error/success states; keep `instant = false` + `connection()`.
- Tests: pgTAP (admin allowed; non-admin denied; cross-tenant denied; no-op/invalid transitions rejected; audit row written); vitest validation/contracts; e2e admin flow (create pending fixture user -> approve -> user sees `/app`; assign TA -> user can create an offering; revoke -> denied).
- Exit: e2e proves pending user becomes usable and TA role can be granted/revoked; tests green; merged; cloud migration (if any) pushed.

### W0-B - Terms management + offering staff management (Zohaib, D2, 1.0 VD)

Why: Terms exist only from seed (`Fall 2026`), no UI to create `Spring 2027`; only the offering creator gets an `offering_staff` row, so co-TAs/teachers cannot be attached.

Scope:
- **Terms (admin):** new `/admin/terms` page + link in admin layout; list terms, create/edit (`name`, `starts_on`, `ends_on`, `publication_state`), validation (`starts_on < ends_on`, unique per tenant name if safe); platform-admin gated; audit. Terms feed the existing offering-create select (confirm the offering form's query includes created/published terms - align publication value semantics with what that query reads).
- **Offering staff (staff):** section on `/app/offerings/[offeringId]` (staff only) listing staff (name/email/staff_role) and add-by-email + role (`teacher`/`ta`) + remove. Gated `academic.manage_offering` (RLS policy `offering_staff_manage` exists) + server checks; resolve profile within caller's university only; block duplicates; guard against removing the last staff row or yourself when sole staff; `staff_role` from the chosen role.
- DB: additive migration only if needed for policies/unique index (e.g., unique `(offering_id, profile_id)` if no conflict; otherwise check in action). pgTAP + unit/e2e integration; registry delta if new RPCs.
- Out: departments UI, section-level staff, bulk staff import.
- Exit: Spring 2027 term creatable in UI; co-TA added and can open/manage the offering; tests green; merged + pushed.

### W1-A - Marks objections (Hassan, D3 + D5, 2.0 VD) - T-A008, features 4.1-4.3

Load: `docs/08-delivery/lane-a/tasks/t-a008-objections-and-atomic-mark-resolution.md`, `docs/01-product/modules/marks-objections.md`, DB schema/rls/functions `marks-objections.sql`, `marks` schema/rls from core-academics.

Scope:
- Migration (lane `a_`): `objections`, `objection_messages` (docs schema; statuses CHECK `open|under_review|resolved|rejected` per registry; created_by etc.), indexes, touch triggers, RLS enabled+forced:
  - Student: select own objections/threads; insert objection only for own released mark(s) in an enrolled section; read own thread.
  - Offering staff (staff row + `objection.manage_assigned` as appropriate): read/insert messages/update status for their offering's marks; assigned TA sees theirs; platform admin read.
  - No cross-tenant access; students never see other students' objections.
- RPCs (private + public wrappers per D-k, `search_path=''`, authz inside): `create_objection` (validates mark ownership + released visibility; reason length; optional attachment URL http/https; status `open`; audit optional), `add_objection_message` (participants only), `set_objection_status` (valid transitions; `objection.status.changed` audit), `change_mark_from_objection` (per docs function: locks mark, updates score, inserts `mark_history` old->new with reason + source `objection`, writes `audit_log mark.changed`, sets objection `resolved`; all in one transaction). List/detail read function(s) for staff inbox and student view (allowlisted payloads).
- Contracts/actions: zod validation + typed server actions + stable error mapping.
- UI:
  - Student: "Raise objection" action on released mark rows in the marksheet view (+ my objections list/thread showing status/replies; resolved outcome visible; attachment link optional).
  - TA: objections inbox under `/app` (e.g. `/app/objections`) filtered to staffed offerings, status + offering filters, detail thread with reply box, status controls (`under_review`, `resolved`, `rejected`), "Resolve and update mark" flow (new score + reason; confirmation; calls audited RPC).
  - Both mobile-first, accessible labels/status announcements.
- Tests: vitest (contracts/validation/error map); pgTAP new file (own mark only, non-enrolled denied, other student denied, cross-tenant denied, staff reply/resolve allowed, mark change audited in mark_history + audit_log, atomic failure leaves nothing); e2e journey (student raises -> TA replies -> resolves with mark change -> student sees updated released mark + status).
- Flag: new `objections.enabled` default OFF (registry delta + migration row); pages/list RPCs fail closed when OFF; flip ON at D15.
- Docs: SYMBOL_REGISTRY delta (tables already listed; add RPCs, flag, audit/notification keys), TRACEABILITY 4.1-4.3, README phase log.
- Exit: full journey green locally; merged; cloud migration pushed.

### W1-B - Coursework and link submissions (Zohaib, D4 + D6 + D8 half, 2.5 VD) - T-A010, features 6.1-6.4

Load: `docs/08-delivery/lane-a/tasks/t-a010-coursework-and-link-submissions.md`, `docs/01-product/modules/coursework.md`, schema/rls docs `coursework.sql`.

Scope:
- Migration (lane `a_`): `assignments` (offering_id, title, description_html, deadline timestamptz nullable, rubric), `assignment_guides` (assignment_id, body_html, publication_state), `submissions` (assignment_id, student_id, link_url, submitted_at server-set, is_late boolean, review_status, feedback), `course_info_pages` (offering_id, body_html, grading_policy). Tenant composite FKs, tenant-leading indexes, RLS enabled+forced, touch triggers. Add unique `(university_id, assignment_id, student_id)` for one submission per student (confirm docs intent; "submissions as gateway" allows resubmission -> implement as upsert on same row). Check constraints on review_status values (registry/lookup) and deadline index.
- RLS: offering staff + `coursework.manage` manage assignments/guides/course info + read all submissions in their offering; enrolled students in the offering's sections read assignments/guides(published)/course info + own submission only; no cross-tenant.
- RPCs (private + wrappers): `submit_coursework_link` (validates enrollment, http/https URL, assignment belongs to enrolled offering, sets `submitted_at = now()`, computes `is_late` vs deadline server-side, upsert own submission, idempotent-ish), `review_submission` (staff of offering + `coursework.manage`: set review_status + feedback; audit/registry event if used), guide/course-info writes if not simple RLS. Staff writes via RLS or RPC - choose one consistent path and test it.
- Contracts/actions: zod (URL, lengths, deadline conversions from Asia/Karachi inputs like existing date fields), error map.
- UI (gated by existing `coursework.enabled` flag, default OFF):
  - TA: Coursework section/tab on the offering page: create/edit/delete assignment (title, description (sanitized), deadline PKT, rubric, guide), view submissions per assignment (student, link, submitted_at, late badge, review_status, feedback) + set review status/feedback; course info page editor/render.
  - Student: coursework list on offering page + assignment detail (deadline, rubric, guide); submit/replace link; own status/late/feedback; course info shown on offering page.
  - Keep existing offering page layout intact; use section/tab pattern that scales; mobile-first.
- Tests: pgTAP (staff manage own offering allowed, non-staff student denied management, student submits own only, cross-student/cross-tenant denied, late flag computed server-side for past deadline, unique upsert); vitest validation/late logic; e2e journey (TA creates assignment with past/future deadline -> student submits -> late flag correct -> TA reviews -> student sees feedback).
- Docs: registry delta if new RPCs/symbols; TRACEABILITY 6.1-6.4; README phase log.
- Out: file uploads (never), marks integration for assignment grades, public guides pages, messaging.
- Exit: full journey green locally; merged; cloud migration pushed.

### W1-C - Notifications: in-app inbox + email (Hassan, D7 + D9, 2.0 VD) - 13.1 subset

Load: `docs/08-delivery/lane-a/tasks/t-a012-notifications-and-pwa.md` (subset), `docs/01-product/modules/notifications-mobile.md`, schema/rls docs `notifications-mobile.sql`, SYMBOL_REGISTRY event names.

Scope:
- Migration (lane `a_`): `notification_events` (recipient_id/profile, event_key, payload jsonb, dedupe_key, tenant scope), `notification_deliveries` (event_id, channel `in_app|email`, status, attempts), `notification_preferences` (profile_id, channel/category enabled), `email_log` (delivery_id, provider id, status). Skip `push_subscriptions`/`outbox_jobs`/`dead_letters` this cycle (no worker/push; document deviation in registry/README). RLS: recipients read own events/deliveries/prefs only; writes via definer RPC/helper.
- RPCs (private + wrappers): `emit_notification` (idempotent on `(university_id, recipient_id, dedupe_key)`; inserts event + in-app delivery; respects flag), `list_my_notifications` (bounded, unread count), `mark_notification_read`, `mark_all_notifications_read`, `set_notification_preference`.
- Event emission hooks (call after successful mutation; errors caught/logged and never fail the business action): use registered keys `announcement.published`, `mark.published`, `objection.status.changed`, `submission.reviewed`, plus `booking.*`/`objection.created`/`objection.replied` only after a registry delta. Hooked places: announcement create (academics action), marks release action/RPC, booking create/switch/staff-move/cancel actions, objection create/reply/status (W1-A), optional coursework submission review (W1-B) if trivial.
- UI: notification bell + unread count in app shell/header linking to `/app/notifications`; inbox list (newest first, mark read, mark all read, deep links to target routes); preferences toggles (in-app always on, email on/off; categories if cheap); i18n. No realtime needed (refresh on navigation).
- Email (D9): install `resend` (first new dependency; deferred package per README); server-only adapter behind interface with mock for tests; `RESEND_API_KEY` + from address via env; HTML/text templates for the event keys above; write `email_log`/delivery status; failures logged without throwing; no retry worker (best-effort). If Resend sender is not verified, keep `notifications.email.enabled` OFF and ship in-app only.
- Flags: new `notifications.enabled` (in-app) + `notifications.email.enabled` (registry delta + migration rows, default OFF); `notifications.push.enabled` stays OFF. Pages/actions fail closed when OFF.
- Tests: pgTAP (recipient isolation, cross-tenant denied, dedupe uniqueness, prefs); vitest (payload/dedupe/template/adapter mock); e2e/integration (existing action -> inbox row for correct user; mark read; email mock called once).
- Docs: registry delta (RPCs, flags, event keys, audit if any); TRACEABILITY 13.1 subset; README phase log.
- Out: push/PWA, cron reminders, outbox retries/DLQ, messaging/email digests.
- Exit: key events produce inbox rows and gated email; tests green; merged; cloud migration pushed.

### W1-D - Calendar + timetable + ICS subscribe (Zohaib, D8 half + D10, 1.5 VD) - T-A011 partial (7.1)

Load: `docs/08-delivery/lane-a/tasks/t-a011-timetable-and-calendar-tokens.md`, `docs/01-product/modules/timetable-calendar.md`, schema docs `timetable-calendar.sql`, `src/lib/time-format.ts` patterns.

Scope:
- Migration (lane `a_`): `timetable_entries` (profile_id, title, starts_at, ends_at, recurrence_rule nullable), `calendar_tokens` (profile_id, token_hash unique, expires_at, revoked_at). Skip `course_meetings` this cycle (classes = personal timetable entries; document deviation).
- RLS/RPCs: owner-only CRUD for entries (zod validated; starts < ends; title length); token issue/rotate/revoke RPC (store hash only, e.g. sha256 of random token; return raw token once); token lookup via definer function for the ICS route (unauthenticated fetch by token hash, only that user's events, no other PII; fail closed on invalid/revoked; no cross-tenant leak).
- UI: replace `/app/calendar` `UnderConstruction` with real calendar (agenda + simple month grid; `Asia/Karachi` display, UTC storage; no new date libs - `Intl`/existing helpers). Sections/sources: (a) my booked evaluation slots (period + slot time, course, location, evaluator if already visible to that student), (b) coursework deadlines for my enrolled offerings when `coursework.enabled`, (c) my personal timetable entries (add/edit/delete). "Add to calendar" panel: copyable subscribe URL + `.ics` download link + rotate/revoke token. Gated by `calendar.enabled` flag (default OFF; nav item hidden/shown accordingly).
- ICS route: public GET route handler returning `text/calendar; charset=utf-8` (`BEGIN:VCALENDAR`... `VEVENT`s with UID, DTSTAMP, UTC DTSTART/DTEND, SUMMARY, optional LOCATION; proper line folding/escaping; `Cache-Control: no-store`). Read `node_modules/next/dist/docs/` for Next 16 route handler params (`await params`) before coding.
- Tests: vitest (ICS escaping/folding/token hashing/aggregation logic); pgTAP (own entries only, cross-user/tenant denied, token issue/revoke/lookup); e2e (create entry -> appears on calendar -> ICS fetch contains it; flag-off hides feature).
- Docs: registry delta for new RPCs/flags if any (flags `calendar.enabled` exists); TRACEABILITY 7.1; README phase log.
- Out: course meeting schedules, mutual free/busy, RRULE UI, email/push reminders.
- Exit: calendar + valid ICS local; tests green; merged + pushed.

### W2-A - Public SEO calculators + SEO basics (Hassan, D11 + D13 half, 1.5 VD) - T-B004, 11.3/11.5

Load: `docs/08-delivery/lane-b/tasks/t-b004-seo-calculator-release.md`, `docs/06-growth-and-ads/calculators-spec.md`, `docs/05-frontend/seo-master-spec.md`, existing public pages + `src/features/ads/public-surface.ts` / adsterra path config.

Scope:
- `src/features/calculators/` pure functions + tests from the spec table: GPA/CGPA (credit-weighted, explicit repeat/withdrawal note), FAST-style absolute/relative grade (relative suppresses cohort-derived output below k; no identity data; explicit thresholds), finals-needed (weight 0 error, target already met -> 0, impossible case surfaced), attendance (held=0 undefined; threshold 0-100; max future absences). Rounding half-up; reset; malformed input errors. Share links encode only non-sensitive inputs in query; result-state URLs noindex + canonical to base.
- Public pages (`(public)` route group): hub `/calculators` + `/calculators/gpa-cgpa`, `/calculators/fast-grading`, `/calculators/finals-needed`, `/calculators/attendance` (registered public prefix `/calculators/*`). Client components, accessible (labels/errors), mobile-first, unique title/description, canonical, internal links, explain assumptions + "not affiliated with any university" note. Mount existing consent/kill-gated public ad units on these pages only if the existing public ad path allowlist can be extended without touching flags/hosts/consent (never change ads flags; if risky, skip ad mounting this cycle and note it).
- SEO basics: `src/app/sitemap.ts` (public URLs only, never `/app|/auth|/admin`; include legal + calculators + landing), `src/app/robots.ts` (allow public, disallow private areas, point to sitemap), shared metadata helper; JSON-LD optional if time.
- Tests: vitest formula vectors + edge cases; e2e/public smoke (calculator renders without login, share link round-trips non-sensitive inputs, canonical/meta present, sitemap/robots contain/dissallow the right paths); lint/typecheck touched files; build passes (Next 16 metadata route docs in `node_modules/next/dist/docs/`).
- Docs: registry delta only if new symbols/audit events; TRACEABILITY 11.3/11.5; README phase log.
- Out: public catalog/assignment guides/blog/help content (11.2), WhatsApp share buttons (11.6), analytics events, PWA.
- Exit: calculators + sitemap/robots live locally; tests green; merged.

### W0-C - Profile page + nav/copy cleanup (Zohaib, D12 half, 0.5 VD) - 1.4, 15.2

Scope:
- Replace `/app/profile` stub: show/display name, email, roll_no, active roles, enrolled sections/offerings; edit display name, roll_no, linkedin_url, github_url + `linkedin_public`/`github_public` opt-in toggles. DB: add self-update policy/RPC restricted to own row and allowlisted columns (profiles currently only admin + manage read) - additive migration if needed; never allow changing university/email/roles via this path. Public links shown only if the toggle is on (no public profile pages this cycle).
- Nav: mobile bottom nav shows 5 real destinations (e.g., Dashboard, Courses, Projects, Bookings, Profile); remove Messages from nav until built (route may stay as placeholder); Calendar nav active with W1-D; ensure bell/inbox entry from W1-C; add Admin link for platform admins in header/sidebar if trivial; no dead `UnderConstruction` links visible.
- Copy: fix landing trust copy (L14) to match the live in-app ads policy; tidy stale wording (do not touch ads mechanics).
- Tests: pgTAP for self-update RPC/policy; e2e/nav smoke at 360px (no horizontal scroll; links resolve; profile edit saved).
- Exit: profile + nav + copy done; merged.

### W3 - Reserve, hardening, release prep (H 0.5 D13; Z 0.5 D12 + 1.0 D14; D15 joint)

- **H D13 (0.5):** Next.js security upgrade (`next upgrade --agent=security` or bump to patched 16.x per README watch list) + targeted lint/typecheck/vitest/build; README status/phase log catch-up; TRACEABILITY/registry verification; fix list.
- **Z D12 (0.5):** regression coverage for Tier-0 (admin actions, terms/staff) if gaps remain; e2e/pgTAP fixes; small polish.
- **Z D14 (1.0):** pre-release ops + docs:
  - Reconcile `supabase migration list --linked`; backup cloud; push any pending repo migrations in order; verify schema.
  - Verify Resend sender/domain; verify Render env/health; confirm keep-alive monitor state (ADR-012) and uptime settings; confirm ads flags unchanged (still ON).
  - Create `Spring 2027` term (and any real terms/courses the owner wants) through the new admin UI in production.
  - Hosted smoke on cloud (see D15 checklist items that are safe to pre-run).
  - Update `USER_GUIDE_STUDENT.md` and `USER_GUIDE_TA.md` (they predate Projects, evaluator booking, and this cycle's features), README phase log, and a short release-notes/runbook note (flag flip SQL, rollback steps).
- **D15 joint:** release gate (section 12).

---

## 7. Feature flags and activation plan

| Capability | Flag(s) | Default in migration | Activated when |
|---|---|---|---|
| Marks objections | `objections.enabled` (new) | OFF | D15 after objections e2e + cloud smoke |
| Coursework | `coursework.enabled` (existing seed row) | OFF | D15 after coursework e2e + cloud smoke |
| Notifications in-app | `notifications.enabled` (new) | OFF | D15 |
| Notifications email | `notifications.email.enabled` (new) | OFF | D15 only if Resend sender verified; otherwise stays OFF |
| Calendar/ICS | `calendar.enabled` (existing seed row) | OFF | D15 after calendar/ICS smoke |
| Push | `notifications.push.enabled` (existing) | OFF | Never this cycle |
| Calculators/SEO | none (public static pages) | live on deploy | on merge |
| Tier-0 (admin, terms, staff, profile) | none - must be live immediately | live on deploy | on merge |

Rules:
- Every gated page/action checks the flag server-side; when OFF: page renders safe not-found/empty state, no queries to new tables; nav entries hidden; server actions reject.
- Activation: ops SQL updates `feature_flags.enabled = true` for the new tenant rows (document exact statements in the release note; no secrets). After activation, update `supabase/seed.sql` flags to match production (mirroring the ads-activation precedent) in a small docs/seed commit so `pnpm db:reset` stays live.
- Existing ads flags/config must not be changed at any point.

---

## 8. Quality gates and commands (per day, low-RAM aware)

Run what the day's change touches; full gates at D15/CI. Never claim a test passed without running it.

| Check | Command | When |
|---|---|---|
| Lint changed files | `pnpm exec eslint <paths>` (full `pnpm lint` at D15) | every code day |
| Typecheck | `pnpm exec tsc --noEmit` only when types changed; `pnpm typecheck` at D15 | migration/type changes, D15 |
| Regenerate DB types | `pnpm db:types` after every migration (verify file not truncated: stack must be up) | every migration |
| Unit tests | `pnpm test` (full vitest is fast) or `pnpm exec vitest run <file>` | every day |
| DB/RLS tests | `pnpm test:db` (local Supabase must be up; new pgTAP file for each module) | every module/migration day, D15 full |
| Targeted e2e | `pnpm exec playwright test e2e/<spec> --workers=1` | feature exit day, D15 critical specs |
| Build | `pnpm build` | feature exit (or rely on CI) and D15 |
| CI | PR pipeline: lint, typecheck, unit, build, migration lint, secret guard, db reset + pgTAP, e2e | every PR; merge only when green |

Low-RAM reminders: start Docker/local Supabase only when needed; stop when done (`pnpm exec supabase stop`); never run two heavy processes at once; no dev server unless needed; heavy Playwright specs run one at a time with `--workers=1`.

---

## 9. Daily handoff, merge, and tracking protocol

1. **Start of day:** `git fetch origin`; switch to your branch (`hassan-dev` / `zohaib-dev`); merge/rebase latest `main`; read the previous owner's handoff note (tracker below) and this plan's day entry.
2. Work in small conventional commits (per AGENTS.md); stage explicit paths; `git diff --staged` before commit (no secrets); pre-commit lint-staged runs.
3. **End of day (before stopping):**
   - Run the day's gates (section 8).
   - Commit + push your branch; open/merge PR to `main` only when CI is green (small PRs; cross-lane review where touching shared paths).
   - If the day added a migration: apply it to cloud **same day** under section 4 rules (backup first, CLI only, verify), then smoke `/api/health` + the affected route.
   - Update the Execution Tracker below (status + date) and add a 3-line handoff note: `Done / Next / Blockers`.
   - Revert any local debug artifacts; stop Docker/Supabase; free RAM.
4. **Conflict hotspots:** `messages/en.json`, `README.md`, `src/lib/supabase/database.types.ts`, nav/layout files. Because only one owner works per day, always pull `main` first; regenerate types rather than hand-merging; keep i18n keys grouped.

---

## 10. External / owner dependencies (non-code)

- Cloud Supabase linked CLI access + backup before pre-flight and D14 pushes.
- Resend sender/domain verified + valid `RESEND_API_KEY` before D9 (otherwise email flag stays OFF).
- Render dashboard env intact; service auto-deploys `main`; check `/api/health` after merges.
- Keep-alive/uptime monitor state verified before semester (ADR-012; blocked-target item from README).
- After release: submit sitemap in Google Search Console (optional, owner).
- Real `Spring 2027` term/courses created before classes start (via new admin Terms UI; owners).

---

## 11. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Cloud migration drift (post-Nov-6 migrations not applied / history) | Pre-flight reconcile + backup; same-day pushes; D14 verification; additive-only migrations |
| `main` merged before its migration is on cloud | Same-day cloud push rule; flags OFF by default; pages never query new tables when flag OFF |
| Shared-file merge conflicts (en.json, README, database.types.ts, nav) | Alternate-day single-writer; pull main first; regenerate types; small daily PRs |
| Resend sender not verified | In-app inbox ships independently; email flag stays OFF with graceful no-op |
| Low-RAM machine slows tests | Targeted tests per day; stop Docker when idle; isolated e2e `--workers=1`; rely on CI |
| Next.js 16 API surprises (metadata routes, route handlers) | Read `node_modules/next/dist/docs/` before writing; follow existing patterns |
| Notifications hooks slow/break existing actions | Emit after success via safe helper that catches/logs; dedupe keys; regression tests for booking/marks/announcements |
| Scope slip | Descope ladder (section 3); reserve days D12-D14; D15 buffer |
| Ads accidentally affected | No changes to ads flags/config/CSP hosts; ads safety spec stays green; verify after release |
| Secret leakage | Explicit staging + `git diff --staged`; CI secret guard; no ops SQL with secrets in repo |
| Flaky e2e under load | Isolated runs and CI; re-run before investigating; log in README watch list |

---

## 12. Day 15 release gate checklist (joint)

- [ ] All selected work packages complete, merged to `main`; CI green on the final commit; feature freeze declared.
- [ ] Local verification: clean `pnpm exec supabase db reset`; full pgTAP (`pnpm test:db`); full vitest (`pnpm test`); `pnpm typecheck`; `pnpm lint`; `pnpm build`; critical Playwright specs `--workers=1` (existing + new: admin activation, objections journey, coursework journey, calendar/ICS, calculators smoke; ads safety unchanged).
- [ ] Cloud Supabase: `supabase migration list --linked` matches repo; backup exists; seed unchanged run; flags state verified (new features ON per section 7, ads ON, push OFF).
- [ ] Render: latest `main` deployed; `/api/health` 200; sign-in with Google works; `/robots.txt` + `/sitemap.xml` respond correctly; `/auth/*` has zero ad markup; `/app` ads still present as before.
- [ ] Production smoke with a test student + test TA: admin approve membership + assign role; create/view Spring 2027 term; offering staff add/remove; raise objection + TA resolve; coursework assignment + student link submit + review; notification appears in inbox; calendar shows events + ICS URL returns valid calendar; calculators load without login.
- [ ] Guides/docs updated: README current status + phase log, USER_GUIDE_STUDENT/TA, TRACEABILITY, SYMBOL_REGISTRY deltas; release note with flag activation SQL and rollback plan.
- [ ] Rollback path recorded: flags OFF (immediate) + `git revert` the merge commit(s); additive migrations can remain (no destructive rollback needed).
- [ ] Handoff note posted: what shipped, how to operate (flag flips, term creation), known issues, who to call.
- [ ] Post-release: only hotfixes until semester starts; monitor `/api/health`, ad rendering, and error logs during first days of use.

---

## 13. Execution tracker (update end of each day)

| Day | Date (2027) | Owner | Work package | Status | Handoff note (Done / Next / Blockers) |
|---|---|---|---|---|---|
| 1 | Jan 1 | Hassan | W0-A Admin actions | ☐ | |
| 2 | Jan 2 | Zohaib | W0-B Terms + staff | ☐ | |
| 3 | Jan 3 | Hassan | W1-A Objections pt 1 | ☐ | |
| 4 | Jan 4 | Zohaib | W1-B Coursework pt 1 | ☐ | |
| 5 | Jan 5 | Hassan | W1-A Objections pt 2 | ☐ | |
| 6 | Jan 6 | Zohaib | W1-B Coursework pt 2 | ☐ | |
| 7 | Jan 7 | Hassan | W1-C Notifications pt 1 | ☐ | |
| 8 | Jan 8 | Zohaib | W1-B Coursework pt 3 + W1-D Calendar pt 1 | ☐ | |
| 9 | Jan 9 | Hassan | W1-C Notifications pt 2 | ☐ | |
| 10 | Jan 10 | Zohaib | W1-D Calendar pt 2 | ☐ | |
| 11 | Jan 11 | Hassan | W2-A Calculators pt 1 | ☐ | |
| 12 | Jan 12 | Zohaib | W0-C Profile + nav/copy + reserve | ☐ | |
| 13 | Jan 13 | Hassan | W2-A Calculators pt 2 + reserve (feature freeze) | ☐ | |
| 14 | Jan 14 | Zohaib | W3 Ops + docs | ☐ | |
| 15 | Jan 15 | Joint | Release gate + flag activation | ☐ | |

---

## 14. Out of scope this cycle (do not start)

- Messaging (5.x / T-A009), booking swaps/waitlist/peer chat/reminders (T-A007), teacher/TA reviews (8.1-8.2, 9.x), chatbot (12.x), PWA push/offline (T-A012 push part), visit analytics/revenue share/payouts (10.7-10.9 / T-B005-T-B006), TA eligibility/tools (8.3-8.5 / T-B009 / T-B011), public course catalog/blog/guides (11.2), WhatsApp share (11.6), admin flags/audit/moderation UI (T-B008), mutual free/busy (7.2), course_meetings schedule.
- Any change to ads flags/placements/networks/kill switches; disabling ads; new ad hosts.
- Any destructive DB change, dashboard SQL, or direct production data edits beyond documented ops/seed.
- Full re-architecture, ORM adoption, heavy new dependencies (only `resend` is added).

---

## 15. References

- Product feature sketch: `docs/NOT_FOR_DEV/features.md`
- Decisions/registry/traceability: `docs/DECISIONS.md`, `docs/SYMBOL_REGISTRY.md`, `docs/TRACEABILITY.md`
- Agent rules: `docs/09-ai-agent-setup/AGENTS.md`, `AGENTS.md` (root)
- Living status + ops: `README.md` (hosting, cloud Supabase, watch list, phase log)
- Known limitations: `curr_plan_limitations.md` (L1-L15)
- Module contracts: `docs/01-product/modules/*.md`, `docs/03-database/{schema,rls,functions}/*.sql`, task cards under `docs/08-delivery/`
- Calculators: `docs/06-growth-and-ads/calculators-spec.md`, `docs/05-frontend/seo-master-spec.md`
- Projects guide (already shipped): `docs/01-product/guides/projects-user-guide.md`
