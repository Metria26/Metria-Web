-- ============================================================================
-- Migration: 20270101120000_c_course_section_model
--
-- D1 extension: single-owner Course/Section model + full Offering -> Course rename.
-- Approved plan: plan-d1.md; decision: docs/DECISIONS.md ADR-014; registry delta:
-- docs/SYMBOL_REGISTRY.md 2027-01-01 D1 extension.
--
-- DESTRUCTIVE RENAME + DATA MIGRATION (approved exception to additive-only):
--   old catalog public.courses              -> public.course_catalog (legacy/archive)
--   public.course_offerings                  -> public.courses (term-scoped Course)
--   new courses.owner_profile_id             -> single owner TA/Teacher (backfilled)
--   public.offering_staff                    -> dropped
--   offering_id columns/params/payload keys  -> course_id
--   permissions/RPCs/functions/policies      -> course/owner names
--
-- Rollback: restore the pre-migration cloud snapshot/rollback SQL captured under
-- %TEMP%\opencode, then redeploy the previous Render commit. Do not run this
-- migration without a fresh snapshot and a coordinated app deploy.
--
-- Preflight already verified on cloud (2027-01-01):
--   - 6 course_offerings, 7 catalog courses, 8 offering_staff rows, 8 sections,
--     38 assessments, 4 evaluation periods, 5 project dashboards.
--   - CS301-F26 has 3 eligible TA staff rows; deterministic tie-break picks the
--     earliest eligible staff row by (created_at, id): 808c0785-... (ta).
--   - no duplicate (university_id, term_id, offering_code);
--     page_visits_raw is empty; role_assignments.offering_id/section_id unused.
-- ============================================================================

-- 0. Preflight assertions (abort atomically before any rename).
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.course_offerings
    GROUP BY university_id, term_id, offering_code
    HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'preflight_failed: duplicate (university_id, term_id, offering_code)';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.course_offerings co
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.offering_staff os
      JOIN public.profiles pr ON pr.id = os.profile_id AND pr.university_id = os.university_id
      JOIN public.university_memberships um
        ON um.university_id = os.university_id AND um.profile_id = os.profile_id AND um.status = 'active'
      JOIN public.role_assignments ra
        ON ra.university_id = os.university_id AND ra.profile_id = os.profile_id AND ra.revoked_at IS NULL
      JOIN public.roles r
        ON r.id = ra.role_id AND r.university_id = ra.university_id AND lower(r.name) IN ('ta', 'teacher')
      WHERE os.offering_id = co.id
        AND os.university_id = co.university_id
        AND pr.deleted_at IS NULL
    )
    AND NOT (
      co.created_by IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.profiles pr
        JOIN public.university_memberships um
          ON um.university_id = pr.university_id AND um.profile_id = pr.id AND um.status = 'active'
        JOIN public.role_assignments ra
          ON ra.university_id = pr.university_id AND ra.profile_id = pr.id AND ra.revoked_at IS NULL
        JOIN public.roles r
          ON r.id = ra.role_id AND r.university_id = ra.university_id AND lower(r.name) IN ('ta', 'teacher')
        WHERE pr.id = co.created_by
          AND pr.university_id = co.university_id
          AND pr.deleted_at IS NULL
      )
    )
  ) THEN
    RAISE EXCEPTION 'preflight_failed: an offering has no eligible active TA/Teacher owner candidate';
  END IF;
END $$;

-- 1. Drop all policies that reference old helpers/tables/columns/permission keys.
DROP POLICY IF EXISTS announcements_staff_insert ON public.announcements;
DROP POLICY IF EXISTS announcements_staff_read ON public.announcements;
DROP POLICY IF EXISTS assessments_manage ON public.assessments;
DROP POLICY IF EXISTS assessments_member_read ON public.assessments;
DROP POLICY IF EXISTS bookings_staff_read ON public.bookings;
DROP POLICY IF EXISTS course_offerings_manage ON public.course_offerings;
DROP POLICY IF EXISTS course_offerings_member_read ON public.course_offerings;
DROP POLICY IF EXISTS course_offerings_tenant_access ON public.course_offerings;
DROP POLICY IF EXISTS courses_manage ON public.courses;
DROP POLICY IF EXISTS courses_member_read ON public.courses;
DROP POLICY IF EXISTS courses_tenant_access ON public.courses;
DROP POLICY IF EXISTS departments_manage ON public.departments;
DROP POLICY IF EXISTS enrollment_invites_manage ON public.enrollment_invites;
DROP POLICY IF EXISTS enrollments_manage ON public.enrollments;
DROP POLICY IF EXISTS evaluation_period_evaluators_staff_all ON public.evaluation_period_evaluators;
DROP POLICY IF EXISTS evaluation_periods_read ON public.evaluation_periods;
DROP POLICY IF EXISTS evaluation_periods_staff_delete ON public.evaluation_periods;
DROP POLICY IF EXISTS evaluation_periods_staff_insert ON public.evaluation_periods;
DROP POLICY IF EXISTS evaluation_periods_staff_update ON public.evaluation_periods;
DROP POLICY IF EXISTS grading_scales_manage ON public.grading_scales;
DROP POLICY IF EXISTS import_batches_staff_insert ON public.import_batches;
DROP POLICY IF EXISTS import_batches_staff_read ON public.import_batches;
DROP POLICY IF EXISTS import_batches_staff_update ON public.import_batches;
DROP POLICY IF EXISTS import_rows_staff_insert ON public.import_rows;
DROP POLICY IF EXISTS import_rows_staff_read ON public.import_rows;
DROP POLICY IF EXISTS import_rows_staff_update ON public.import_rows;
DROP POLICY IF EXISTS mark_history_staff_read ON public.mark_history;
DROP POLICY IF EXISTS marks_staff_insert ON public.marks;
DROP POLICY IF EXISTS marks_staff_read ON public.marks;
DROP POLICY IF EXISTS marks_staff_update ON public.marks;
DROP POLICY IF EXISTS offering_staff_manage ON public.offering_staff;
DROP POLICY IF EXISTS offering_staff_tenant_access ON public.offering_staff;
DROP POLICY IF EXISTS profiles_manage_read ON public.profiles;
DROP POLICY IF EXISTS project_dashboards_manage ON public.project_dashboards;
DROP POLICY IF EXISTS sections_manage ON public.sections;
DROP POLICY IF EXISTS slot_seats_staff_read ON public.slot_seats;
DROP POLICY IF EXISTS slots_read ON public.slots;
DROP POLICY IF EXISTS slots_staff_delete ON public.slots;
DROP POLICY IF EXISTS slots_staff_insert ON public.slots;
DROP POLICY IF EXISTS slots_staff_update ON public.slots;
DROP POLICY IF EXISTS terms_manage ON public.terms;

-- 2. Rename old catalog -> course_catalog; course_offerings -> courses.
ALTER TABLE public.courses RENAME TO course_catalog;
ALTER TRIGGER courses_touch ON public.course_catalog RENAME TO course_catalog_touch;
ALTER FUNCTION private.touch_courses() RENAME TO touch_course_catalog;

ALTER TABLE public.course_offerings RENAME TO courses;
ALTER TRIGGER course_offerings_touch ON public.courses RENAME TO courses_touch;
ALTER FUNCTION private.touch_course_offerings() RENAME TO touch_courses;

-- Rename old catalog constraints/indexes out of the courses_* namespace first.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.course_catalog'::regclass AND conname LIKE 'courses_%'
  LOOP
    EXECUTE format('ALTER TABLE public.course_catalog RENAME CONSTRAINT %I TO %I', r.conname, replace(r.conname, 'courses_', 'course_catalog_'));
  END LOOP;
  FOR r IN
    SELECT indexname FROM pg_indexes
    WHERE schemaname = 'public' AND tablename = 'course_catalog' AND indexname LIKE 'courses_%'
  LOOP
    EXECUTE format('ALTER INDEX public.%I RENAME TO %I', r.indexname, replace(r.indexname, 'courses_', 'course_catalog_'));
  END LOOP;
END $$;

-- Rename new Courses constraints/indexes from course_offerings_* -> courses_*.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT conname FROM pg_constraint
    WHERE conrelid = 'public.courses'::regclass AND conname LIKE 'course_offerings_%'
  LOOP
    EXECUTE format('ALTER TABLE public.courses RENAME CONSTRAINT %I TO %I', r.conname, replace(r.conname, 'course_offerings_', 'courses_'));
  END LOOP;
  FOR r IN
    SELECT indexname FROM pg_indexes
    WHERE schemaname = 'public' AND tablename = 'courses' AND indexname LIKE 'course_offerings_%'
  LOOP
    EXECUTE format('ALTER INDEX public.%I RENAME TO %I', r.indexname, replace(r.indexname, 'course_offerings_', 'courses_'));
  END LOOP;
END $$;

-- Rename child columns / indexes / constraints.
ALTER TABLE public.sections RENAME COLUMN offering_id TO course_id;
ALTER TABLE public.sections RENAME CONSTRAINT sections_offering_id_tenant_fk TO sections_course_id_tenant_fk;

ALTER TABLE public.assessments RENAME COLUMN offering_id TO course_id;
ALTER TABLE public.assessments RENAME CONSTRAINT assessments_offering_id_tenant_fk TO assessments_course_id_tenant_fk;

ALTER TABLE public.evaluation_periods RENAME COLUMN offering_id TO course_id;
ALTER TABLE public.evaluation_periods RENAME CONSTRAINT evaluation_periods_offering_id_tenant_fk TO evaluation_periods_course_id_tenant_fk;

ALTER TABLE public.project_dashboards RENAME COLUMN offering_id TO course_id;
ALTER TABLE public.project_dashboards RENAME CONSTRAINT project_dashboards_offering_id_tenant_fk TO project_dashboards_course_id_tenant_fk;
ALTER INDEX public.project_dashboards_offering_idx RENAME TO project_dashboards_course_idx;

-- page_visits_raw had both catalog course_id (unused/empty) and offering_id.
-- Drop the empty catalog reference and promote offering_id -> course_id.
ALTER TABLE public.page_visits_raw DROP COLUMN IF EXISTS course_id;
ALTER TABLE public.page_visits_raw RENAME COLUMN offering_id TO course_id;

-- Scoped role assignment columns were unused; the Course owner column is the
-- single staff source of truth.
ALTER TABLE public.role_assignments DROP COLUMN IF EXISTS offering_id;
ALTER TABLE public.role_assignments DROP COLUMN IF EXISTS section_id;

-- 3. Add direct Course metadata + single owner, backfill from old catalog/staff.
ALTER TABLE public.courses ADD COLUMN owner_profile_id uuid;
ALTER TABLE public.courses ADD COLUMN title text;
ALTER TABLE public.courses ADD COLUMN description text NOT NULL DEFAULT '';
ALTER TABLE public.courses ADD COLUMN department_id uuid;

UPDATE public.courses co
SET title = COALESCE(cc.title, co.offering_code),
    description = COALESCE(cc.description, ''),
    department_id = cc.department_id
FROM public.course_catalog cc
WHERE cc.id = co.course_id;

UPDATE public.courses co
SET owner_profile_id = COALESCE(
  (
    SELECT os.profile_id
    FROM public.offering_staff os
    JOIN public.profiles pr ON pr.id = os.profile_id AND pr.university_id = os.university_id AND pr.deleted_at IS NULL
    JOIN public.university_memberships um
      ON um.university_id = os.university_id AND um.profile_id = os.profile_id AND um.status = 'active'
    JOIN public.role_assignments ra
      ON ra.university_id = os.university_id AND ra.profile_id = os.profile_id AND ra.revoked_at IS NULL
    JOIN public.roles r
      ON r.id = ra.role_id AND r.university_id = ra.university_id AND lower(r.name) IN ('ta', 'teacher')
    WHERE os.offering_id = co.id
      AND os.university_id = co.university_id
    ORDER BY os.created_at ASC, os.id ASC
    LIMIT 1
  ),
  (
    SELECT co.created_by
    WHERE co.created_by IS NOT NULL
      AND EXISTS (
        SELECT 1
        FROM public.profiles pr
        JOIN public.university_memberships um
          ON um.university_id = pr.university_id AND um.profile_id = pr.id AND um.status = 'active'
        JOIN public.role_assignments ra
          ON ra.university_id = pr.university_id AND ra.profile_id = pr.id AND ra.revoked_at IS NULL
        JOIN public.roles r
          ON r.id = ra.role_id AND r.university_id = ra.university_id AND lower(r.name) IN ('ta', 'teacher')
        WHERE pr.id = co.created_by
          AND pr.university_id = co.university_id
          AND pr.deleted_at IS NULL
      )
  )
);

ALTER TABLE public.courses RENAME COLUMN offering_code TO code;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.courses WHERE owner_profile_id IS NULL OR title IS NULL OR code IS NULL) THEN
    RAISE EXCEPTION 'preflight_failed: owner/title/code backfill left null rows';
  END IF;
END $$;

ALTER TABLE public.courses DROP COLUMN course_id;
ALTER TABLE public.courses ALTER COLUMN owner_profile_id SET NOT NULL;
ALTER TABLE public.courses ALTER COLUMN title SET NOT NULL;

ALTER TABLE public.courses
  ADD CONSTRAINT courses_owner_profile_id_tenant_fk
  FOREIGN KEY (university_id, owner_profile_id) REFERENCES public.profiles(university_id, id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX courses_university_term_code_key ON public.courses(university_id, term_id, code);
CREATE INDEX courses_owner_idx ON public.courses(university_id, owner_profile_id);

-- Legacy catalog archive stays locked to platform-admin reads; no live member
-- read/write policy is recreated.
ALTER TABLE public.course_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.course_catalog FORCE ROW LEVEL SECURITY;

-- Retire offering_staff and its trigger function.
DROP TABLE public.offering_staff;
DROP FUNCTION IF EXISTS private.touch_offering_staff();

-- 4. Rename data values: permissions, page types, ad placement slot, role scope.
UPDATE public.permissions
SET key = 'academic.manage_course',
    description = 'Manage courses, sections and enrollment'
WHERE key = 'academic.manage_offering';
UPDATE public.permissions
SET key = 'academic.view_course_analytics',
    description = 'View course analytics'
WHERE key = 'academic.view_offering_analytics';

UPDATE public.page_types SET key = 'course' WHERE key = 'offering';
UPDATE public.ad_placements SET slot_key = 'course-inline' WHERE slot_key = 'offering-inline';
UPDATE public.page_visits_raw SET page_type = 'course' WHERE page_type = 'offering';
UPDATE public.page_visits_daily SET page_type = 'course' WHERE page_type = 'offering';
UPDATE public.attribution_rules SET page_type = 'course' WHERE page_type = 'offering';

ALTER TABLE public.roles DROP CONSTRAINT roles_scope_check;
ALTER TABLE public.roles
  ADD CONSTRAINT roles_scope_check CHECK (scope = ANY (ARRAY['university'::text, 'course'::text]));

-- 5. Drop affected old functions/wrappers (renames or parameter-name changes
--    require DROP + CREATE; CREATE OR REPLACE cannot rename input parameters).
DROP FUNCTION IF EXISTS public.offering_analytics(uuid);
DROP FUNCTION IF EXISTS public.offering_marksheet(uuid);
DROP FUNCTION IF EXISTS public.delete_course_offering(uuid, boolean);
DROP FUNCTION IF EXISTS public.create_period_with_evaluators(uuid, uuid, uuid, text, timestamptz, timestamptz, integer, jsonb);
DROP FUNCTION IF EXISTS public.create_project_dashboard(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text);

DROP FUNCTION IF EXISTS private.offering_analytics(uuid);
DROP FUNCTION IF EXISTS private.offering_marksheet(uuid);
DROP FUNCTION IF EXISTS private.delete_course_offering(uuid, boolean);
DROP FUNCTION IF EXISTS private.is_offering_staff(uuid);
DROP FUNCTION IF EXISTS private.is_offering_enrolled(uuid);
DROP FUNCTION IF EXISTS private.assert_offering_delete_permission(uuid, uuid);
DROP FUNCTION IF EXISTS private.assert_period_manage_permission(uuid, uuid);
DROP FUNCTION IF EXISTS private.project_assert_offering(uuid, uuid);
DROP FUNCTION IF EXISTS private.project_validate_members(uuid, uuid, uuid, uuid, jsonb, integer);
DROP FUNCTION IF EXISTS private.create_period_with_evaluators(uuid, uuid, uuid, text, timestamptz, timestamptz, integer, jsonb);
DROP FUNCTION IF EXISTS private.create_project_dashboard(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text);

-- 6. New owner helpers + audited platform-admin owner reassignment + guard.
CREATE OR REPLACE FUNCTION private.is_course_owner(p_course_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.courses c
    WHERE c.id = p_course_id
      AND c.university_id IN (SELECT private.current_university_ids())
      AND c.owner_profile_id = (
        SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid())
      )
  )
$function$;

CREATE OR REPLACE FUNCTION private.is_course_staff(p_course_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.courses c
    WHERE c.id = p_course_id
      AND c.university_id IN (SELECT private.current_university_ids())
      AND c.owner_profile_id = (
        SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid())
      )
      AND private.has_permission(c.university_id, 'academic.manage_course')
  )
$function$;

CREATE OR REPLACE FUNCTION private.is_section_staff(p_section_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.sections s
    WHERE s.id = p_section_id
      AND private.is_course_staff(s.course_id)
  )
$function$;

CREATE OR REPLACE FUNCTION private.guard_course_owner_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF NEW.owner_profile_id IS DISTINCT FROM OLD.owner_profile_id
     AND COALESCE(current_setting('app.course_owner_reassign', true), '') <> 'on' THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS courses_guard_owner ON public.courses;
CREATE TRIGGER courses_guard_owner
  BEFORE UPDATE ON public.courses
  FOR EACH ROW EXECUTE FUNCTION private.guard_course_owner_change();

CREATE OR REPLACE FUNCTION private.reassign_course_owner(p_course_id uuid, p_profile_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid;
  v_uni uuid;
  v_old_owner uuid;
BEGIN
  IF (SELECT auth.uid()) IS NULL THEN
    RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501';
  END IF;
  IF NOT private.is_platform_admin() THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;

  SELECT p.id INTO v_actor
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501';
  END IF;

  SELECT c.university_id, c.owner_profile_id INTO v_uni, v_old_owner
  FROM public.courses c
  WHERE c.id = p_course_id;
  IF v_uni IS NULL THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.profiles pr
    JOIN public.university_memberships um
      ON um.university_id = pr.university_id AND um.profile_id = pr.id AND um.status = 'active'
    WHERE pr.id = p_profile_id
      AND pr.university_id = v_uni
      AND pr.deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.role_assignments ra
    JOIN public.roles r
      ON r.id = ra.role_id AND r.university_id = ra.university_id
    WHERE ra.university_id = v_uni
      AND ra.profile_id = p_profile_id
      AND ra.revoked_at IS NULL
      AND lower(r.name) IN ('ta', 'teacher')
  ) THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  PERFORM set_config('app.course_owner_reassign', 'on', true);
  UPDATE public.courses
  SET owner_profile_id = p_profile_id, updated_at = now()
  WHERE id = p_course_id AND university_id = v_uni;
  PERFORM set_config('app.course_owner_reassign', 'off', true);

  INSERT INTO public.audit_log
    (university_id, created_by, actor_id, event_type, target_type, target_id, payload)
  VALUES
    (v_uni, v_actor, v_actor, 'course.owner.reassigned', 'course', p_course_id,
     jsonb_build_object('from_owner_profile_id', v_old_owner, 'to_owner_profile_id', p_profile_id));

  RETURN p_profile_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reassign_course_owner(p_course_id uuid, p_profile_id uuid)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.reassign_course_owner(p_course_id, p_profile_id) $function$;

-- 7. Recreate every affected live function from its latest cloud definition,
--    transformed to Course ownership + renamed columns/RPCs/params.
-- private/add_project_group_members.sql
CREATE OR REPLACE FUNCTION private.add_project_group_members(p_group_id uuid, p_members jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_is_staff boolean; v_count integer; v_names text := '';
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  IF NOT v_is_staff THEN
    IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
    IF v_group.leader_member_id IS DISTINCT FROM (SELECT id FROM public.project_group_members WHERE group_id = v_group.id AND profile_id = v_actor.id) THEN RAISE EXCEPTION 'not_leader'; END IF;
    IF v_group.submitted_at IS NOT NULL AND NOT v_dash.allow_member_changes_after_submission THEN RAISE EXCEPTION 'member_changes_locked'; END IF;
    IF v_dash.require_member_change_approval THEN RAISE EXCEPTION 'approval_required'; END IF;
    IF NOT private.project_student_content_allowed(v_group, v_dash) THEN RAISE EXCEPTION 'member_changes_locked'; END IF;
  END IF;

  SELECT count(*) INTO v_count FROM public.project_group_members WHERE university_id = v_group.university_id AND group_id = v_group.id;

  -- Validate once for names/logging and once for the insert, both BEFORE any
  -- write so the two passes see identical state (STABLE function).
  SELECT string_agg(r.member_name, ', ') INTO v_names FROM private.project_validate_members(v_group.university_id, v_dash.course_id, v_dash.section_id, v_group.id, p_members, v_dash.max_members - v_count) r;
  INSERT INTO public.project_group_members(university_id, created_by, group_id, profile_id, name, reg_no, email, member_role, responsibilities, position)
  SELECT v_group.university_id, v_actor.id, v_group.id, r.profile_id, r.member_name, r.member_reg_no, r.member_email, r.member_role, r.member_resp, v_count + r.member_pos
  FROM private.project_validate_members(v_group.university_id, v_dash.course_id, v_dash.section_id, v_group.id, p_members, v_dash.max_members - v_count) r ORDER BY r.member_pos;

  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, CASE WHEN v_is_staff THEN 'ta' ELSE 'student' END, v_actor.display_name, 'project.member.added', 'member', v_group.id, v_group.group_id, true, NULL, jsonb_build_object('members', v_names, 'count', v_count));
END $function$;

-- private/archive_project_group.sql
CREATE OR REPLACE FUNCTION private.archive_project_group(p_group_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF v_group.archived_at IS NOT NULL THEN RAISE EXCEPTION 'invalid_input'; END IF;
  UPDATE public.project_groups SET archived_at = now(), status = 'archived' WHERE id = v_group.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.group.archived', 'group', v_group.id, v_group.group_id, true, jsonb_build_object('status', v_group.status), jsonb_build_object('status', 'archived'));
END $function$;

-- private/assert_course_delete_permission.sql
CREATE OR REPLACE FUNCTION private.assert_course_delete_permission(p_university_id uuid, p_course_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_owner(p_course_id)
        AND private.has_permission(p_university_id, 'academic.manage_course'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
END $function$;

-- private/assert_period_manage_permission.sql
CREATE OR REPLACE FUNCTION private.assert_period_manage_permission(p_university_id uuid, p_course_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(p_course_id)
        AND private.has_permission(p_university_id, 'booking.manage_period'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
END $function$;

-- private/book_slot.sql
CREATE OR REPLACE FUNCTION private.book_slot(p_university_id uuid, p_period_id uuid, p_slot_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_course_id uuid;
  v_section_id uuid;
  v_slot_ends timestamptz;
  v_seat_id uuid;
  v_evaluator_id uuid;
  v_id uuid;
  v_conflict record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.university_memberships m
    WHERE m.university_id = p_university_id AND m.profile_id = v_profile_id AND m.status = 'active'
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  -- Serialize with switch_booking, slot generation and evaluator edits.
  SELECT ep.course_id, ep.section_id INTO v_course_id, v_section_id
  FROM public.evaluation_periods ep
  WHERE ep.university_id = p_university_id AND ep.id = p_period_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;

  IF (SELECT count(*) FROM public.bookings b
      WHERE b.university_id = p_university_id AND b.period_id = p_period_id
        AND b.student_id = v_profile_id AND b.status = 'active') >= 2 THEN
    RAISE EXCEPTION 'too_many_bookings';
  END IF;
  IF NOT private.is_enrolled(v_section_id) THEN RAISE EXCEPTION 'forbidden'; END IF;

  -- Reject a second member of the same live project group. Own bookings are
  -- ignored so a student can still switch/reserve their single group seat.
  SELECT pr.display_name AS student_name, s.starts_at, s.ends_at
  INTO v_conflict
  FROM public.bookings b
  JOIN public.slots s
    ON s.university_id = b.university_id AND s.id = b.slot_id
  JOIN public.project_group_members m
    ON m.university_id = b.university_id AND m.profile_id = b.student_id
  JOIN public.project_groups pg
    ON pg.university_id = m.university_id AND pg.id = m.group_id
  JOIN public.project_dashboards pd
    ON pd.university_id = pg.university_id AND pd.id = pg.dashboard_id
  JOIN public.project_group_members caller_m
    ON caller_m.university_id = pg.university_id AND caller_m.group_id = pg.id
   AND caller_m.profile_id = v_profile_id
  LEFT JOIN public.profiles pr ON pr.id = b.student_id
  WHERE b.university_id = p_university_id
    AND b.period_id = p_period_id
    AND b.status = 'active'
    AND b.student_id <> v_profile_id
    AND pg.deleted_at IS NULL
    AND pg.archived_at IS NULL
    AND pd.deleted_at IS NULL
    AND pd.course_id = v_course_id
    AND (pd.section_id IS NULL OR pd.section_id = v_section_id)
  ORDER BY b.created_at, b.id
  LIMIT 1;
  IF FOUND THEN
    RAISE EXCEPTION 'group_already_booked' USING DETAIL = jsonb_build_object(
      'studentName', COALESCE(NULLIF(v_conflict.student_name, ''), 'another group member'),
      'slotStartsAt', v_conflict.starts_at,
      'slotEndsAt', v_conflict.ends_at
    )::text;
  END IF;

  SELECT s.ends_at INTO v_slot_ends
  FROM public.slots s
  WHERE s.university_id = p_university_id AND s.id = p_slot_id AND s.period_id = p_period_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_slot_ends <= now() THEN RAISE EXCEPTION 'slot_ended'; END IF;

  IF (SELECT count(*) FROM public.bookings b
      WHERE b.university_id = p_university_id AND b.slot_id = p_slot_id AND b.status = 'active')
      >= (SELECT s.capacity FROM public.slots s
          WHERE s.university_id = p_university_id AND s.id = p_slot_id) THEN
    RAISE EXCEPTION 'slot_full';
  END IF;

  -- One booking = exactly one pre-assigned seat. Seat rows were created when
  -- slots were generated, never here.
  SELECT ss.id, ss.evaluator_id INTO v_seat_id, v_evaluator_id
  FROM public.slot_seats ss
  WHERE ss.university_id = p_university_id AND ss.slot_id = p_slot_id
    AND NOT EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.university_id = ss.university_id AND b.seat_id = ss.id AND b.status = 'active'
    )
  ORDER BY ss.seat_number ASC
  LIMIT 1
  FOR UPDATE OF ss;
  IF v_seat_id IS NULL THEN RAISE EXCEPTION 'seat_unavailable'; END IF;

  BEGIN
    INSERT INTO public.bookings
      (university_id,period_id,slot_id,student_id,created_by,seat_id,evaluator_id)
    VALUES (p_university_id,p_period_id,p_slot_id,v_profile_id,v_profile_id,v_seat_id,v_evaluator_id)
    RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'already_booked';
  END;
  RETURN v_id;
END $function$;

-- private/booking_export_groups.sql
CREATE OR REPLACE FUNCTION private.booking_export_groups(p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_university_id uuid;
  v_course_id uuid;
  v_section_id uuid;
  v_result jsonb;
BEGIN
  IF (SELECT auth.uid()) IS NULL THEN
    RAISE EXCEPTION 'unauthenticated';
  END IF;

  SELECT ep.university_id, ep.course_id, ep.section_id
  INTO v_university_id, v_course_id, v_section_id
  FROM public.evaluation_periods ep
  WHERE ep.id = p_period_id;

  IF v_university_id IS NULL THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  IF NOT (
    COALESCE(private.is_platform_admin(), false)
    OR COALESCE(private.is_course_staff(v_course_id), false)
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'bookingId', b.id,
        'groupId', chosen.group_id,
        'memberCount', members.member_count,
        'members', members.members
      )
      ORDER BY b.created_at, b.id
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.bookings b
  -- A student can belong to more than one dashboard in an course. Prefer the
  -- dashboard for this period's section; fall back to an course-wide one.
  JOIN LATERAL (
    SELECT pg.id AS group_row_id, pg.group_id
    FROM public.project_groups pg
    JOIN public.project_dashboards pd
      ON pd.university_id = pg.university_id
     AND pd.id = pg.dashboard_id
    JOIN public.project_group_members m
      ON m.university_id = pg.university_id
     AND m.group_id = pg.id
    WHERE pg.university_id = v_university_id
      AND pd.university_id = v_university_id
      AND pd.course_id = v_course_id
      AND pd.deleted_at IS NULL
      AND pg.deleted_at IS NULL
      AND pg.archived_at IS NULL
      AND m.profile_id = b.student_id
      AND (pd.section_id IS NULL OR pd.section_id = v_section_id)
    ORDER BY
      (pd.section_id = v_section_id) DESC,
      (pd.section_id IS NOT NULL) DESC,
      pg.created_at DESC,
      pg.id DESC
    LIMIT 1
  ) chosen ON TRUE
  JOIN LATERAL (
    SELECT
      count(*)::integer AS member_count,
      jsonb_agg(
        jsonb_build_object(
          'profileId', m.profile_id,
          'name', COALESCE(NULLIF(pr.display_name, ''), m.name),
          'rollNo', COALESCE(
            NULLIF(m.reg_no, ''),
            NULLIF(pr.roll_no, ''),
            split_part(COALESCE(pr.email, m.email), '@', 1),
            ''
          ),
          'email', COALESCE(NULLIF(pr.email, ''), NULLIF(m.email, ''), ''),
          'isBooker', m.profile_id = b.student_id
        )
        ORDER BY
          (m.profile_id = b.student_id) DESC,
          lower(COALESCE(NULLIF(pr.display_name, ''), m.name)),
          m.position,
          m.id
      ) AS members
    FROM public.project_group_members m
    LEFT JOIN public.profiles pr ON pr.id = m.profile_id
    WHERE m.university_id = v_university_id
      AND m.group_id = chosen.group_row_id
  ) members ON TRUE
  WHERE b.university_id = v_university_id
    AND b.period_id = p_period_id
    AND b.status = 'active';

  RETURN v_result;
END;
$function$;

-- private/bulk_reassign_evaluator.sql
CREATE OR REPLACE FUNCTION private.bulk_reassign_evaluator(p_period_id uuid, p_from_evaluator_id uuid, p_to_evaluator_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period public.evaluation_periods%ROWTYPE;
  v_count integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep WHERE ep.id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_period.university_id,'booking.manage_period'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF p_from_evaluator_id IS NULL OR p_to_evaluator_id IS NULL
     OR p_from_evaluator_id = p_to_evaluator_id THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.evaluation_period_evaluators e
    WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id
      AND e.id = p_to_evaluator_id
  ) THEN
    RAISE EXCEPTION 'invalid_evaluator';
  END IF;

  UPDATE public.bookings b SET evaluator_id = p_to_evaluator_id
  WHERE b.university_id = v_period.university_id AND b.period_id = p_period_id
    AND b.status = 'active' AND b.evaluator_id = p_from_evaluator_id;
  GET DIAGNOSTICS v_count = ROW_COUNT;

  UPDATE public.slot_seats ss SET evaluator_id = p_to_evaluator_id
  WHERE ss.university_id = v_period.university_id
    AND ss.evaluator_id = p_from_evaluator_id
    AND EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.university_id = ss.university_id AND b.seat_id = ss.id AND b.status = 'active'
    );

  PERFORM private.write_delete_audit(v_period.university_id, v_profile_id,
    'booking.evaluator.bulk_reassigned', 'period', p_period_id,
    jsonb_build_object('from', p_from_evaluator_id, 'to', p_to_evaluator_id, 'bookings', v_count));
  RETURN v_count;
END $function$;

-- private/confirm_mark_import.sql
CREATE OR REPLACE FUNCTION private.confirm_mark_import(p_batch_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_profile public.profiles%ROWTYPE;
  v_batch public.import_batches%ROWTYPE;
  v_course uuid;
  v_counts jsonb;
  v_student uuid;
  v_existing public.marks%ROWTYPE;
  r public.import_rows%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.* INTO v_profile FROM public.profiles p WHERE p.auth_user_id = v_uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'unauthenticated'; END IF;

  SELECT b.* INTO v_batch FROM public.import_batches b
  WHERE b.id = p_batch_id AND b.university_id = v_profile.university_id
  FOR UPDATE OF b;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;

  SELECT a.course_id INTO v_course FROM public.assessments a
  WHERE a.university_id = v_batch.university_id AND a.id = v_batch.assessment_id;
  IF v_course IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_owner(v_course)
        AND private.has_permission(v_profile.university_id, 'academic.manage_course')
        AND private.has_permission(v_profile.university_id, 'marks.manage'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  IF v_batch.state = 'applied' THEN
    SELECT COALESCE(jsonb_object_agg(s.k, s.n), '{}'::jsonb) INTO v_counts
    FROM (SELECT status AS k, count(*)::int AS n FROM public.import_rows WHERE batch_id = v_batch.id GROUP BY status) s;
    RETURN jsonb_build_object('batchId', v_batch.id, 'state', 'applied', 'counts', v_counts);
  END IF;
  IF v_batch.expires_at < now() THEN
    RAISE EXCEPTION 'batch_expired';
  END IF;
  IF v_batch.state <> 'preview' THEN RAISE EXCEPTION 'conflict'; END IF;

  PERFORM set_config('app.mark_source', 'csv', true);

  FOR r IN SELECT * FROM public.import_rows WHERE batch_id = v_batch.id AND status = 'ready' ORDER BY row_number LOOP
    SELECT p2.id INTO v_student FROM public.profiles p2
    WHERE p2.university_id = v_batch.university_id AND lower(p2.email) = lower(r.email);
    IF v_student IS NULL THEN
      UPDATE public.import_rows SET status = 'not_found', error_code = 'student_not_found' WHERE id = r.id;
      CONTINUE;
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.enrollments e
      JOIN public.sections s ON s.university_id = e.university_id AND s.id = e.section_id
      WHERE e.university_id = v_batch.university_id
        AND e.profile_id = v_student
        AND e.status = 'active'
        AND s.course_id = v_course
    ) THEN
      UPDATE public.import_rows SET status = 'not_found', error_code = 'not_enrolled' WHERE id = r.id;
      CONTINUE;
    END IF;
    SELECT m.* INTO v_existing FROM public.marks m
    WHERE m.university_id = v_batch.university_id
      AND m.assessment_id = v_batch.assessment_id
      AND m.student_id = v_student
    FOR UPDATE OF m;
    IF FOUND THEN
      IF v_batch.overwrite_existing THEN
        UPDATE public.marks SET score = r.proposed_score, status = 'graded' WHERE id = v_existing.id;
        UPDATE public.import_rows SET status = 'applied' WHERE id = r.id;
      ELSE
        UPDATE public.import_rows SET status = 'skipped', error_code = 'exists' WHERE id = r.id;
      END IF;
    ELSE
      INSERT INTO public.marks (university_id, created_by, assessment_id, student_id, score, status)
      VALUES (v_batch.university_id, v_profile.id, v_batch.assessment_id, v_student, r.proposed_score, 'graded');
      UPDATE public.import_rows SET status = 'applied' WHERE id = r.id;
    END IF;
  END LOOP;

  UPDATE public.import_batches SET state = 'applied' WHERE id = v_batch.id;

  SELECT COALESCE(jsonb_object_agg(s.k, s.n), '{}'::jsonb) INTO v_counts
  FROM (SELECT status AS k, count(*)::int AS n FROM public.import_rows WHERE batch_id = v_batch.id GROUP BY status) s;
  RETURN jsonb_build_object('batchId', v_batch.id, 'state', 'applied', 'counts', v_counts);
END $function$;

-- private/course_analytics.sql
CREATE OR REPLACE FUNCTION private.course_analytics(p_course_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_uni uuid;
  v_k constant integer := 5;
BEGIN
  SELECT o.university_id INTO v_uni
  FROM public.courses o
  WHERE o.id = p_course_id;

  IF v_uni IS NULL OR v_uni NOT IN (SELECT private.current_university_ids()) THEN
    RAISE EXCEPTION 'course not visible' USING ERRCODE = '42501';
  END IF;

  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_owner(p_course_id)
        AND private.has_permission(v_uni, 'academic.view_course_analytics'))
  ) THEN
    RAISE EXCEPTION 'analytics permission denied' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'course_id', p_course_id,
    'k', v_k,
    'assessments', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'created_at' ASC)
      FROM (
        SELECT jsonb_build_object(
          'assessment_id', a.id,
          'title', a.title,
          'assessment_type', a.assessment_type,
          'total', a.total,
          'n', agg.n,
          'suppressed', agg.n < v_k,
          'avg_percent', CASE WHEN agg.n >= v_k THEN agg.avg_percent END,
          'min_percent', CASE WHEN agg.n >= v_k THEN agg.min_percent END,
          'max_percent', CASE WHEN agg.n >= v_k THEN agg.max_percent END,
          'bucket_0_49', CASE WHEN agg.n >= v_k THEN agg.bucket_0_49 END,
          'bucket_50_74', CASE WHEN agg.n >= v_k THEN agg.bucket_50_74 END,
          'bucket_75_100', CASE WHEN agg.n >= v_k THEN agg.bucket_75_100 END,
          'created_at', a.created_at
        ) AS row_json
        FROM public.assessments a
        CROSS JOIN LATERAL (
          SELECT
            count(*)::int AS n,
            round(avg(m.score / a.total * 100), 1) AS avg_percent,
            round(min(m.score / a.total * 100), 1) AS min_percent,
            round(max(m.score / a.total * 100), 1) AS max_percent,
            count(*) FILTER (WHERE m.score / a.total * 100 < 50)::int AS bucket_0_49,
            count(*) FILTER (WHERE m.score / a.total * 100 >= 50 AND m.score / a.total * 100 < 75)::int AS bucket_50_74,
            count(*) FILTER (WHERE m.score / a.total * 100 >= 75)::int AS bucket_75_100
          FROM public.marks m
          WHERE m.university_id = a.university_id
            AND m.assessment_id = a.id
            AND m.score IS NOT NULL
        ) agg
        WHERE a.university_id = v_uni
          AND a.course_id = p_course_id
      ) assessment_rows
    ), '[]'::jsonb),
    'sections', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'section_code' ASC)
      FROM (
        SELECT jsonb_build_object(
          'section_id', s.id,
          'section_code', s.section_code,
          'n', agg.n,
          'suppressed', agg.n < v_k,
          'avg_percent', CASE WHEN agg.n >= v_k THEN agg.avg_percent END
        ) AS row_json
        FROM public.sections s
        CROSS JOIN LATERAL (
          SELECT
            count(*)::int AS n,
            round(avg(stud.avg_percent), 1) AS avg_percent
          FROM (
            SELECT
              round(avg(m.score / a.total * 100), 1) AS avg_percent
            FROM public.enrollments e
            JOIN public.marks m
              ON m.university_id = e.university_id
             AND m.student_id = e.profile_id
            JOIN public.assessments a
              ON a.university_id = m.university_id
             AND a.id = m.assessment_id
             AND a.course_id = s.course_id
            WHERE e.university_id = s.university_id
              AND e.section_id = s.id
              AND e.status = 'active'
              AND m.score IS NOT NULL
            GROUP BY e.profile_id
          ) stud
        ) agg
        WHERE s.university_id = v_uni
          AND s.course_id = p_course_id
      ) section_rows
    ), '[]'::jsonb)
  );
END;
$function$;

-- private/course_marksheet.sql
CREATE OR REPLACE FUNCTION private.course_marksheet(p_course_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_profile public.profiles%ROWTYPE;
  v_uni uuid;
  v_cohort int;
  v_threshold constant int := 5;
  v_section_ids uuid[];
  v_assessments jsonb;
  v_own jsonb;
  v_scale jsonb;
  v_stats jsonb := NULL;
  v_rank int := NULL;
  v_own_total numeric := 0;
  v_score numeric;
  a public.assessments%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.* INTO v_profile FROM public.profiles p WHERE p.auth_user_id = v_uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  v_uni := v_profile.university_id;

  IF NOT EXISTS (SELECT 1 FROM public.courses co WHERE co.id = p_course_id AND co.university_id = v_uni) THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.enrollments e
    JOIN public.sections s ON s.university_id = e.university_id AND s.id = e.section_id
    WHERE e.university_id = v_uni AND s.course_id = p_course_id
      AND e.profile_id = v_profile.id AND e.status = 'active'
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT array_agg(DISTINCT e.section_id) INTO v_section_ids
  FROM public.enrollments e
  JOIN public.sections s ON s.university_id = e.university_id AND s.id = e.section_id
  WHERE e.university_id = v_uni AND s.course_id = p_course_id
    AND e.profile_id = v_profile.id AND e.status = 'active';

  IF v_section_ids IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT count(DISTINCT e.profile_id) INTO v_cohort
  FROM public.enrollments e
  WHERE e.university_id = v_uni AND e.status = 'active'
    AND e.section_id = ANY(v_section_ids);

  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', a2.id, 'title', a2.title, 'type', a2.assessment_type, 'total', a2.total, 'weight', a2.weight) ORDER BY a2.created_at), '[]'::jsonb)
  INTO v_assessments
  FROM public.assessments a2
  WHERE a2.university_id = v_uni AND a2.course_id = p_course_id AND a2.visibility = 'students'
    AND (a2.section_id IS NULL OR a2.section_id = ANY(v_section_ids));

  SELECT COALESCE(jsonb_object_agg(m.assessment_id, jsonb_build_object('score', m.score, 'status', m.status)), '{}'::jsonb)
  INTO v_own
  FROM public.marks m
  WHERE m.university_id = v_uni AND m.student_id = v_profile.id
    AND m.assessment_id IN (SELECT (v_el->>'id')::uuid FROM jsonb_array_elements(v_assessments) v_el);

  FOR a IN SELECT * FROM public.assessments a2
    WHERE a2.university_id = v_uni AND a2.course_id = p_course_id AND a2.visibility = 'students'
      AND (a2.section_id IS NULL OR a2.section_id = ANY(v_section_ids))
    ORDER BY a2.created_at LOOP
    SELECT m.score INTO v_score FROM public.marks m
    WHERE m.university_id = v_uni AND m.assessment_id = a.id AND m.student_id = v_profile.id;
    IF v_score IS NOT NULL THEN
      v_own_total := v_own_total + (v_score / a.total) * a.weight;
    END IF;
  END LOOP;

  IF v_cohort >= v_threshold THEN
    WITH cohort AS (
      SELECT DISTINCT e.profile_id FROM public.enrollments e
      WHERE e.university_id = v_uni AND e.status = 'active'
        AND e.section_id = ANY(v_section_ids)
    ), totals AS (
      SELECT c.profile_id,
             COALESCE(sum(CASE WHEN m.score IS NOT NULL THEN (m.score / a2.total) * a2.weight ELSE 0 END), 0)::numeric AS total
      FROM cohort c
      CROSS JOIN public.assessments a2
      LEFT JOIN public.marks m ON m.university_id = v_uni AND m.assessment_id = a2.id AND m.student_id = c.profile_id
      WHERE a2.university_id = v_uni AND a2.course_id = p_course_id AND a2.visibility = 'students'
        AND (a2.section_id IS NULL OR a2.section_id = ANY(v_section_ids))
      GROUP BY c.profile_id
    )
    SELECT jsonb_build_object('count', count(*)::int,
                              'mean', round(avg(total), 2),
                              'median', round((percentile_cont(0.5) WITHIN GROUP (ORDER BY total))::numeric, 2),
                              'min', round(min(total), 2),
                              'max', round(max(total), 2))
    INTO v_stats FROM totals;

    WITH cohort AS (
      SELECT DISTINCT e.profile_id FROM public.enrollments e
      WHERE e.university_id = v_uni AND e.status = 'active'
        AND e.section_id = ANY(v_section_ids)
    ), totals AS (
      SELECT c.profile_id,
             COALESCE(sum(CASE WHEN m.score IS NOT NULL THEN (m.score / a2.total) * a2.weight ELSE 0 END), 0)::numeric AS total
      FROM cohort c
      CROSS JOIN public.assessments a2
      LEFT JOIN public.marks m ON m.university_id = v_uni AND m.assessment_id = a2.id AND m.student_id = c.profile_id
      WHERE a2.university_id = v_uni AND a2.course_id = p_course_id AND a2.visibility = 'students'
        AND (a2.section_id IS NULL OR a2.section_id = ANY(v_section_ids))
      GROUP BY c.profile_id
    )
    SELECT (1 + count(*))::int INTO v_rank FROM totals t WHERE t.total > round(v_own_total, 2);
  END IF;

  SELECT jsonb_build_object('id', g.id, 'name', g.name, 'bands', g.definition->'bands')
  INTO v_scale
  FROM public.grading_scales g
  WHERE g.university_id = v_uni AND g.scale_type = 'percentage'
  ORDER BY g.created_at
  LIMIT 1;

  RETURN jsonb_build_object(
    'courseId', p_course_id,
    'cohortSize', v_cohort,
    'threshold', v_threshold,
    'thresholdMet', v_cohort >= v_threshold,
    'assessments', v_assessments,
    'ownScores', v_own,
    'ownTotal', round(v_own_total, 2),
    'ownRank', v_rank,
    'stats', v_stats,
    'gradingScale', v_scale
  );
END $function$;

-- private/create_period_with_evaluators.sql
CREATE OR REPLACE FUNCTION private.create_period_with_evaluators(p_university_id uuid, p_course_id uuid, p_section_id uuid, p_title text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_cutoff_hours integer, p_evaluators jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.university_memberships m
    WHERE m.university_id = p_university_id AND m.profile_id = v_profile_id AND m.status = 'active'
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(p_course_id)
        AND private.has_permission(p_university_id,'booking.manage_period'))
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  IF p_title IS NULL OR char_length(btrim(p_title)) < 3 OR char_length(btrim(p_title)) > 120
     OR p_starts_at IS NULL OR p_ends_at IS NULL OR p_ends_at <= p_starts_at
     OR p_cutoff_hours IS NULL OR p_cutoff_hours < 0 OR p_cutoff_hours > 168
     OR p_evaluators IS NULL OR jsonb_typeof(p_evaluators) <> 'array' THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  INSERT INTO public.evaluation_periods
    (university_id,created_by,course_id,section_id,title,starts_at,ends_at,cutoff_hours)
  VALUES (p_university_id,v_profile_id,p_course_id,p_section_id,btrim(p_title),
          p_starts_at,p_ends_at,p_cutoff_hours)
  RETURNING id INTO v_period_id;

  -- Reuses all evaluator validation, ordering and assignment logic.
  PERFORM private.save_period_evaluators(v_period_id, p_evaluators);
  RETURN v_period_id;
END $function$;

-- private/create_project_dashboard.sql
CREATE OR REPLACE FUNCTION private.create_project_dashboard(p_university_id uuid, p_course_id uuid, p_section_id uuid, p_title text, p_description text, p_instructions text, p_opens_at timestamp with time zone, p_deadline_at timestamp with time zone, p_late_allowed boolean, p_allow_edit_after_submission boolean, p_allow_member_changes_after_submission boolean, p_require_member_change_approval boolean, p_allow_individual boolean, p_allow_student_groups boolean, p_min_members integer, p_max_members integer, p_group_id_prefix text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_id uuid; v_prefix text := left(btrim(coalesce(p_group_id_prefix, '')), 32);
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  IF p_university_id IS NULL OR p_university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT (private.is_platform_admin() OR private.is_course_staff(p_course_id)) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.courses o WHERE o.university_id = p_university_id AND o.id = p_course_id) THEN RAISE EXCEPTION 'not_found'; END IF;
  IF p_section_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.sections s WHERE s.university_id = p_university_id AND s.id = p_section_id AND s.course_id = p_course_id) THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF btrim(coalesce(p_title, '')) = '' OR char_length(btrim(p_title)) > 160 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_min_members IS NULL OR p_max_members IS NULL OR p_min_members < 1 OR p_max_members < 1 OR p_max_members < p_min_members OR p_min_members > 99 OR p_max_members > 99 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF v_prefix <> '' AND v_prefix !~ '^[A-Za-z0-9][A-Za-z0-9_-]*$' THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_opens_at IS NOT NULL AND p_deadline_at IS NOT NULL AND p_deadline_at < p_opens_at THEN RAISE EXCEPTION 'invalid_input'; END IF;

  INSERT INTO public.project_dashboards(university_id, created_by, course_id, section_id, title, description, instructions, opens_at, deadline_at, late_allowed, allow_edit_after_submission, allow_member_changes_after_submission, require_member_change_approval, allow_individual, allow_student_groups, min_members, max_members, group_id_prefix)
  VALUES (p_university_id, v_actor.id, p_course_id, p_section_id, btrim(p_title), left(coalesce(p_description, ''), 4000), left(coalesce(p_instructions, ''), 4000), p_opens_at, p_deadline_at, coalesce(p_late_allowed, false), coalesce(p_allow_edit_after_submission, false), coalesce(p_allow_member_changes_after_submission, false), coalesce(p_require_member_change_approval, false), coalesce(p_allow_individual, false), coalesce(p_allow_student_groups, true), p_min_members, p_max_members, v_prefix)
  RETURNING id INTO v_id;

  INSERT INTO public.project_dashboard_fields(university_id, created_by, dashboard_id, position, label, description, field_type, required, placeholder, options, is_system, kind)
  VALUES
    (p_university_id, v_actor.id, v_id, 0, 'Project Title', 'The official title of your project.', 'short_text', true, 'e.g. Smart Attendance System', '{}', true, 'project_title'),
    (p_university_id, v_actor.id, v_id, 1, 'Project Idea / Description', 'Describe the project idea in your own words.', 'long_text', true, 'What does your project do, and why is it useful?', '{}', true, 'project_idea'),
    (p_university_id, v_actor.id, v_id, 2, 'Problem Statement', 'The specific problem your project addresses.', 'long_text', false, 'What problem are you solving?', '{}', true, 'problem_statement'),
    (p_university_id, v_actor.id, v_id, 3, 'Proposed Solution', 'How your project solves the problem.', 'long_text', false, 'Summarize your approach or architecture.', '{}', true, 'proposed_solution');

  PERFORM private.project_log(p_university_id, v_id, NULL, v_actor.id, 'ta', v_actor.display_name, 'project.dashboard.created', 'dashboard', v_id, btrim(p_title), false, NULL, jsonb_build_object('title', btrim(p_title), 'status', 'draft'));
  RETURN v_id;
END $function$;

-- private/create_project_group.sql
CREATE OR REPLACE FUNCTION private.create_project_group(p_dashboard_id uuid, p_group_id text, p_project_title text, p_members jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards; v_group_id text; v_new uuid; v_is_staff boolean; v_first uuid; v_pos integer := 0; v_resolved record;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  -- Groups are formed by students; staff manage existing groups instead.
  IF v_is_staff THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF v_dash.status <> 'published' THEN RAISE EXCEPTION 'not_published'; END IF;
  IF NOT v_dash.allow_student_groups THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF (CASE WHEN v_dash.section_id IS NOT NULL THEN private.is_enrolled(v_dash.section_id) ELSE private.is_course_enrolled(v_dash.course_id) END) = false THEN RAISE EXCEPTION 'student_not_enrolled'; END IF;
  IF EXISTS(
    SELECT 1 FROM public.project_group_members m
    JOIN public.project_groups g ON g.id = m.group_id AND g.university_id = m.university_id
    JOIN public.project_dashboards d ON d.id = g.dashboard_id AND d.university_id = g.university_id
    WHERE d.university_id = v_dash.university_id AND d.course_id = v_dash.course_id
      AND g.deleted_at IS NULL AND g.archived_at IS NULL AND m.profile_id = v_actor.id
  ) THEN RAISE EXCEPTION 'student_in_group'; END IF;

  IF btrim(coalesce(p_project_title, '')) = '' OR char_length(btrim(p_project_title)) > 160 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF coalesce(btrim(p_group_id, ''), '') <> '' THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF btrim(v_dash.group_id_prefix) = '' THEN RAISE EXCEPTION 'prefix_required'; END IF;
  v_group_id := private.project_generate_group_id(v_dash.university_id, v_dash.id, v_dash.group_id_prefix, v_dash.group_id_seq + 1);

  -- The caller must be the first (leader) member of the group.
  FOR v_resolved IN SELECT * FROM private.project_validate_members(v_dash.university_id, v_dash.course_id, v_dash.section_id, NULL, p_members, v_dash.max_members) ORDER BY member_pos LOOP
    IF v_pos = 0 THEN v_first := v_resolved.profile_id; END IF;
    v_pos := v_pos + 1;
  END LOOP;
  IF v_pos = 0 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF v_first IS DISTINCT FROM v_actor.id THEN RAISE EXCEPTION 'not_leader'; END IF;

  INSERT INTO public.project_group_id_ledger(university_id, created_by, dashboard_id, group_id) VALUES (v_dash.university_id, v_actor.id, v_dash.id, v_group_id);
  INSERT INTO public.project_groups(university_id, created_by, dashboard_id, group_id, project_title) VALUES (v_dash.university_id, v_actor.id, v_dash.id, v_group_id, btrim(p_project_title)) RETURNING id INTO v_new;

  INSERT INTO public.project_group_members(university_id, created_by, group_id, profile_id, name, reg_no, email, member_role, responsibilities, position)
  SELECT v_dash.university_id, v_actor.id, v_new, r.profile_id, r.member_name, r.member_reg_no, r.member_email, r.member_role, r.member_resp, r.member_pos
  FROM private.project_validate_members(v_dash.university_id, v_dash.course_id, v_dash.section_id, NULL, p_members, v_dash.max_members) r ORDER BY r.member_pos;

  UPDATE public.project_groups SET leader_member_id = (SELECT m.id FROM public.project_group_members m WHERE m.university_id = v_dash.university_id AND m.group_id = v_new AND m.profile_id = v_first) WHERE id = v_new;

  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_new, v_actor.id, 'student', v_actor.display_name, 'project.group.created', 'group', v_new, v_group_id, true, NULL, jsonb_build_object('group_id', v_group_id, 'title', btrim(p_project_title), 'members', v_pos));
  RETURN v_new;
END $function$;

-- private/create_project_review.sql
CREATE OR REPLACE FUNCTION private.create_project_review(p_group_id uuid, p_review_type text, p_general_comments text, p_approval_explanation text, p_rejection_reason text, p_required_changes text, p_suggestions text, p_visibility text, p_new_status text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_status text; v_new uuid; v_review_status text;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_review_type NOT IN ('approve','reject','request_changes','general') THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF coalesce(p_visibility, 'public') NOT IN ('public','private') THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_new_status IS NOT NULL AND p_new_status NOT IN ('draft','submitted','under_review','revision_required','approved','in_progress','completed','rejected') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  v_review_status := CASE p_review_type WHEN 'approve' THEN 'approved' WHEN 'reject' THEN 'rejected' WHEN 'request_changes' THEN 'revision_required' ELSE 'unchanged' END;
  IF p_review_type = 'reject' AND btrim(coalesce(p_rejection_reason, '')) = '' THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_review_type = 'request_changes' AND btrim(coalesce(p_required_changes, '')) = '' THEN RAISE EXCEPTION 'invalid_input'; END IF;
  v_status := coalesce(p_new_status, CASE p_review_type WHEN 'general' THEN v_group.status ELSE v_review_status::text END);

  INSERT INTO public.project_reviews(university_id, created_by, dashboard_id, group_id, submission_id, review_type, review_status, general_comments, approval_explanation, rejection_reason, required_changes, suggestions, visibility, reviewer_id, reviewer_name)
  VALUES (v_group.university_id, v_actor.id, v_dash.id, v_group.id, v_group.latest_submission_id, p_review_type, v_review_status,
    left(coalesce(p_general_comments, ''), 2000), left(coalesce(p_approval_explanation, ''), 2000), left(coalesce(p_rejection_reason, ''), 2000),
    left(coalesce(p_required_changes, ''), 2000), left(coalesce(p_suggestions, ''), 2000), coalesce(p_visibility, 'public'), v_actor.id, v_actor.display_name)
  RETURNING id INTO v_new;

  UPDATE public.project_groups SET status = v_status WHERE id = v_group.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.review.created', 'review', v_new, v_group.group_id, coalesce(p_visibility, 'public') = 'public',
    jsonb_build_object('status', v_group.status), jsonb_build_object('status', v_status, 'review_type', p_review_type, 'visibility', coalesce(p_visibility, 'public')));
  RETURN v_new;
END $function$;

-- private/create_slot.sql
CREATE OR REPLACE FUNCTION private.create_slot(p_university_id uuid, p_period_id uuid, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_capacity integer, p_location text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period public.evaluation_periods%ROWTYPE;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.university_memberships m
    WHERE m.university_id = p_university_id AND m.profile_id = v_profile_id AND m.status = 'active'
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep
  WHERE ep.university_id = p_university_id AND ep.id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(p_university_id,'booking.manage_period'))
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  IF p_capacity IS NULL OR p_capacity < 1 OR p_capacity > 500
     OR p_starts_at IS NULL OR p_ends_at IS NULL OR p_ends_at <= p_starts_at THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;
  IF p_starts_at < v_period.starts_at OR p_ends_at > v_period.ends_at THEN
    RAISE EXCEPTION 'outside_period';
  END IF;

  INSERT INTO public.slots
    (university_id,period_id,starts_at,ends_at,capacity,location,created_by)
  VALUES (p_university_id,p_period_id,p_starts_at,p_ends_at,p_capacity,
          NULLIF(btrim(COALESCE(p_location,'')),''),v_profile_id)
  RETURNING id INTO v_id;

  PERFORM private.rebuild_slot_seats(p_period_id);
  RETURN v_id;
END $function$;

-- private/create_slots_bulk.sql
CREATE OR REPLACE FUNCTION private.create_slots_bulk(p_university_id uuid, p_period_id uuid, p_from_date date, p_to_date date, p_daily_start time without time zone, p_daily_end time without time zone, p_slot_minutes integer, p_gap_minutes integer, p_capacity integer, p_location text, p_slots_per_day integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_course_id uuid;
  v_period_start timestamptz;
  v_period_end timestamptz;
  v_days int;
  v_per_day int;
  v_total int;
  v_overlaps int;
  v_out_of_window int;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.university_memberships m
    WHERE m.university_id = p_university_id AND m.profile_id = v_profile_id AND m.status = 'active'
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.course_id, ep.starts_at, ep.ends_at
    INTO v_course_id, v_period_start, v_period_end
  FROM public.evaluation_periods ep
  WHERE ep.university_id = p_university_id AND ep.id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_course_id)
        AND private.has_permission(p_university_id,'booking.manage_period'))
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  IF p_from_date IS NULL OR p_to_date IS NULL OR p_from_date > p_to_date
     OR p_daily_start IS NULL OR p_slot_minutes IS NULL
     OR p_slot_minutes < 1 OR p_slot_minutes > 480
     OR p_gap_minutes IS NULL OR p_gap_minutes < 0 OR p_gap_minutes > 240
     OR p_capacity IS NULL OR p_capacity < 1 OR p_capacity > 500
     OR (p_slots_per_day IS NULL AND p_daily_end IS NULL)
     OR (p_slots_per_day IS NOT NULL AND (p_slots_per_day < 1 OR p_slots_per_day > 200)) THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;
  IF p_daily_end IS NOT NULL THEN
    IF p_daily_end <= p_daily_start THEN RAISE EXCEPTION 'invalid_input'; END IF;
    IF p_slots_per_day IS NOT NULL THEN RAISE EXCEPTION 'invalid_input'; END IF;
  END IF;

  IF p_slots_per_day IS NOT NULL THEN
    v_per_day := p_slots_per_day;
  ELSE
    v_per_day := floor(
      (extract(epoch FROM (p_daily_end - p_daily_start)) - p_slot_minutes::int * 60)
      / (p_slot_minutes::int * 60 + p_gap_minutes::int * 60)
    )::int + 1;
    IF v_per_day < 1 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  END IF;

  SELECT count(DISTINCT d)::int INTO v_days
  FROM generate_series(p_from_date::timestamp, p_to_date::timestamp, interval '1 day') AS d;
  v_total := v_days * v_per_day;
  IF v_total < 1 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF v_total > 500 THEN RAISE EXCEPTION 'too_many_slots'; END IF;

  SELECT count(*)::int INTO v_overlaps
  FROM public.slots s
  WHERE s.university_id = p_university_id AND s.period_id = p_period_id
    AND EXISTS (
      SELECT 1
      FROM generate_series(p_from_date::timestamp, p_to_date::timestamp, interval '1 day') AS d,
           generate_series(0, v_per_day - 1) AS i
      WHERE s.starts_at < (d + p_daily_start + make_interval(secs => i * (p_slot_minutes::int * 60 + p_gap_minutes::int * 60))) AT TIME ZONE 'Asia/Karachi' + make_interval(secs => p_slot_minutes::int * 60)
        AND ((d + p_daily_start + make_interval(secs => i * (p_slot_minutes::int * 60 + p_gap_minutes::int * 60))) AT TIME ZONE 'Asia/Karachi') < s.ends_at
    );
  IF v_overlaps > 0 THEN RAISE EXCEPTION 'slot_overlap'; END IF;

  SELECT count(*)::int INTO v_out_of_window
  FROM generate_series(p_from_date::timestamp, p_to_date::timestamp, interval '1 day') AS d,
       generate_series(0, v_per_day - 1) AS i
  WHERE ((d + p_daily_start + make_interval(secs => i * (p_slot_minutes::int * 60 + p_gap_minutes::int * 60))) AT TIME ZONE 'Asia/Karachi') < v_period_start
     OR ((d + p_daily_start + make_interval(secs => i * (p_slot_minutes::int * 60 + p_gap_minutes::int * 60) + p_slot_minutes::int * 60)) AT TIME ZONE 'Asia/Karachi') > v_period_end;
  IF v_out_of_window > 0 THEN RAISE EXCEPTION 'outside_period'; END IF;

  INSERT INTO public.slots
    (university_id,period_id,starts_at,ends_at,capacity,location,created_by)
  SELECT p_university_id,p_period_id,
         (d + p_daily_start + make_interval(secs => i * (p_slot_minutes::int * 60 + p_gap_minutes::int * 60))) AT TIME ZONE 'Asia/Karachi',
         (d + p_daily_start + make_interval(secs => i * (p_slot_minutes::int * 60 + p_gap_minutes::int * 60) + p_slot_minutes::int * 60)) AT TIME ZONE 'Asia/Karachi',
         p_capacity, NULLIF(trim(p_location),''), v_profile_id
  FROM generate_series(p_from_date::timestamp, p_to_date::timestamp, interval '1 day') AS d,
       generate_series(0, v_per_day - 1) AS i;

  PERFORM private.rebuild_slot_seats(p_period_id);
  RETURN v_total;
END $function$;

-- private/decide_project_member_request.sql
CREATE OR REPLACE FUNCTION private.decide_project_member_request(p_request_id uuid, p_approve boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_request public.project_member_requests; v_group public.project_groups; v_dash public.project_dashboards; v_count integer;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_request FROM public.project_member_requests WHERE id = p_request_id AND status = 'pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'request_not_pending'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = v_request.group_id AND deleted_at IS NULL FOR UPDATE;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;

  IF p_approve THEN
    IF v_request.request_type = 'add' THEN
      SELECT count(*) INTO v_count FROM public.project_group_members WHERE university_id = v_group.university_id AND group_id = v_group.id;
      INSERT INTO public.project_group_members(university_id, created_by, group_id, profile_id, name, reg_no, email, member_role, responsibilities, position)
      SELECT v_group.university_id, v_actor.id, v_group.id, r.profile_id, r.member_name, r.member_reg_no, r.member_email, r.member_role, r.member_resp, v_count + r.member_pos
      FROM private.project_validate_members(v_group.university_id, v_dash.course_id, v_dash.section_id, v_group.id, jsonb_build_array(v_request.payload), v_dash.max_members - v_count) r ORDER BY r.member_pos;
      PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.member.added', 'member', v_group.id, v_group.group_id, true, NULL, jsonb_build_object('members', coalesce(v_request.payload ->> 'name', ''), 'via', 'request'));
    ELSE
      PERFORM private.project_remove_member_inner(v_group, v_dash, v_request.member_id, v_actor, 'ta');
    END IF;
    UPDATE public.project_member_requests SET status = 'applied', decided_by = v_actor.id, decided_at = now() WHERE id = v_request.id;
  ELSE
    UPDATE public.project_member_requests SET status = 'rejected', decided_by = v_actor.id, decided_at = now() WHERE id = v_request.id;
  END IF;

  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.member.request.decided', 'member_request', v_request.id, v_group.group_id, true, jsonb_build_object('status', 'pending'), jsonb_build_object('status', CASE WHEN p_approve THEN 'applied' ELSE 'rejected' END, 'type', v_request.request_type));
END $function$;

-- private/delete_announcement.sql
CREATE OR REPLACE FUNCTION private.delete_announcement(p_announcement_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_course_id uuid;
  v_title text;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT a.university_id, s.course_id, a.title INTO v_uni, v_course_id, v_title
  FROM public.announcements a
  JOIN public.sections s ON s.id = a.section_id AND s.university_id = a.university_id
  WHERE a.id = p_announcement_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  -- Author of the row OR course staff with academic.manage_course.
  IF NOT private.is_platform_admin() THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.announcements a2
      WHERE a2.id = p_announcement_id AND a2.author_id = v_profile_id
    ) THEN
      PERFORM private.assert_course_delete_permission(v_uni, v_course_id);
    END IF;
  END IF;

  DELETE FROM public.announcements WHERE id = p_announcement_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'academics.announcement.deleted',
    'announcement', p_announcement_id,
    jsonb_build_object('title', v_title));
END $function$;

-- private/delete_assessment.sql
CREATE OR REPLACE FUNCTION private.delete_assessment(p_assessment_id uuid, p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_course_id uuid;
  v_title text;
  v_marks int;
  v_import_batches int;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT a.university_id, a.course_id, a.title INTO v_uni, v_course_id, v_title
  FROM public.assessments a WHERE a.id = p_assessment_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  PERFORM private.assert_course_delete_permission(v_uni, v_course_id);

  SELECT count(*)::int, count(DISTINCT ib.id)::int
    INTO v_marks, v_import_batches
  FROM public.marks m
  LEFT JOIN public.import_batches ib
    ON ib.university_id = v_uni AND ib.assessment_id = p_assessment_id
  WHERE m.university_id = v_uni AND m.assessment_id = p_assessment_id;

  -- Released marks must never be silently destroyed: refuse unless staff
  -- explicitly confirmed (typed dialog passes p_force).
  IF NOT p_force THEN
    IF EXISTS (
      SELECT 1 FROM public.marks m
      JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
      WHERE m.university_id = v_uni AND m.assessment_id = p_assessment_id
        AND m.score IS NOT NULL AND a.visibility = 'students'
    ) THEN
      RAISE EXCEPTION 'marks_protected';
    END IF;
  END IF;

  DELETE FROM public.mark_history mh
  USING public.marks m
  WHERE m.assessment_id = p_assessment_id
    AND m.university_id = v_uni
    AND mh.mark_id = m.id
    AND mh.university_id = v_uni;

  DELETE FROM public.marks
  WHERE assessment_id = p_assessment_id AND university_id = v_uni;

  DELETE FROM public.import_rows ir
  USING public.import_batches ib
  WHERE ib.assessment_id = p_assessment_id
    AND ib.university_id = v_uni
    AND ir.batch_id = ib.id
    AND ir.university_id = v_uni;

  DELETE FROM public.import_batches
  WHERE assessment_id = p_assessment_id AND university_id = v_uni;

  DELETE FROM public.assessments
  WHERE id = p_assessment_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'academics.assessment.deleted',
    'assessment', p_assessment_id,
    jsonb_build_object('title', v_title, 'marks', v_marks, 'import_batches', v_import_batches, 'force', p_force));
END $function$;

-- private/delete_booking.sql
CREATE OR REPLACE FUNCTION private.delete_booking(p_booking_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_booking public.bookings%ROWTYPE;
  v_period public.evaluation_periods%ROWTYPE;
  v_student_name text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT b.* INTO v_booking FROM public.bookings b WHERE b.id = p_booking_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT ep.* INTO v_period FROM public.evaluation_periods ep
  WHERE ep.university_id = v_booking.university_id AND ep.id = v_booking.period_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_booking.university_id,'booking.manage_period'))
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT pr.display_name INTO v_student_name FROM public.profiles pr WHERE pr.id = v_booking.student_id;
  DELETE FROM public.swap_requests sr
  WHERE sr.university_id = v_booking.university_id
    AND (sr.from_booking_id = p_booking_id OR sr.to_booking_id = p_booking_id);
  DELETE FROM public.bookings b WHERE b.id = p_booking_id;

  PERFORM private.write_delete_audit(v_booking.university_id, v_profile_id,
    'booking.booking.deleted', 'booking', p_booking_id,
    jsonb_build_object('period_id', v_booking.period_id, 'slot_id', v_booking.slot_id,
                       'student_name', v_student_name, 'status', v_booking.status,
                       'evaluator_id', v_booking.evaluator_id));
END $function$;

-- private/delete_cascade_preview.sql
CREATE OR REPLACE FUNCTION private.delete_cascade_preview(p_kind text, p_target_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_course_id uuid;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  CASE p_kind
    WHEN 'section' THEN
      SELECT s.university_id, s.course_id INTO v_uni, v_course_id
      FROM public.sections s WHERE s.id = p_target_id;
    WHEN 'course' THEN
      SELECT co.university_id, co.id INTO v_uni, v_course_id
      FROM public.courses co WHERE co.id = p_target_id;
    WHEN 'assessment' THEN
      SELECT a.university_id, a.course_id INTO v_uni, v_course_id
      FROM public.assessments a WHERE a.id = p_target_id;
    WHEN 'period' THEN
      SELECT ep.university_id, ep.course_id INTO v_uni, v_course_id
      FROM public.evaluation_periods ep WHERE ep.id = p_target_id;
    WHEN 'slot' THEN
      SELECT s.university_id, ep.course_id INTO v_uni, v_course_id
      FROM public.slots s
      JOIN public.evaluation_periods ep ON ep.id = s.period_id AND ep.university_id = s.university_id
      WHERE s.id = p_target_id;
    ELSE
      RAISE EXCEPTION 'invalid_input';
  END CASE;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  IF p_kind IN ('section', 'assessment') THEN
    PERFORM private.assert_course_delete_permission(v_uni, v_course_id);
  ELSIF p_kind IN ('course') THEN
    PERFORM private.assert_course_delete_permission(v_uni, v_course_id);
  ELSE  -- period / slot are booking items
    PERFORM private.assert_period_manage_permission(v_uni, v_course_id);
  END IF;

  CASE p_kind
    WHEN 'section' THEN
      RETURN jsonb_build_object(
        'enrollments', (SELECT count(*) FROM public.enrollments e WHERE e.section_id = p_target_id AND e.university_id = v_uni),
        'assessments', (SELECT count(*) FROM public.assessments a WHERE a.section_id = p_target_id AND a.university_id = v_uni),
        'released_marks', (SELECT count(*) FROM public.marks m
            JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
          WHERE a.section_id = p_target_id AND a.university_id = v_uni AND m.score IS NOT NULL AND a.visibility = 'students'),
        'announcements', (SELECT count(*) FROM public.announcements an WHERE an.section_id = p_target_id AND an.university_id = v_uni),
        'invites', (SELECT count(*) FROM public.enrollment_invites i WHERE i.section_id = p_target_id AND i.university_id = v_uni),
        'periods', (SELECT count(*) FROM public.evaluation_periods ep WHERE ep.section_id = p_target_id AND ep.university_id = v_uni),
        'slots', (SELECT count(*) FROM public.slots sl
            JOIN public.evaluation_periods ep ON ep.id = sl.period_id AND ep.university_id = sl.university_id
          WHERE ep.section_id = p_target_id AND ep.university_id = v_uni),
        'bookings', (SELECT count(*) FROM public.bookings b
            JOIN public.evaluation_periods ep ON ep.id = b.period_id AND ep.university_id = b.university_id
          WHERE ep.section_id = p_target_id AND ep.university_id = v_uni));
    WHEN 'course' THEN
      RETURN jsonb_build_object(
        'project_dashboards', (SELECT count(*) FROM public.project_dashboards pd WHERE pd.course_id = p_target_id AND pd.university_id = v_uni),
        'sections', (SELECT count(*) FROM public.sections s WHERE s.course_id = p_target_id AND s.university_id = v_uni),
        'enrollments', (SELECT count(*) FROM public.enrollments e
            JOIN public.sections s ON s.id = e.section_id AND s.university_id = e.university_id
          WHERE s.course_id = p_target_id AND e.university_id = v_uni),
        'assessments', (SELECT count(*) FROM public.assessments a WHERE a.course_id = p_target_id AND a.university_id = v_uni),
        'released_marks', (SELECT count(*) FROM public.marks m
            JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
          WHERE a.course_id = p_target_id AND m.university_id = v_uni AND m.score IS NOT NULL AND a.visibility = 'students'),
        'periods', (SELECT count(*) FROM public.evaluation_periods ep WHERE ep.course_id = p_target_id AND ep.university_id = v_uni),
        'slots', (SELECT count(*) FROM public.slots sl
            JOIN public.evaluation_periods ep ON ep.id = sl.period_id AND ep.university_id = sl.university_id
          WHERE ep.course_id = p_target_id AND sl.university_id = v_uni),
        'bookings', (SELECT count(*) FROM public.bookings b WHERE b.period_id IN (
            SELECT ep.id FROM public.evaluation_periods ep
            WHERE ep.course_id = p_target_id AND ep.university_id = v_uni)));
    WHEN 'assessment' THEN
      RETURN jsonb_build_object(
        'marks', (SELECT count(*) FROM public.marks m WHERE m.assessment_id = p_target_id AND m.university_id = v_uni),
        'released_marks', (SELECT count(*) FROM public.marks m
            JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
          WHERE m.assessment_id = p_target_id AND m.university_id = v_uni AND m.score IS NOT NULL AND a.visibility = 'students'),
        'import_batches', (SELECT count(*) FROM public.import_batches ib WHERE ib.assessment_id = p_target_id AND ib.university_id = v_uni));
    WHEN 'period' THEN
      RETURN jsonb_build_object(
        'slots', (SELECT count(*) FROM public.slots s WHERE s.period_id = p_target_id AND s.university_id = v_uni),
        'bookings', (SELECT count(*) FROM public.bookings b WHERE b.period_id = p_target_id AND b.university_id = v_uni));
    WHEN 'slot' THEN
      RETURN jsonb_build_object(
        'bookings', (SELECT count(*) FROM public.bookings b WHERE b.slot_id = p_target_id AND b.university_id = v_uni));
    ELSE
      RAISE EXCEPTION 'invalid_input';
  END CASE;
END $function$;

-- private/delete_course.sql
CREATE OR REPLACE FUNCTION private.delete_course(p_course_id uuid, p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_code text;
  v_sections int; v_enrollments int; v_assessments int; v_marks int;
  v_periods int; v_slots int; v_bookings int;
  v_section record;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT co.university_id, co.code INTO v_uni, v_code
  FROM public.courses co WHERE co.id = p_course_id;
  IF v_code IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  PERFORM private.assert_course_delete_permission(v_uni, p_course_id);

  SELECT (SELECT count(*) FROM public.sections s WHERE s.course_id = p_course_id AND s.university_id = v_uni),
         (SELECT count(*) FROM public.enrollments e
            JOIN public.sections s ON s.id = e.section_id AND s.university_id = e.university_id
          WHERE s.course_id = p_course_id AND e.university_id = v_uni),
         (SELECT count(*) FROM public.assessments a WHERE a.course_id = p_course_id AND a.university_id = v_uni),
         (SELECT count(*) FROM public.marks m
            JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
          WHERE a.course_id = p_course_id AND m.university_id = v_uni),
         (SELECT count(*) FROM public.evaluation_periods ep WHERE ep.course_id = p_course_id AND ep.university_id = v_uni),
         (SELECT count(*) FROM public.slots sl
            JOIN public.evaluation_periods ep ON ep.id = sl.period_id AND ep.university_id = sl.university_id
          WHERE ep.course_id = p_course_id AND sl.university_id = v_uni),
         (SELECT count(*) FROM public.bookings b WHERE b.period_id IN (
            SELECT ep.id FROM public.evaluation_periods ep
            WHERE ep.course_id = p_course_id AND ep.university_id = v_uni))
    INTO v_sections, v_enrollments, v_assessments, v_marks, v_periods, v_slots, v_bookings;

  IF NOT p_force THEN
    IF EXISTS (
      SELECT 1 FROM public.marks m
      JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
      WHERE a.course_id = p_course_id AND m.university_id = v_uni
        AND m.score IS NOT NULL AND a.visibility = 'students'
    ) THEN
      RAISE EXCEPTION 'marks_protected';
    END IF;
  END IF;

  -- Project dashboards reference the Course (section FK is RESTRICT), so
  -- remove them before sections; child rows cascade with each dashboard.
  DELETE FROM public.project_dashboards
  WHERE course_id = p_course_id AND university_id = v_uni;

  -- Sections first (each removal cascades its roster, announcements,
  -- assessments/marks, periods/slots/bookings and invites).
  FOR v_section IN
    SELECT id FROM public.sections
    WHERE course_id = p_course_id AND university_id = v_uni
  LOOP
    PERFORM private.delete_section_cascade(v_section.id, true);
  END LOOP;

  -- Course-wide assessments (section_id IS NULL) carry their own marks.
  DELETE FROM public.mark_history mh
  USING public.marks m, public.assessments a
  WHERE a.course_id = p_course_id AND a.section_id IS NULL
    AND a.university_id = v_uni
    AND m.assessment_id = a.id AND m.university_id = v_uni
    AND mh.mark_id = m.id AND mh.university_id = v_uni;

  DELETE FROM public.marks m
  USING public.assessments a
  WHERE a.course_id = p_course_id AND a.section_id IS NULL
    AND a.university_id = v_uni
    AND m.assessment_id = a.id AND m.university_id = v_uni;

  DELETE FROM public.import_rows ir
  USING public.import_batches ib, public.assessments a
  WHERE a.course_id = p_course_id AND a.section_id IS NULL
    AND a.university_id = v_uni
    AND ib.assessment_id = a.id AND ib.university_id = v_uni
    AND ir.batch_id = ib.id AND ir.university_id = v_uni;

  DELETE FROM public.import_batches ib
  USING public.assessments a
  WHERE a.course_id = p_course_id AND a.section_id IS NULL
    AND a.university_id = v_uni
    AND ib.assessment_id = a.id AND ib.university_id = v_uni;

  DELETE FROM public.assessments
  WHERE course_id = p_course_id AND section_id IS NULL AND university_id = v_uni;

  -- Any periods of this course are section-tied in practice; clear strays
  -- defensively so the FK always lets the course row go.
  DELETE FROM public.swap_requests sr
  USING public.bookings b
  WHERE b.period_id IN (
      SELECT ep.id FROM public.evaluation_periods ep
      WHERE ep.course_id = p_course_id AND ep.university_id = v_uni)
    AND sr.university_id = v_uni
    AND (sr.from_booking_id = b.id OR sr.to_booking_id = b.id);

  DELETE FROM public.bookings
  WHERE period_id IN (
    SELECT ep.id FROM public.evaluation_periods ep
    WHERE ep.course_id = p_course_id AND ep.university_id = v_uni
  ) AND university_id = v_uni;

  DELETE FROM public.waitlist_entries w
  USING public.slots s
  WHERE s.period_id IN (
      SELECT ep.id FROM public.evaluation_periods ep
      WHERE ep.course_id = p_course_id AND ep.university_id = v_uni)
    AND w.slot_id = s.id AND w.university_id = v_uni;

  DELETE FROM public.slots
  WHERE period_id IN (
    SELECT ep.id FROM public.evaluation_periods ep
    WHERE ep.course_id = p_course_id AND ep.university_id = v_uni
  ) AND university_id = v_uni;

  DELETE FROM public.evaluation_periods
  WHERE course_id = p_course_id AND university_id = v_uni;


  DELETE FROM public.courses
  WHERE id = p_course_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'academics.course.deleted',
    'course', p_course_id,
    jsonb_build_object('course_code', v_code, 'sections', v_sections, 'enrollments', v_enrollments,
                       'assessments', v_assessments, 'marks', v_marks, 'periods', v_periods,
                       'slots', v_slots, 'bookings', v_bookings, 'force', p_force));
END $function$;

-- private/delete_enrollment.sql
CREATE OR REPLACE FUNCTION private.delete_enrollment(p_enrollment_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_course_id uuid;
  v_section_id uuid;
  v_student_email text;
  v_status text;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT e.university_id, s.course_id, e.section_id, pr.email, e.status
    INTO v_uni, v_course_id, v_section_id, v_student_email, v_status
  FROM public.enrollments e
  JOIN public.sections s ON s.id = e.section_id AND s.university_id = e.university_id
  LEFT JOIN public.profiles pr ON pr.id = e.profile_id
  WHERE e.id = p_enrollment_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  PERFORM private.assert_course_delete_permission(v_uni, v_course_id);

  DELETE FROM public.enrollments WHERE id = p_enrollment_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'academics.enrollment.deleted',
    'enrollment', p_enrollment_id,
    jsonb_build_object('section_id', v_section_id, 'status', v_status, 'student_email', v_student_email));
END $function$;

-- private/delete_evaluation_period.sql
CREATE OR REPLACE FUNCTION private.delete_evaluation_period(p_period_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_course_id uuid;
  v_title text;
  v_slots int; v_bookings int;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT ep.university_id, ep.course_id, ep.title INTO v_uni, v_course_id, v_title
  FROM public.evaluation_periods ep WHERE ep.id = p_period_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  PERFORM private.assert_period_manage_permission(v_uni, v_course_id);

  SELECT (SELECT count(*) FROM public.slots s WHERE s.period_id = p_period_id AND s.university_id = v_uni),
         (SELECT count(*) FROM public.bookings b WHERE b.period_id = p_period_id AND b.university_id = v_uni)
    INTO v_slots, v_bookings;

  DELETE FROM public.swap_requests sr
  USING public.bookings b
  WHERE b.period_id = p_period_id
    AND b.university_id = v_uni
    AND sr.university_id = v_uni
    AND (sr.from_booking_id = b.id OR sr.to_booking_id = b.id);

  DELETE FROM public.bookings
  WHERE period_id = p_period_id AND university_id = v_uni;

  DELETE FROM public.waitlist_entries w
  USING public.slots s
  WHERE s.period_id = p_period_id
    AND s.university_id = v_uni
    AND w.slot_id = s.id
    AND w.university_id = v_uni;

  DELETE FROM public.slots
  WHERE period_id = p_period_id AND university_id = v_uni;

  DELETE FROM public.evaluation_periods
  WHERE id = p_period_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'booking.period.deleted',
    'period', p_period_id,
    jsonb_build_object('title', v_title, 'slots_released', v_slots, 'bookings_released', v_bookings));
END $function$;

-- private/delete_project_dashboard.sql
CREATE OR REPLACE FUNCTION private.delete_project_dashboard(p_dashboard_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards; v_groups integer;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT count(*) INTO v_groups FROM public.project_groups WHERE university_id = v_dash.university_id AND dashboard_id = v_dash.id;
  INSERT INTO public.audit_log(university_id, created_by, actor_id, event_type, target_type, target_id, payload)
  VALUES (v_dash.university_id, v_actor.id, v_actor.id, 'project.dashboard.deleted', 'project_dashboard', v_dash.id, jsonb_build_object('title', v_dash.title, 'groups', v_groups));
  DELETE FROM public.project_dashboards WHERE id = v_dash.id;
END $function$;

-- private/delete_project_group.sql
CREATE OR REPLACE FUNCTION private.delete_project_group(p_group_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;

  INSERT INTO public.audit_log(university_id, created_by, actor_id, event_type, target_type, target_id, payload)
  VALUES (v_group.university_id, v_actor.id, v_actor.id, 'project.group.deleted', 'project_group', v_group.id, jsonb_build_object('group_id', v_group.group_id, 'title', v_group.project_title, 'dashboard_id', v_group.dashboard_id));
  DELETE FROM public.project_groups WHERE id = v_group.id;
END $function$;

-- private/delete_project_link.sql
CREATE OR REPLACE FUNCTION private.delete_project_link(p_group_id uuid, p_link_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_is_staff boolean; v_link public.project_links;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  IF NOT v_is_staff THEN
    IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
    IF v_group.leader_member_id IS DISTINCT FROM (SELECT id FROM public.project_group_members WHERE group_id = v_group.id AND profile_id = v_actor.id) THEN RAISE EXCEPTION 'not_leader'; END IF;
    IF NOT private.project_student_content_allowed(v_group, v_dash) THEN RAISE EXCEPTION 'edit_not_allowed'; END IF;
  END IF;

  SELECT * INTO v_link FROM public.project_links WHERE id = p_link_id AND university_id = v_group.university_id AND group_id = v_group.id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  DELETE FROM public.project_links WHERE id = v_link.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, CASE WHEN v_is_staff THEN 'ta' ELSE 'student' END, v_actor.display_name, 'project.link.changed', 'link', v_link.id, v_link.title, true, jsonb_build_object('title', v_link.title, 'url', v_link.url, 'deleted', true), NULL);
END $function$;

-- private/delete_project_review.sql
CREATE OR REPLACE FUNCTION private.delete_project_review(p_review_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_review public.project_reviews; v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_review FROM public.project_reviews WHERE id = p_review_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_review.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  UPDATE public.project_reviews SET deleted_at = now() WHERE id = v_review.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_review.group_id, v_actor.id, 'ta', v_actor.display_name, 'project.review.deleted', 'review', v_review.id, '', v_review.visibility = 'public', NULL, NULL);
END $function$;

-- private/delete_section_cascade.sql
CREATE OR REPLACE FUNCTION private.delete_section_cascade(p_section_id uuid, p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_course_id uuid;
  v_code text;
  v_enrollments int; v_assessments int; v_marks int; v_announcements int;
  v_invites int; v_periods int; v_slots int; v_bookings int;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT s.university_id, s.course_id, s.section_code INTO v_uni, v_course_id, v_code
  FROM public.sections s WHERE s.id = p_section_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  PERFORM private.assert_course_delete_permission(v_uni, v_course_id);

  -- Authoritative child counts BEFORE deletion (audit payload).
  SELECT (SELECT count(*) FROM public.enrollments e WHERE e.section_id = p_section_id AND e.university_id = v_uni),
         (SELECT count(*) FROM public.assessments a WHERE a.section_id = p_section_id AND a.university_id = v_uni),
         (SELECT count(*) FROM public.marks m
            JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
          WHERE a.section_id = p_section_id AND a.university_id = v_uni),
         (SELECT count(*) FROM public.announcements an WHERE an.section_id = p_section_id AND an.university_id = v_uni),
         (SELECT count(*) FROM public.enrollment_invites i WHERE i.section_id = p_section_id AND i.university_id = v_uni),
         (SELECT count(*) FROM public.evaluation_periods ep WHERE ep.section_id = p_section_id AND ep.university_id = v_uni),
         (SELECT count(*) FROM public.slots sl
            JOIN public.evaluation_periods ep ON ep.id = sl.period_id AND ep.university_id = sl.university_id
          WHERE ep.section_id = p_section_id AND ep.university_id = v_uni),
         (SELECT count(*) FROM public.bookings b
            JOIN public.evaluation_periods ep ON ep.id = b.period_id AND ep.university_id = b.university_id
          WHERE ep.section_id = p_section_id AND ep.university_id = v_uni)
    INTO v_enrollments, v_assessments, v_marks, v_announcements, v_invites, v_periods, v_slots, v_bookings;

  -- Released marks must never be silently destroyed.
  IF NOT p_force THEN
    IF EXISTS (
      SELECT 1 FROM public.marks m
      JOIN public.assessments a ON a.id = m.assessment_id AND a.university_id = m.university_id
      WHERE a.section_id = p_section_id AND a.university_id = v_uni
        AND m.score IS NOT NULL AND a.visibility = 'students'
    ) THEN
      RAISE EXCEPTION 'marks_protected';
    END IF;
  END IF;

  -- Swap requests, bookings, waitlists, slots and periods of this section.
  DELETE FROM public.swap_requests sr
  USING public.bookings b
  WHERE b.university_id = v_uni
    AND b.period_id IN (
      SELECT ep.id FROM public.evaluation_periods ep
      WHERE ep.section_id = p_section_id AND ep.university_id = v_uni
    )
    AND sr.university_id = v_uni
    AND (sr.from_booking_id = b.id OR sr.to_booking_id = b.id);

  DELETE FROM public.bookings b
  USING public.evaluation_periods ep
  WHERE b.period_id = ep.id
    AND b.university_id = v_uni
    AND ep.section_id = p_section_id
    AND ep.university_id = v_uni;

  DELETE FROM public.waitlist_entries w
  USING public.slots s, public.evaluation_periods ep
  WHERE s.period_id = ep.id
    AND ep.section_id = p_section_id
    AND s.university_id = v_uni
    AND ep.university_id = v_uni
    AND w.slot_id = s.id
    AND w.university_id = v_uni;

  DELETE FROM public.slots s
  USING public.evaluation_periods ep
  WHERE s.period_id = ep.id
    AND ep.section_id = p_section_id
    AND s.university_id = v_uni
    AND ep.university_id = v_uni;

  DELETE FROM public.evaluation_periods
  WHERE section_id = p_section_id AND university_id = v_uni;

  -- Marks, import rows and assessments of this section.
  DELETE FROM public.mark_history mh
  USING public.marks m, public.assessments a
  WHERE m.assessment_id = a.id
    AND a.section_id = p_section_id
    AND m.university_id = v_uni
    AND a.university_id = v_uni
    AND mh.mark_id = m.id
    AND mh.university_id = v_uni;

  DELETE FROM public.marks m
  USING public.assessments a
  WHERE m.assessment_id = a.id
    AND a.section_id = p_section_id
    AND m.university_id = v_uni
    AND a.university_id = v_uni;

  DELETE FROM public.import_rows ir
  USING public.import_batches ib, public.assessments a
  WHERE ib.assessment_id = a.id
    AND a.section_id = p_section_id
    AND ib.university_id = v_uni
    AND a.university_id = v_uni
    AND ir.batch_id = ib.id
    AND ir.university_id = v_uni;

  DELETE FROM public.import_batches ib
  USING public.assessments a
  WHERE ib.assessment_id = a.id
    AND a.section_id = p_section_id
    AND ib.university_id = v_uni
    AND a.university_id = v_uni;

  DELETE FROM public.assessments
  WHERE section_id = p_section_id AND university_id = v_uni;

  DELETE FROM public.announcements
  WHERE section_id = p_section_id AND university_id = v_uni;

  DELETE FROM public.enrollment_invites
  WHERE section_id = p_section_id AND university_id = v_uni;


  DELETE FROM public.enrollments
  WHERE section_id = p_section_id AND university_id = v_uni;

  DELETE FROM public.sections
  WHERE id = p_section_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'academics.section.deleted',
    'section', p_section_id,
    jsonb_build_object('section_code', v_code, 'enrollments', v_enrollments, 'assessments', v_assessments,
                       'marks', v_marks, 'announcements', v_announcements, 'invites', v_invites,
                       'periods', v_periods, 'slots', v_slots, 'bookings', v_bookings, 'force', p_force));
END $function$;

-- private/delete_slot.sql
CREATE OR REPLACE FUNCTION private.delete_slot(p_slot_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_period_id uuid;
  v_course_id uuid;
  v_starts timestamptz;
  v_bookings int;
BEGIN
  SELECT p.id INTO v_profile_id
  FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'unauthenticated' USING ERRCODE = '42501'; END IF;

  SELECT s.university_id, s.period_id, ep.course_id, s.starts_at
    INTO v_uni, v_period_id, v_course_id, v_starts
  FROM public.slots s
  JOIN public.evaluation_periods ep
    ON ep.id = s.period_id AND ep.university_id = s.university_id
  WHERE s.id = p_slot_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;

  PERFORM private.assert_period_manage_permission(v_uni, v_course_id);

  SELECT count(*)::int INTO v_bookings
  FROM public.bookings b WHERE b.slot_id = p_slot_id AND b.university_id = v_uni;

  DELETE FROM public.swap_requests sr
  USING public.bookings b
  WHERE b.slot_id = p_slot_id
    AND b.university_id = v_uni
    AND sr.university_id = v_uni
    AND (sr.from_booking_id = b.id OR sr.to_booking_id = b.id);

  DELETE FROM public.bookings
  WHERE slot_id = p_slot_id AND university_id = v_uni;

  DELETE FROM public.waitlist_entries
  WHERE slot_id = p_slot_id AND university_id = v_uni;

  DELETE FROM public.slots
  WHERE id = p_slot_id AND university_id = v_uni;

  PERFORM private.write_delete_audit(v_uni, v_profile_id, 'booking.slot.deleted',
    'slot', p_slot_id,
    jsonb_build_object('period_id', v_period_id, 'starts_at', v_starts, 'bookings_released', v_bookings));
END $function$;

-- private/duplicate_project_dashboard.sql
CREATE OR REPLACE FUNCTION private.duplicate_project_dashboard(p_dashboard_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards; v_new uuid; v_field record;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;

  INSERT INTO public.project_dashboards(university_id, created_by, course_id, section_id, title, description, instructions, status, opens_at, deadline_at, late_allowed, allow_edit_after_submission, allow_member_changes_after_submission, require_member_change_approval, allow_individual, allow_student_groups, min_members, max_members, group_id_prefix, group_id_seq)
  VALUES (v_dash.university_id, v_actor.id, v_dash.course_id, v_dash.section_id,
    left(v_dash.title || ' (copy)', 160), v_dash.description, v_dash.instructions, 'draft', v_dash.opens_at, v_dash.deadline_at, v_dash.late_allowed,
    v_dash.allow_edit_after_submission, v_dash.allow_member_changes_after_submission, v_dash.require_member_change_approval,
    v_dash.allow_individual, v_dash.allow_student_groups, v_dash.min_members, v_dash.max_members, v_dash.group_id_prefix, 0)
  RETURNING id INTO v_new;

  -- Settings + custom fields copied; groups, submissions, reviews and activity
  -- records are never copied.
  INSERT INTO public.project_dashboard_fields(university_id, created_by, dashboard_id, position, label, description, field_type, required, placeholder, options, is_system, kind, enabled)
  SELECT v_dash.university_id, v_actor.id, v_new, f.position, f.label, f.description, f.field_type, f.required, f.placeholder, f.options, f.is_system, f.kind, f.enabled
  FROM public.project_dashboard_fields f WHERE f.university_id = v_dash.university_id AND f.dashboard_id = v_dash.id AND f.deleted_at IS NULL;

  PERFORM private.project_log(v_dash.university_id, v_new, NULL, v_actor.id, 'ta', v_actor.display_name, 'project.dashboard.duplicated', 'dashboard', v_new, left(v_dash.title || ' (copy)', 160), false, NULL, jsonb_build_object('source_dashboard_id', v_dash.id));
  RETURN v_new;
END $function$;

-- private/is_course_enrolled.sql
CREATE OR REPLACE FUNCTION private.is_course_enrolled(p_course_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT EXISTS(SELECT 1 FROM public.enrollments e JOIN public.sections s ON s.id = e.section_id WHERE s.university_id IN (SELECT private.current_university_ids()) AND s.course_id = p_course_id AND e.profile_id = (SELECT id FROM public.profiles WHERE auth_user_id = (SELECT auth.uid())) AND e.status = 'active') $function$;

-- private/next_project_group_id.sql
CREATE OR REPLACE FUNCTION private.next_project_group_id(p_dashboard_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF btrim(v_dash.group_id_prefix) = '' THEN RAISE EXCEPTION 'prefix_required'; END IF;
  RETURN private.project_next_group_id_candidate(v_dash.university_id, v_dash.id, v_dash.group_id_prefix, v_dash.group_id_seq + 1);
END $function$;

-- private/period_booking_overview.sql
CREATE OR REPLACE FUNCTION private.period_booking_overview(p_period_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period public.evaluation_periods%ROWTYPE;
  v_is_staff boolean := false;
  v_can_manage boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep WHERE ep.id = p_period_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;

  v_is_staff := private.is_platform_admin() OR private.is_course_staff(v_period.course_id);
  v_can_manage := private.is_platform_admin()
    OR (v_is_staff AND private.has_permission(v_period.university_id,'booking.manage_period'));
  IF NOT (v_can_manage OR v_is_staff OR private.is_enrolled(v_period.section_id)) THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  RETURN jsonb_build_object(
    'period', (
      SELECT jsonb_build_object(
        'id', ep.id, 'title', ep.title,
        'course_id', ep.course_id, 'section_id', ep.section_id,
        'starts_at', ep.starts_at, 'ends_at', ep.ends_at,
        'cutoff_hours', ep.cutoff_hours,
        'course_code', o.code, 'course_title', o.title, 'section_code', s.section_code
      )
      FROM public.evaluation_periods ep
      JOIN public.sections s ON s.university_id = ep.university_id AND s.id = ep.section_id
      JOIN public.courses o ON o.university_id = ep.university_id AND o.id = ep.course_id
      WHERE ep.id = v_period.id
    ),
    'can_manage', v_can_manage,
    -- Evaluator contact details are staff-only. Students never receive the
    -- evaluator list: they learn only their own evaluator after booking.
    'evaluators', CASE WHEN v_is_staff THEN COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', e.id, 'name', e.name, 'email', e.email, 'phone', e.phone,
        'contact_note', e.contact_note, 'position', e.position
      ) ORDER BY e.position ASC, e.id ASC)
      FROM public.evaluation_period_evaluators e
      WHERE e.university_id = v_period.university_id AND e.period_id = v_period.id
    ), '[]'::jsonb) ELSE '[]'::jsonb END,
    'slots', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'starts_at' ASC)
      FROM (
        SELECT jsonb_build_object(
          'id', sl.id,
          'starts_at', sl.starts_at,
          'ends_at', sl.ends_at,
          'capacity', sl.capacity,
          'location', sl.location,
          'booked', (
            SELECT count(*) FROM public.bookings b
            WHERE b.university_id = sl.university_id AND b.slot_id = sl.id AND b.status = 'active'
          ),
          'my_booking_id', (
            SELECT b.id FROM public.bookings b
            WHERE b.university_id = sl.university_id AND b.slot_id = sl.id
              AND b.student_id = v_profile_id AND b.status = 'active'
            LIMIT 1
          ),
          -- Only the caller's own booking exposes evaluator data to students.
          'my_evaluator', (
            SELECT CASE WHEN ev.id IS NULL THEN NULL ELSE jsonb_build_object(
              'id', ev.id, 'name', ev.name, 'email', ev.email,
              'phone', ev.phone, 'contact_note', ev.contact_note
            ) END
            FROM public.bookings b2
            LEFT JOIN public.evaluation_period_evaluators ev
              ON ev.university_id = b2.university_id AND ev.id = b2.evaluator_id
            WHERE b2.university_id = sl.university_id AND b2.slot_id = sl.id
              AND b2.student_id = v_profile_id AND b2.status = 'active'
            LIMIT 1
          ),
          'seats', CASE WHEN v_is_staff THEN COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
              'id', ss.id,
              'seat_number', ss.seat_number,
              'evaluator_id', ss.evaluator_id,
              'evaluator_name', ev2.name,
              'booking_id', b3.id,
              'student_name', pr2.display_name,
              'student_email', pr2.email,
              'status', b3.status
            ) ORDER BY ss.seat_number ASC)
            FROM public.slot_seats ss
            LEFT JOIN public.evaluation_period_evaluators ev2
              ON ev2.university_id = ss.university_id AND ev2.id = ss.evaluator_id
            LEFT JOIN public.bookings b3
              ON b3.university_id = ss.university_id AND b3.seat_id = ss.id AND b3.status = 'active'
            LEFT JOIN public.profiles pr2 ON pr2.id = b3.student_id
            WHERE ss.university_id = sl.university_id AND ss.slot_id = sl.id
          ), '[]'::jsonb) ELSE '[]'::jsonb END
        ) AS row_json
        FROM public.slots sl
        WHERE sl.university_id = v_period.university_id AND sl.period_id = v_period.id
      ) slot_rows
    ), '[]'::jsonb),
    'students', CASE WHEN v_is_staff THEN COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'slot_starts_at' ASC,
                                private.natural_sort_key(row_json->>'student_email') ASC)
      FROM (
        SELECT jsonb_build_object(
          'slot_id', b.slot_id,
          'slot_starts_at', sl.starts_at,
          'student_name', pr.display_name,
          'student_email', pr.email,
          'booked_at', b.created_at,
          'status', b.status,
          'booking_id', b.id,
          'seat_number', ss.seat_number,
          'evaluator_id', b.evaluator_id,
          'evaluator_name', ev.name
        ) AS row_json
        FROM public.bookings b
        JOIN public.slots sl ON sl.university_id = b.university_id AND sl.id = b.slot_id
        JOIN public.profiles pr ON pr.id = b.student_id
        LEFT JOIN public.slot_seats ss ON ss.university_id = b.university_id AND ss.id = b.seat_id
        LEFT JOIN public.evaluation_period_evaluators ev
          ON ev.university_id = b.university_id AND ev.id = b.evaluator_id
        WHERE b.university_id = v_period.university_id AND b.period_id = v_period.id
          AND b.status = 'active'
      ) booking_rows
    ), '[]'::jsonb) ELSE '[]'::jsonb END
  );
END $function$;

-- private/project_assert_course.sql
CREATE OR REPLACE FUNCTION private.project_assert_course(p_university_id uuid, p_course_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM public.courses o WHERE o.university_id = p_university_id AND o.id = p_course_id) THEN RAISE EXCEPTION 'not_found'; END IF;
END $function$;

-- private/project_dashboard_manageable.sql
CREATE OR REPLACE FUNCTION private.project_dashboard_manageable(p_dashboard_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT EXISTS(SELECT 1 FROM public.project_dashboards d WHERE d.id = p_dashboard_id AND d.deleted_at IS NULL AND (private.is_course_staff(d.course_id) OR private.is_platform_admin())) $function$;

-- private/project_dashboard_readable.sql
CREATE OR REPLACE FUNCTION private.project_dashboard_readable(p_dashboard_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT EXISTS(SELECT 1 FROM public.project_dashboards d WHERE d.id = p_dashboard_id AND d.deleted_at IS NULL AND ((d.status IN ('published','closed') AND (CASE WHEN d.section_id IS NOT NULL THEN private.is_enrolled(d.section_id) ELSE private.is_course_enrolled(d.course_id) END)) OR private.is_course_staff(d.course_id) OR private.is_platform_admin())) $function$;

-- private/project_eligible_students.sql
CREATE OR REPLACE FUNCTION private.project_eligible_students(p_dashboard_id uuid)
 RETURNS TABLE(profile_id uuid, display_name text, roll_no text, email text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards; v_is_staff boolean;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  IF NOT v_is_staff THEN
    IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
    IF v_dash.status <> 'published' THEN RAISE EXCEPTION 'not_published'; END IF;
    IF (CASE WHEN v_dash.section_id IS NOT NULL THEN private.is_enrolled(v_dash.section_id) ELSE private.is_course_enrolled(v_dash.course_id) END) = false THEN RAISE EXCEPTION 'student_not_enrolled'; END IF;
  END IF;

  RETURN QUERY
  SELECT DISTINCT p.id,
    p.display_name,
    coalesce(nullif(btrim(p.roll_no), ''), split_part(p.email, '@', 1)) AS roll_no,
    p.email
  FROM public.enrollments e
  JOIN public.profiles p ON p.id = e.profile_id AND p.university_id = e.university_id AND p.deleted_at IS NULL
  WHERE e.university_id = v_dash.university_id
    AND e.status = 'active'
    AND p.id <> v_actor.id
    AND (CASE WHEN v_dash.section_id IS NOT NULL THEN e.section_id = v_dash.section_id
              ELSE e.section_id IN (SELECT s.id FROM public.sections s WHERE s.university_id = v_dash.university_id AND s.course_id = v_dash.course_id) END)
    AND NOT EXISTS(
      SELECT 1 FROM public.project_group_members m
      JOIN public.project_groups g ON g.id = m.group_id AND g.university_id = m.university_id
      JOIN public.project_dashboards d ON d.id = g.dashboard_id AND d.university_id = g.university_id
      WHERE d.university_id = v_dash.university_id AND d.course_id = v_dash.course_id
        AND g.deleted_at IS NULL AND g.archived_at IS NULL
        AND m.profile_id = p.id
    )
  ORDER BY p.display_name, coalesce(nullif(btrim(p.roll_no), ''), split_part(p.email, '@', 1)) NULLS LAST;
END $function$;

-- private/project_validate_members.sql
CREATE OR REPLACE FUNCTION private.project_validate_members(p_university_id uuid, p_course_id uuid, p_section_id uuid, p_group_id uuid, p_members jsonb, p_max_size integer)
 RETURNS TABLE(profile_id uuid, member_name text, member_reg_no text, member_email text, member_role text, member_resp text, member_pos integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_item jsonb; v_count integer := 0; v_seen text[] := '{}'; v_norm text; v_pid text; v_pid_uuid uuid; v_profile public.profiles; v_name text; v_reg text; v_role text; v_resp text;
BEGIN
  IF p_members IS NULL OR jsonb_typeof(p_members) <> 'array' OR jsonb_array_length(p_members) = 0 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF jsonb_array_length(p_members) > p_max_size THEN RAISE EXCEPTION 'group_full'; END IF;
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_members) LOOP
    v_count := v_count + 1;
    IF v_count > 50 THEN RAISE EXCEPTION 'group_full'; END IF;
    v_name := left(btrim(coalesce(v_item ->> 'name', '')), 120);
    v_reg := left(btrim(coalesce(v_item ->> 'reg_no', v_item ->> 'regNo', '')), 40);
    v_role := left(btrim(coalesce(v_item ->> 'member_role', v_item ->> 'memberRole', 'member')), 80);
    v_resp := left(btrim(coalesce(v_item ->> 'responsibilities', '')), 500);
    v_pid := btrim(coalesce(v_item ->> 'profile_id', v_item ->> 'profileId', ''));

    IF v_pid = '' THEN
      IF v_name = '' OR v_reg = '' THEN RAISE EXCEPTION 'invalid_input'; END IF;
    ELSE
      IF v_pid !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN RAISE EXCEPTION 'invalid_input'; END IF;
      v_pid_uuid := v_pid::uuid;
      SELECT * INTO v_profile FROM public.profiles WHERE id = v_pid_uuid AND university_id = p_university_id AND deleted_at IS NULL;
      IF NOT FOUND THEN RAISE EXCEPTION 'student_not_found'; END IF;
      v_norm := v_pid_uuid::text;
      IF v_norm = ANY (v_seen) THEN RAISE EXCEPTION 'duplicate_member'; END IF;
      v_seen := array_append(v_seen, v_norm);
    END IF;

    IF v_pid_uuid IS NULL THEN
      v_norm := regexp_replace(lower(v_reg), '[^a-z0-9]', '', 'g');
      IF v_norm = ANY (v_seen) THEN RAISE EXCEPTION 'duplicate_member'; END IF;
      v_seen := array_append(v_seen, v_norm);
      v_pid_uuid := private.project_resolve_member(p_university_id, v_reg);
      IF v_pid_uuid IS NULL THEN RAISE EXCEPTION 'student_not_found'; END IF;
      SELECT * INTO v_profile FROM public.profiles WHERE id = v_pid_uuid;
    END IF;

    IF NOT EXISTS(
      SELECT 1 FROM public.enrollments e JOIN public.sections s ON s.id = e.section_id
      WHERE s.university_id = p_university_id AND s.course_id = p_course_id
        AND (p_section_id IS NULL OR s.id = p_section_id)
        AND e.profile_id = v_pid_uuid AND e.status = 'active'
    ) THEN RAISE EXCEPTION 'student_not_enrolled'; END IF;
    IF EXISTS(
      SELECT 1 FROM public.project_group_members m
      JOIN public.project_groups g ON g.id = m.group_id AND g.university_id = m.university_id
      JOIN public.project_dashboards d ON d.id = g.dashboard_id AND d.university_id = g.university_id
      WHERE d.university_id = p_university_id AND d.course_id = p_course_id
        AND g.deleted_at IS NULL AND g.archived_at IS NULL
        AND (p_group_id IS NULL OR g.id <> p_group_id)
        AND m.profile_id = v_pid_uuid
    ) THEN RAISE EXCEPTION 'student_in_group'; END IF;

    profile_id := v_pid_uuid;
    member_name := coalesce(nullif(btrim(coalesce(v_profile.display_name, '')), ''), v_name);
    member_reg_no := coalesce(nullif(btrim(coalesce(v_profile.roll_no, '')), ''), nullif(v_reg, ''), split_part(v_profile.email, '@', 1));
    member_email := v_profile.email;
    member_role := v_role;
    member_resp := v_resp;
    member_pos := v_count - 1;
    RETURN NEXT;

    v_pid_uuid := NULL;
  END LOOP;
END $function$;

-- private/reassign_booking_evaluator.sql
CREATE OR REPLACE FUNCTION private.reassign_booking_evaluator(p_booking_id uuid, p_evaluator_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_booking public.bookings%ROWTYPE;
  v_period public.evaluation_periods%ROWTYPE;
  v_old_evaluator_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT b.* INTO v_booking FROM public.bookings b WHERE b.id = p_booking_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT ep.* INTO v_period FROM public.evaluation_periods ep
   WHERE ep.university_id = v_booking.university_id AND ep.id = v_booking.period_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_booking.university_id,'booking.manage_period'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF v_booking.status <> 'active' THEN RAISE EXCEPTION 'not_active'; END IF;
  IF p_evaluator_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.evaluation_period_evaluators e
    WHERE e.university_id = v_booking.university_id AND e.period_id = v_booking.period_id
      AND e.id = p_evaluator_id
  ) THEN
    RAISE EXCEPTION 'invalid_evaluator';
  END IF;

  v_old_evaluator_id := v_booking.evaluator_id;
  UPDATE public.bookings b SET evaluator_id = p_evaluator_id WHERE b.id = p_booking_id;
  UPDATE public.slot_seats ss SET evaluator_id = p_evaluator_id
  WHERE ss.university_id = v_booking.university_id AND ss.id = v_booking.seat_id;

  PERFORM private.write_delete_audit(v_booking.university_id, v_profile_id,
    'booking.evaluator.reassigned', 'booking', p_booking_id,
    jsonb_build_object('from', v_old_evaluator_id, 'to', p_evaluator_id));
END $function$;

-- private/redistribute_booking_evaluators.sql
CREATE OR REPLACE FUNCTION private.redistribute_booking_evaluators(p_period_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period public.evaluation_periods%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep
  WHERE ep.id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_period.university_id, 'booking.manage_period'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  -- Active bookings get one global round-robin; free seats follow the same
  -- rotation. Counts differ by at most one across the whole roster.
  PERFORM private.balance_period_evaluators(p_period_id);
END $function$;

-- private/remove_period_evaluator.sql
CREATE OR REPLACE FUNCTION private.remove_period_evaluator(p_period_id uuid, p_evaluator_id uuid, p_replacement_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period public.evaluation_periods%ROWTYPE;
  v_bookings integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep WHERE ep.id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_period.university_id,'booking.manage_period'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.evaluation_period_evaluators e
    WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id
      AND e.id = p_evaluator_id
  ) THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  SELECT count(*)::integer INTO v_bookings
  FROM public.bookings b
  WHERE b.university_id = v_period.university_id AND b.period_id = p_period_id
    AND b.status = 'active' AND b.evaluator_id = p_evaluator_id;

  IF v_bookings > 0 THEN
    IF p_replacement_id IS NULL OR p_replacement_id = p_evaluator_id THEN
      RAISE EXCEPTION 'evaluator_has_bookings';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.evaluation_period_evaluators e
      WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id
        AND e.id = p_replacement_id
    ) THEN
      RAISE EXCEPTION 'invalid_evaluator';
    END IF;
    PERFORM private.bulk_reassign_evaluator(p_period_id, p_evaluator_id, p_replacement_id);
  ELSIF p_replacement_id IS NOT NULL THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  DELETE FROM public.evaluation_period_evaluators e
  WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id
    AND e.id = p_evaluator_id;

  PERFORM private.rebuild_slot_seats(p_period_id);
  PERFORM private.write_delete_audit(v_period.university_id, v_profile_id,
    'booking.evaluator.deleted', 'evaluator', p_evaluator_id,
    jsonb_build_object('period_id', p_period_id, 'bookings_moved', v_bookings,
                       'replacement', p_replacement_id));
END $function$;

-- private/remove_project_group_member.sql
CREATE OR REPLACE FUNCTION private.remove_project_group_member(p_group_id uuid, p_member_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_member public.project_group_members; v_is_staff boolean;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  SELECT * INTO v_member FROM public.project_group_members WHERE id = p_member_id AND university_id = v_group.university_id AND group_id = v_group.id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  IF NOT v_is_staff THEN
    IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
    IF v_group.leader_member_id IS DISTINCT FROM (SELECT id FROM public.project_group_members WHERE group_id = v_group.id AND profile_id = v_actor.id) THEN RAISE EXCEPTION 'not_leader'; END IF;
    IF v_group.submitted_at IS NOT NULL AND NOT v_dash.allow_member_changes_after_submission THEN RAISE EXCEPTION 'member_changes_locked'; END IF;
    IF v_dash.require_member_change_approval THEN RAISE EXCEPTION 'approval_required'; END IF;
    IF NOT private.project_student_content_allowed(v_group, v_dash) THEN RAISE EXCEPTION 'member_changes_locked'; END IF;
  END IF;

  PERFORM private.project_remove_member_inner(v_group, v_dash, v_member.id, v_actor, CASE WHEN v_is_staff THEN 'ta' ELSE 'student' END);
END $function$;

-- private/request_project_member_change.sql
CREATE OR REPLACE FUNCTION private.request_project_member_change(p_group_id uuid, p_request_type text, p_member jsonb, p_member_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_new uuid; v_count integer;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT v_dash.require_member_change_approval THEN RAISE EXCEPTION 'approval_not_required'; END IF;
  IF v_group.leader_member_id IS DISTINCT FROM (SELECT id FROM public.project_group_members WHERE group_id = v_group.id AND profile_id = v_actor.id) THEN RAISE EXCEPTION 'not_leader'; END IF;
  IF v_group.submitted_at IS NOT NULL AND NOT v_dash.allow_member_changes_after_submission THEN RAISE EXCEPTION 'member_changes_locked'; END IF;
  IF NOT private.project_student_content_allowed(v_group, v_dash) THEN RAISE EXCEPTION 'member_changes_locked'; END IF;
  IF p_request_type NOT IN ('add','remove') THEN RAISE EXCEPTION 'invalid_input'; END IF;

  IF p_request_type = 'add' THEN
    IF p_member IS NULL OR jsonb_typeof(p_member) <> 'object' THEN RAISE EXCEPTION 'invalid_input'; END IF;
    SELECT count(*) INTO v_count FROM public.project_group_members WHERE university_id = v_group.university_id AND group_id = v_group.id;
    IF v_count + 1 > v_dash.max_members THEN RAISE EXCEPTION 'group_full'; END IF;
    -- Pre-validate the candidate the same way the apply step will.
    PERFORM private.project_validate_members(v_dash.university_id, v_dash.course_id, v_dash.section_id, v_group.id, jsonb_build_array(p_member), v_dash.max_members);
    IF EXISTS(
      SELECT 1 FROM public.project_member_requests r
      WHERE r.group_id = v_group.id AND r.status = 'pending' AND r.request_type = 'add'
        AND (
          (coalesce(nullif(p_member ->> 'profile_id', ''), nullif(p_member ->> 'profileId', '')) IS NOT NULL
            AND coalesce(r.payload ->> 'profile_id', r.payload ->> 'profileId') = coalesce(p_member ->> 'profile_id', p_member ->> 'profileId'))
          OR (coalesce(nullif(p_member ->> 'reg_no', ''), nullif(p_member ->> 'regNo', '')) IS NOT NULL
            AND lower(coalesce(r.payload ->> 'reg_no', r.payload ->> 'regNo', '')) = lower(coalesce(p_member ->> 'reg_no', p_member ->> 'regNo')))
        )
    ) THEN RAISE EXCEPTION 'request_pending'; END IF;
  ELSE
    IF p_member_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.project_group_members WHERE id = p_member_id AND university_id = v_group.university_id AND group_id = v_group.id) THEN RAISE EXCEPTION 'not_found'; END IF;
    IF p_member_id = v_group.leader_member_id THEN RAISE EXCEPTION 'invalid_input'; END IF;
    IF EXISTS(SELECT 1 FROM public.project_member_requests r WHERE r.group_id = v_group.id AND r.status = 'pending' AND r.request_type = 'remove' AND r.member_id = p_member_id) THEN RAISE EXCEPTION 'request_pending'; END IF;
  END IF;

  INSERT INTO public.project_member_requests(university_id, created_by, group_id, request_type, payload, member_id, requested_by)
  VALUES (v_group.university_id, v_actor.id, v_group.id, p_request_type, coalesce(p_member, jsonb_build_object('member_id', p_member_id)), p_member_id, v_actor.id)
  RETURNING id INTO v_new;

  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'student', v_actor.display_name, 'project.member.request.created', 'member_request', v_new, v_group.group_id, true, NULL, jsonb_build_object('type', p_request_type, 'payload', coalesce(p_member, jsonb_build_object('member_id', p_member_id))));
  RETURN v_new;
END $function$;

-- private/save_period_evaluators.sql
CREATE OR REPLACE FUNCTION private.save_period_evaluators(p_period_id uuid, p_evaluators jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_period public.evaluation_periods%ROWTYPE;
  v_items jsonb;
  v_item jsonb;
  v_ids uuid[] := '{}'::uuid[];
  v_removed uuid[];
  v_id uuid;
  v_position integer;
  v_name text;
  v_email text;
  v_phone text;
  v_note text;
  v_count integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep WHERE ep.id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_period.university_id,'booking.manage_period'))
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  IF p_evaluators IS NULL OR jsonb_typeof(p_evaluators) <> 'array' THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;
  SELECT count(*)::integer INTO v_count FROM jsonb_array_elements(p_evaluators);
  IF v_count > 50 THEN RAISE EXCEPTION 'too_many_evaluators'; END IF;

  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_evaluators) AS x(item)
    WHERE jsonb_typeof(x.item) <> 'object'
       OR COALESCE(NULLIF(btrim(x.item->>'name'),''),'') = ''
       OR char_length(x.item->>'name') > 120
       OR (x.item->>'email') IS NOT NULL AND char_length(x.item->>'email') > 254
       OR (x.item->>'phone') IS NOT NULL AND char_length(x.item->>'phone') > 60
       OR (x.item->>'contact_note') IS NOT NULL AND char_length(x.item->>'contact_note') > 500
       OR (x.item->>'position') IS NULL
       OR (x.item->>'position') !~ '^[0-9]+$'
       OR (x.item->>'id') IS NOT NULL AND (x.item->>'id') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
  ) THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  -- Distinct positions and distinct supplied ids are required.
  IF (SELECT count(DISTINCT (x.item->>'position')::integer) FROM jsonb_array_elements(p_evaluators) AS x(item)) <> v_count THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;
  IF (SELECT count(DISTINCT x.item->>'id') FROM jsonb_array_elements(p_evaluators) AS x(item)
       WHERE x.item->>'id' IS NOT NULL)
     <> (SELECT count(*) FROM jsonb_array_elements(p_evaluators) AS x(item) WHERE x.item->>'id' IS NOT NULL) THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  -- Any supplied id must already belong to THIS period.
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_evaluators) AS x(item)
    WHERE x.item->>'id' IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.evaluation_period_evaluators e
        WHERE e.university_id = v_period.university_id
          AND e.period_id = p_period_id
          AND e.id = (x.item->>'id')::uuid
      )
  ) THEN
    RAISE EXCEPTION 'invalid_reference';
  END IF;

  SELECT COALESCE(array_agg((x.item->>'id')::uuid) FILTER (WHERE x.item->>'id' IS NOT NULL), '{}'::uuid[])
    INTO v_ids
  FROM jsonb_array_elements(p_evaluators) AS x(item);

  SELECT COALESCE(array_agg(e.id), '{}'::uuid[]) INTO v_removed
  FROM public.evaluation_period_evaluators e
  WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id
    AND NOT (e.id = ANY(v_ids));

  -- A booked evaluator is never removed implicitly; use remove_period_evaluator
  -- with a replacement so no booking changes without an explicit decision.
  IF EXISTS (
    SELECT 1 FROM public.bookings b
    WHERE b.university_id = v_period.university_id AND b.period_id = p_period_id
      AND b.status = 'active' AND b.evaluator_id = ANY(v_removed)
  ) THEN
    RAISE EXCEPTION 'evaluator_has_bookings';
  END IF;

  -- Two-phase position update so the unique (period, position) index never
  -- collides while rows are being reordered.
  UPDATE public.evaluation_period_evaluators e
  SET position = -e.position - 1
  WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id;

  DELETE FROM public.evaluation_period_evaluators e
  WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id
    AND e.id = ANY(v_removed);

  FOR v_item IN SELECT x.item FROM jsonb_array_elements(p_evaluators) AS x(item) LOOP
    v_id := NULLIF(v_item->>'id','')::uuid;
    v_position := (v_item->>'position')::integer;
    v_name := btrim(v_item->>'name');
    v_email := NULLIF(btrim(COALESCE(v_item->>'email','')),'');
    v_phone := NULLIF(btrim(COALESCE(v_item->>'phone','')),'');
    v_note := NULLIF(btrim(COALESCE(v_item->>'contact_note','')),'');

    IF v_id IS NULL THEN
      INSERT INTO public.evaluation_period_evaluators
        (university_id,period_id,created_by,name,email,phone,contact_note,position)
      VALUES (v_period.university_id,p_period_id,v_profile_id,v_name,v_email,v_phone,v_note,v_position);
    ELSE
      UPDATE public.evaluation_period_evaluators e
      SET name = v_name, email = v_email, phone = v_phone,
          contact_note = v_note, position = v_position
      WHERE e.university_id = v_period.university_id AND e.period_id = p_period_id AND e.id = v_id;
    END IF;
  END LOOP;

  PERFORM private.rebuild_slot_seats(p_period_id);
  PERFORM private.write_delete_audit(v_period.university_id, v_profile_id,
    'booking.evaluators.saved', 'period', p_period_id,
    jsonb_build_object('evaluators', v_count, 'removed', v_removed));
END $function$;

-- private/set_project_dashboard_status.sql
CREATE OR REPLACE FUNCTION private.set_project_dashboard_status(p_dashboard_id uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_status NOT IN ('draft','published','closed','archived') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  IF NOT (
    (v_dash.status = 'draft' AND p_status IN ('published','archived')) OR
    (v_dash.status = 'published' AND p_status IN ('draft','closed','archived')) OR
    (v_dash.status = 'closed' AND p_status IN ('published','archived')) OR
    (v_dash.status = 'archived' AND p_status = 'published')
  ) THEN RAISE EXCEPTION 'invalid_status'; END IF;

  UPDATE public.project_dashboards SET status = p_status WHERE id = v_dash.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, NULL, v_actor.id, 'ta', v_actor.display_name, 'project.dashboard.status', 'dashboard', v_dash.id, v_dash.title, false, jsonb_build_object('status', v_dash.status), jsonb_build_object('status', p_status));
END $function$;

-- private/set_project_deadline.sql
CREATE OR REPLACE FUNCTION private.set_project_deadline(p_dashboard_id uuid, p_opens_at timestamp with time zone, p_deadline_at timestamp with time zone, p_late_allowed boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_opens_at IS NOT NULL AND p_deadline_at IS NOT NULL AND p_deadline_at < p_opens_at THEN RAISE EXCEPTION 'invalid_input'; END IF;

  UPDATE public.project_dashboards SET opens_at = p_opens_at, deadline_at = p_deadline_at, late_allowed = coalesce(p_late_allowed, late_allowed) WHERE id = v_dash.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, NULL, v_actor.id, 'ta', v_actor.display_name, 'project.deadline.changed', 'dashboard', v_dash.id, v_dash.title, true,
    jsonb_build_object('opens_at', v_dash.opens_at, 'deadline_at', v_dash.deadline_at, 'late_allowed', v_dash.late_allowed),
    jsonb_build_object('opens_at', p_opens_at, 'deadline_at', p_deadline_at, 'late_allowed', coalesce(p_late_allowed, v_dash.late_allowed)));
END $function$;

-- private/set_project_group_leader.sql
CREATE OR REPLACE FUNCTION private.set_project_group_leader(p_group_id uuid, p_member_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_prev uuid;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.project_group_members WHERE id = p_member_id AND university_id = v_group.university_id AND group_id = v_group.id) THEN RAISE EXCEPTION 'not_found'; END IF;
  v_prev := v_group.leader_member_id;
  UPDATE public.project_groups SET leader_member_id = p_member_id WHERE id = v_group.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.leader.changed', 'group', v_group.id, v_group.group_id, true, jsonb_build_object('leader_member_id', v_prev), jsonb_build_object('leader_member_id', p_member_id));
END $function$;

-- private/set_project_group_status.sql
CREATE OR REPLACE FUNCTION private.set_project_group_status(p_group_id uuid, p_status text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_status NOT IN ('draft','submitted','under_review','revision_required','approved','in_progress','completed','rejected') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  UPDATE public.project_groups SET status = p_status WHERE id = v_group.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.status.changed', 'group', v_group.id, v_group.group_id, true, jsonb_build_object('status', v_group.status), jsonb_build_object('status', p_status));
END $function$;

-- private/staff_move_booking.sql
CREATE OR REPLACE FUNCTION private.staff_move_booking(p_booking_id uuid, p_slot_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor_id uuid;
  v_booking public.bookings%ROWTYPE;
  v_period public.evaluation_periods%ROWTYPE;
  v_slot public.slots%ROWTYPE;
  v_seat_id uuid;
  v_evaluator_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_actor_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_actor_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT b.* INTO v_booking FROM public.bookings b WHERE b.id = p_booking_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_booking.status <> 'active' THEN RAISE EXCEPTION 'not_active'; END IF;

  SELECT ep.* INTO v_period FROM public.evaluation_periods ep
  WHERE ep.university_id = v_booking.university_id AND ep.id = v_booking.period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (
    private.is_platform_admin()
    OR (private.is_course_staff(v_period.course_id)
        AND private.has_permission(v_period.university_id, 'booking.manage_period'))
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT s.* INTO v_slot FROM public.slots s
  WHERE s.university_id = v_period.university_id AND s.id = p_slot_id
    AND s.period_id = v_period.id;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_slot.id = v_booking.slot_id THEN RETURN; END IF;
  IF v_slot.ends_at <= now() THEN RAISE EXCEPTION 'slot_ended'; END IF;

  IF (SELECT count(*) FROM public.bookings b
      WHERE b.university_id = v_period.university_id AND b.slot_id = v_slot.id
        AND b.status = 'active') >= v_slot.capacity THEN
    RAISE EXCEPTION 'slot_full';
  END IF;

  SELECT ss.id, ss.evaluator_id INTO v_seat_id, v_evaluator_id
  FROM public.slot_seats ss
  WHERE ss.university_id = v_period.university_id AND ss.slot_id = v_slot.id
    AND NOT EXISTS (
      SELECT 1 FROM public.bookings b
      WHERE b.university_id = ss.university_id AND b.seat_id = ss.id AND b.status = 'active'
    )
  ORDER BY ss.seat_number ASC
  LIMIT 1
  FOR UPDATE OF ss;
  IF v_seat_id IS NULL THEN RAISE EXCEPTION 'seat_unavailable'; END IF;

  UPDATE public.bookings b
  SET slot_id = v_slot.id, seat_id = v_seat_id, evaluator_id = v_evaluator_id, updated_at = now()
  WHERE b.id = v_booking.id AND b.status = 'active';
  IF NOT FOUND THEN RAISE EXCEPTION 'not_active'; END IF;

  PERFORM private.write_delete_audit(
    v_period.university_id,
    v_actor_id,
    'booking.booking.moved',
    'booking',
    v_booking.id,
    jsonb_build_object(
      'period_id', v_period.id,
      'from_slot_id', v_booking.slot_id,
      'to_slot_id', v_slot.id,
      'from_seat_id', v_booking.seat_id,
      'to_seat_id', v_seat_id,
      'to_evaluator_id', v_evaluator_id
    )
  );
END $function$;

-- private/student_dashboard.sql
CREATE OR REPLACE FUNCTION private.student_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_result jsonb;
BEGIN
  SELECT p.id, p.university_id INTO v_profile_id, v_uni
  FROM public.profiles p
  WHERE p.auth_user_id = (SELECT auth.uid());

  IF v_profile_id IS NULL OR v_uni IS NULL THEN
    RAISE EXCEPTION 'profile not provisioned' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'latest_marks', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'recorded_at' DESC)
      FROM (
        SELECT jsonb_build_object(
          'assessment_title', a.title,
          'assessment_type', a.assessment_type,
          'course_code', o.code,
          'course_title', o.title,
          'course_id', o.id,
          'score', m.score,
          'total', a.total,
          'recorded_at', m.updated_at
        ) AS row_json
        FROM public.marks m
        JOIN public.assessments a
          ON a.university_id = m.university_id AND a.id = m.assessment_id
        JOIN public.courses o
          ON o.university_id = a.university_id AND o.id = a.course_id
        WHERE m.university_id = v_uni
          AND m.student_id = v_profile_id
          AND a.visibility = 'students'
          AND m.score IS NOT NULL
          AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.sections s
              ON s.university_id = e.university_id AND s.id = e.section_id
            WHERE e.university_id = v_uni
              AND e.profile_id = v_profile_id
              AND e.status = 'active'
              AND s.course_id = a.course_id
              AND (a.section_id IS NULL OR a.section_id = e.section_id)
          )
        ORDER BY m.updated_at DESC
        LIMIT 5
      ) marks_rows
    ), '[]'::jsonb),
    'announcements', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'created_at' DESC)
      FROM (
        SELECT jsonb_build_object(
          'id', an.id,
          'title', an.title,
          'body_html', an.body_html,
          'section_code', s.section_code,
          'course_code', o.code,
          'course_id', s.course_id,
          'created_at', an.created_at
        ) AS row_json
        FROM public.announcements an
        JOIN public.sections s
          ON s.university_id = an.university_id AND s.id = an.section_id
        JOIN public.courses o
          ON o.university_id = s.university_id AND o.id = s.course_id
        WHERE an.university_id = v_uni
          AND EXISTS (
            SELECT 1 FROM public.enrollments e
            WHERE e.university_id = v_uni
              AND e.section_id = an.section_id
              AND e.profile_id = v_profile_id
              AND e.status = 'active'
          )
        ORDER BY an.created_at DESC
        LIMIT 5
      ) announcement_rows
    ), '[]'::jsonb),
    'upcoming_assessments', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'created_at' ASC)
      FROM (
        SELECT jsonb_build_object(
          'id', a.id,
          'title', a.title,
          'assessment_type', a.assessment_type,
          'total', a.total,
          'weight', a.weight,
          'course_code', o.code,
          'course_id', o.id,
          'created_at', a.created_at
        ) AS row_json
        FROM public.assessments a
        JOIN public.courses o
          ON o.university_id = a.university_id AND o.id = a.course_id
        WHERE a.university_id = v_uni
          AND a.visibility = 'students'
          AND a.id NOT IN (
            SELECT m.assessment_id FROM public.marks m
            WHERE m.university_id = v_uni AND m.student_id = v_profile_id
          )
          AND EXISTS (
            SELECT 1 FROM public.enrollments e
            JOIN public.sections s
              ON s.university_id = e.university_id AND s.id = e.section_id
            WHERE e.university_id = v_uni
              AND e.profile_id = v_profile_id
              AND e.status = 'active'
              AND s.course_id = o.id
              AND (a.section_id IS NULL OR a.section_id = e.section_id)
          )
        ORDER BY a.created_at ASC
        LIMIT 5
      ) assessment_rows
    ), '[]'::jsonb),
    -- T-A006: upcoming slots of the student's enrolled sections (expand-only
    -- from the T-A005 [] placeholder). Availability count + own active booking.
    'evaluation_slots', COALESCE((
      SELECT jsonb_agg(row_json ORDER BY row_json->>'starts_at' ASC)
      FROM (
        SELECT jsonb_build_object(
          'period_id', ep.id,
          'period_title', ep.title,
          'slot_id', sl.id,
          'course_code', o.code,
          'course_id', ep.course_id,
          'starts_at', sl.starts_at,
          'ends_at', sl.ends_at,
          'location', sl.location,
          'capacity', sl.capacity,
          'booked', (
            SELECT count(*) FROM public.bookings b
            WHERE b.university_id = sl.university_id
              AND b.slot_id = sl.id
              AND b.status = 'active'
          ),
          'cutoff_hours', ep.cutoff_hours,
          'my_booking_id', (
            SELECT b.id FROM public.bookings b
            WHERE b.university_id = sl.university_id
              AND b.slot_id = sl.id
              AND b.student_id = v_profile_id
              AND b.status = 'active'
            LIMIT 1
          )
        ) AS row_json
        FROM public.evaluation_periods ep
        JOIN public.sections s
          ON s.university_id = ep.university_id AND s.id = ep.section_id
        JOIN public.courses o
          ON o.university_id = ep.university_id AND o.id = ep.course_id
        JOIN public.slots sl
          ON sl.university_id = ep.university_id AND sl.period_id = ep.id
        WHERE ep.university_id = v_uni
          AND EXISTS (
            SELECT 1 FROM public.enrollments e
            WHERE e.university_id = v_uni
              AND e.section_id = ep.section_id
              AND e.profile_id = v_profile_id
              AND e.status = 'active'
          )
          AND sl.ends_at > now()
        ORDER BY sl.starts_at ASC
        LIMIT 5
      ) slot_rows
    ), '[]'::jsonb)
  ) INTO v_result;

  RETURN v_result;
END;
$function$;

-- private/submit_project.sql
CREATE OR REPLACE FUNCTION private.submit_project(p_group_id uuid, p_responses jsonb, p_links jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_is_staff boolean; v_member_count integer; v_effective_deadline timestamptz; v_late boolean := false; v_field record; v_value text; v_version integer; v_sub_id uuid; v_title_value text := ''; v_snapshot jsonb; v_link jsonb; v_count integer;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  IF p_responses IS NULL OR jsonb_typeof(p_responses) <> 'object' THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_links IS NOT NULL AND jsonb_typeof(p_links) <> 'array' THEN RAISE EXCEPTION 'invalid_input'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  IF NOT v_is_staff THEN
    IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
    IF v_group.leader_member_id IS DISTINCT FROM (SELECT id FROM public.project_group_members WHERE group_id = v_group.id AND profile_id = v_actor.id) THEN RAISE EXCEPTION 'not_leader'; END IF;
    IF v_dash.status <> 'published' THEN RAISE EXCEPTION 'dashboard_closed'; END IF;
    IF NOT private.project_student_content_allowed(v_group, v_dash) THEN RAISE EXCEPTION 'edit_not_allowed'; END IF;
  ELSIF v_dash.status IN ('closed','archived') THEN
    RAISE EXCEPTION 'dashboard_closed';
  END IF;

  -- Open window / deadline (skipped for revision resubmissions so requested
  -- changes can always be turned in while the dashboard is published).
  IF v_dash.opens_at IS NOT NULL AND now() < v_dash.opens_at AND v_group.status <> 'revision_required' THEN RAISE EXCEPTION 'not_open'; END IF;
  v_effective_deadline := GREATEST(v_dash.deadline_at, v_group.deadline_override_at);
  IF v_effective_deadline IS NOT NULL AND now() > v_effective_deadline AND v_group.status <> 'revision_required' THEN
    IF v_dash.late_allowed THEN v_late := true; ELSE RAISE EXCEPTION 'deadline_passed'; END IF;
  END IF;

  -- Group size at submit time: min applies unless individual projects are on.
  SELECT count(*) INTO v_member_count FROM public.project_group_members WHERE university_id = v_group.university_id AND group_id = v_group.id;
  IF v_member_count < 1 OR v_member_count > v_dash.max_members THEN RAISE EXCEPTION 'group_size'; END IF;
  IF v_member_count < v_dash.min_members AND NOT (v_dash.allow_individual AND v_member_count = 1) THEN RAISE EXCEPTION 'group_too_small'; END IF;

  -- Validate responses against the CURRENT enabled field definitions.
  FOR v_field IN SELECT * FROM public.project_dashboard_fields WHERE university_id = v_dash.university_id AND dashboard_id = v_dash.id AND deleted_at IS NULL AND enabled ORDER BY position LOOP
    v_value := left(coalesce(p_responses ->> (v_field.id::text), ''), 2000);
    IF v_field.required AND btrim(coalesce(v_value, '')) = '' THEN RAISE EXCEPTION 'field_required'; END IF;
    IF coalesce(btrim(v_value), '') <> '' THEN
      IF v_field.field_type = 'number' AND v_value !~ '^-?[0-9]+(\.[0-9]+)?$' THEN RAISE EXCEPTION 'invalid_field'; END IF;
      IF v_field.field_type = 'url' AND (v_value !~* '^https?://[^[:space:]]+$' OR char_length(v_value) > 500) THEN RAISE EXCEPTION 'invalid_url'; END IF;
      IF v_field.field_type = 'select' AND NOT (v_value = ANY (v_field.options)) THEN RAISE EXCEPTION 'invalid_field'; END IF;
      IF v_field.field_type = 'short_text' AND char_length(v_value) > 200 THEN RAISE EXCEPTION 'invalid_field'; END IF;
    END IF;
    IF v_field.kind = 'project_title' THEN v_title_value := btrim(v_value); END IF;
  END LOOP;

  SELECT coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'label', f.label, 'description', f.description, 'field_type', f.field_type, 'required', f.required, 'placeholder', f.placeholder, 'options', to_jsonb(f.options)) ORDER BY f.position), '[]'::jsonb)
    INTO v_snapshot
  FROM public.project_dashboard_fields f
  WHERE f.university_id = v_dash.university_id AND f.dashboard_id = v_dash.id AND f.deleted_at IS NULL AND f.enabled;

  SELECT coalesce(max(version), 0) + 1 INTO v_version FROM public.project_submissions WHERE university_id = v_group.university_id AND group_id = v_group.id;

  INSERT INTO public.project_submissions(university_id, created_by, group_id, version, fields_snapshot, submitted_by, late)
  VALUES (v_group.university_id, v_actor.id, v_group.id, v_version, v_snapshot, v_actor.id, v_late)
  RETURNING id INTO v_sub_id;

  INSERT INTO public.project_submission_responses(university_id, created_by, submission_id, field_id, value)
  SELECT v_group.university_id, v_actor.id, v_sub_id, f.id, left(coalesce(p_responses ->> (f.id::text), ''), 2000)
  FROM public.project_dashboard_fields f
  WHERE f.university_id = v_dash.university_id AND f.dashboard_id = v_dash.id AND f.deleted_at IS NULL AND f.enabled
    AND (p_responses ? (f.id::text));

  -- Project links (links only; no uploads anywhere in this module).
  IF p_links IS NOT NULL THEN
    v_count := 0;
    FOR v_link IN SELECT * FROM jsonb_array_elements(p_links) LOOP
      v_count := v_count + 1;
      IF v_count > 20 THEN RAISE EXCEPTION 'too_many_links'; END IF;
      IF btrim(coalesce(v_link ->> 'title', '')) = '' OR char_length(btrim(v_link ->> 'title', '')) > 120 THEN RAISE EXCEPTION 'invalid_input'; END IF;
      IF coalesce(v_link ->> 'url', '') !~* '^https?://[^[:space:]]+$' OR char_length(coalesce(v_link ->> 'url', '')) > 500 THEN RAISE EXCEPTION 'invalid_url'; END IF;
      INSERT INTO public.project_links(university_id, created_by, group_id, title, url, description)
      VALUES (v_group.university_id, v_actor.id, v_group.id, btrim(v_link ->> 'title'), btrim(v_link ->> 'url'), left(coalesce(v_link ->> 'description', ''), 300));
    END LOOP;
  END IF;

  UPDATE public.project_groups SET
    latest_submission_id = v_sub_id,
    submitted_at = CASE WHEN v_group.submitted_at IS NULL THEN now() ELSE v_group.submitted_at END,
    submission_status = CASE WHEN v_group.submitted_at IS NULL THEN (CASE WHEN v_late THEN 'late' ELSE 'submitted' END) ELSE 'resubmitted' END,
    status = 'submitted',
    project_title = coalesce(nullif(v_title_value, ''), v_group.project_title)
  WHERE id = v_group.id;

  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, CASE WHEN v_is_staff THEN 'ta' ELSE 'student' END, v_actor.display_name,
    CASE WHEN v_version = 1 THEN 'project.submission.created' ELSE 'project.submission.resubmitted' END, 'submission', v_sub_id, v_group.group_id, true,
    CASE WHEN v_version > 1 THEN jsonb_build_object('previous_version', v_version - 1) END,
    jsonb_build_object('version', v_version, 'late', v_late));
  RETURN v_sub_id;
END $function$;

-- private/touch_courses.sql
CREATE OR REPLACE FUNCTION private.touch_courses()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$ BEGIN NEW.updated_at:=now(); RETURN NEW; END $function$;

-- private/transfer_project_member.sql
CREATE OR REPLACE FUNCTION private.transfer_project_member(p_member_id uuid, p_target_group_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_member public.project_group_members; v_source public.project_groups; v_target public.project_groups; v_dash public.project_dashboards; v_target_count integer;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_member FROM public.project_group_members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_source FROM public.project_groups WHERE id = v_member.group_id AND deleted_at IS NULL FOR UPDATE;
  SELECT * INTO v_target FROM public.project_groups WHERE id = p_target_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND OR v_target.university_id <> v_member.university_id OR v_target.dashboard_id <> v_source.dashboard_id THEN RAISE EXCEPTION 'invalid_input'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_source.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF v_target.archived_at IS NOT NULL THEN RAISE EXCEPTION 'invalid_input'; END IF;

  SELECT count(*) INTO v_target_count FROM public.project_group_members WHERE university_id = v_target.university_id AND group_id = v_target.id;
  IF v_target_count + 1 > v_dash.max_members THEN RAISE EXCEPTION 'group_full'; END IF;
  IF EXISTS(SELECT 1 FROM public.project_group_members WHERE university_id = v_target.university_id AND group_id = v_target.id AND lower(reg_no) = lower(v_member.reg_no)) THEN RAISE EXCEPTION 'duplicate_member'; END IF;

  UPDATE public.project_group_members SET group_id = v_target.id, position = v_target_count WHERE id = v_member.id;
  IF v_source.leader_member_id = v_member.id THEN
    UPDATE public.project_groups SET leader_member_id = (SELECT id FROM public.project_group_members WHERE group_id = v_source.id AND university_id = v_source.university_id AND id <> v_member.id ORDER BY position LIMIT 1) WHERE id = v_source.id;
  END IF;
  IF v_target.leader_member_id IS NULL THEN
    UPDATE public.project_groups SET leader_member_id = v_member.id WHERE id = v_target.id;
  END IF;

  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_target.id, v_actor.id, 'ta', v_actor.display_name, 'project.member.transferred', 'member', v_member.id, v_member.name, true,
    jsonb_build_object('from_group', v_source.group_id), jsonb_build_object('to_group', v_target.group_id));
END $function$;

-- private/update_project_dashboard.sql
CREATE OR REPLACE FUNCTION private.update_project_dashboard(p_dashboard_id uuid, p_title text, p_description text, p_instructions text, p_late_allowed boolean, p_allow_edit_after_submission boolean, p_allow_member_changes_after_submission boolean, p_require_member_change_approval boolean, p_allow_individual boolean, p_allow_student_groups boolean, p_allow_project_links boolean, p_min_members integer, p_max_members integer, p_group_id_prefix text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor public.profiles := private.project_actor();
  v_dash public.project_dashboards;
  v_prefix text := left(btrim(coalesce(p_group_id_prefix, '')), 32);
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF btrim(coalesce(p_title, '')) = '' OR char_length(btrim(p_title)) > 160 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_min_members IS NULL OR p_max_members IS NULL OR p_min_members < 1 OR p_max_members < 1 OR p_max_members < p_min_members OR p_min_members > 99 OR p_max_members > 99 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF v_prefix <> '' AND v_prefix !~ '^[A-Za-z0-9][A-Za-z0-9_-]*$' THEN RAISE EXCEPTION 'invalid_input'; END IF;

  UPDATE public.project_dashboards SET
    title = btrim(p_title),
    description = left(coalesce(p_description, ''), 4000),
    instructions = left(coalesce(p_instructions, ''), 4000),
    late_allowed = coalesce(p_late_allowed, late_allowed),
    allow_edit_after_submission = coalesce(p_allow_edit_after_submission, allow_edit_after_submission),
    allow_member_changes_after_submission = coalesce(p_allow_member_changes_after_submission, allow_member_changes_after_submission),
    require_member_change_approval = coalesce(p_require_member_change_approval, require_member_change_approval),
    allow_individual = coalesce(p_allow_individual, allow_individual),
    allow_student_groups = coalesce(p_allow_student_groups, allow_student_groups),
    allow_project_links = coalesce(p_allow_project_links, allow_project_links),
    min_members = p_min_members,
    max_members = p_max_members,
    group_id_prefix = v_prefix
  WHERE id = v_dash.id;

  PERFORM private.project_log(
    v_dash.university_id, v_dash.id, NULL, v_actor.id, 'ta', v_actor.display_name,
    'project.dashboard.updated', 'dashboard', v_dash.id, btrim(p_title), false,
    jsonb_build_object(
      'title', v_dash.title, 'min_members', v_dash.min_members, 'max_members', v_dash.max_members,
      'group_id_prefix', v_dash.group_id_prefix, 'late_allowed', v_dash.late_allowed,
      'allow_edit_after_submission', v_dash.allow_edit_after_submission,
      'allow_member_changes_after_submission', v_dash.allow_member_changes_after_submission,
      'require_member_change_approval', v_dash.require_member_change_approval,
      'allow_individual', v_dash.allow_individual, 'allow_student_groups', v_dash.allow_student_groups,
      'allow_project_links', v_dash.allow_project_links
    ),
    jsonb_build_object(
      'title', btrim(p_title), 'min_members', p_min_members, 'max_members', p_max_members,
      'group_id_prefix', v_prefix, 'late_allowed', coalesce(p_late_allowed, v_dash.late_allowed),
      'allow_edit_after_submission', coalesce(p_allow_edit_after_submission, v_dash.allow_edit_after_submission),
      'allow_member_changes_after_submission', coalesce(p_allow_member_changes_after_submission, v_dash.allow_member_changes_after_submission),
      'require_member_change_approval', coalesce(p_require_member_change_approval, v_dash.require_member_change_approval),
      'allow_individual', coalesce(p_allow_individual, v_dash.allow_individual),
      'allow_student_groups', coalesce(p_allow_student_groups, v_dash.allow_student_groups),
      'allow_project_links', coalesce(p_allow_project_links, v_dash.allow_project_links)
    )
  );
END $function$;

-- private/update_project_group.sql
CREATE OR REPLACE FUNCTION private.update_project_group(p_group_id uuid, p_project_title text, p_group_label text, p_deadline_override_at timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF btrim(coalesce(p_project_title, '')) = '' OR char_length(btrim(p_project_title)) > 160 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF p_group_label IS NOT NULL AND (btrim(p_group_label) = '' OR char_length(btrim(p_group_label)) > 40 OR btrim(p_group_label) !~ '^[A-Za-z0-9][A-Za-z0-9_-]*$') THEN RAISE EXCEPTION 'invalid_input'; END IF;

  -- Group ID edit is explicit: the new ID must be unique in the dashboard and
  -- the old ID stays in the ledger forever (released, never reused).
  IF btrim(p_group_label) <> '' AND btrim(p_group_label) <> v_group.group_id THEN
    IF EXISTS(SELECT 1 FROM public.project_group_id_ledger l WHERE l.university_id = v_group.university_id AND l.dashboard_id = v_group.dashboard_id AND l.group_id = btrim(p_group_label)) THEN RAISE EXCEPTION 'duplicate_group_id'; END IF;
    INSERT INTO public.project_group_id_ledger(university_id, created_by, dashboard_id, group_id) VALUES (v_group.university_id, v_actor.id, v_group.dashboard_id, btrim(p_group_label));
    UPDATE public.project_group_id_ledger SET released_at = now() WHERE university_id = v_group.university_id AND dashboard_id = v_group.dashboard_id AND group_id = v_group.group_id;
    UPDATE public.project_groups SET group_id = btrim(p_group_label) WHERE id = v_group.id;
  END IF;

  UPDATE public.project_groups SET project_title = btrim(p_project_title), deadline_override_at = p_deadline_override_at WHERE id = v_group.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, 'ta', v_actor.display_name, 'project.group.updated', 'group', v_group.id, btrim(coalesce(nullif(btrim(p_group_label), ''), v_group.group_id)), true,
    jsonb_build_object('project_title', v_group.project_title, 'group_id', v_group.group_id, 'deadline_override_at', v_group.deadline_override_at),
    jsonb_build_object('project_title', btrim(p_project_title), 'group_id', btrim(coalesce(nullif(btrim(p_group_label), ''), v_group.group_id)), 'deadline_override_at', p_deadline_override_at));
END $function$;

-- private/update_project_review.sql
CREATE OR REPLACE FUNCTION private.update_project_review(p_review_id uuid, p_general_comments text, p_approval_explanation text, p_rejection_reason text, p_required_changes text, p_suggestions text, p_visibility text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_review public.project_reviews; v_dash public.project_dashboards; v_vis text;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_review FROM public.project_reviews WHERE id = p_review_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_review.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_visibility IS NOT NULL AND p_visibility NOT IN ('public','private') THEN RAISE EXCEPTION 'invalid_input'; END IF;
  v_vis := coalesce(p_visibility, v_review.visibility);
  IF v_review.review_type = 'reject' AND btrim(coalesce(p_rejection_reason, '')) = '' THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF v_review.review_type = 'request_changes' AND btrim(coalesce(p_required_changes, '')) = '' THEN RAISE EXCEPTION 'invalid_input'; END IF;

  UPDATE public.project_reviews SET general_comments = left(coalesce(p_general_comments, ''), 2000), approval_explanation = left(coalesce(p_approval_explanation, ''), 2000), rejection_reason = left(coalesce(p_rejection_reason, ''), 2000), required_changes = left(coalesce(p_required_changes, ''), 2000), suggestions = left(coalesce(p_suggestions, ''), 2000), visibility = v_vis, is_edited = true WHERE id = v_review.id;
  PERFORM private.project_log(v_dash.university_id, v_dash.id, v_review.group_id, v_actor.id, 'ta', v_actor.display_name, 'project.review.updated', 'review', v_review.id, '', v_vis = 'public',
    jsonb_build_object('general_comments', v_review.general_comments, 'approval_explanation', v_review.approval_explanation, 'rejection_reason', v_review.rejection_reason, 'required_changes', v_review.required_changes, 'suggestions', v_review.suggestions, 'visibility', v_review.visibility),
    jsonb_build_object('general_comments', left(coalesce(p_general_comments, ''), 2000), 'approval_explanation', left(coalesce(p_approval_explanation, ''), 2000), 'rejection_reason', left(coalesce(p_rejection_reason, ''), 2000), 'required_changes', left(coalesce(p_required_changes, ''), 2000), 'suggestions', left(coalesce(p_suggestions, ''), 2000), 'visibility', v_vis));
END $function$;

-- private/update_slot_capacity.sql
CREATE OR REPLACE FUNCTION private.update_slot_capacity(p_slot_id uuid, p_capacity integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_profile_id uuid;
  v_uni uuid;
  v_period_id uuid;
  v_course_id uuid;
  v_active integer;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT p.id INTO v_profile_id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid());
  IF v_profile_id IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT s.university_id, s.period_id, ep.course_id
    INTO v_uni, v_period_id, v_course_id
  FROM public.slots s
  JOIN public.evaluation_periods ep ON ep.id = s.period_id AND ep.university_id = s.university_id
  WHERE s.id = p_slot_id;
  IF v_course_id IS NULL THEN RAISE EXCEPTION 'not_found'; END IF;
  PERFORM private.assert_period_manage_permission(v_uni, v_course_id);
  IF p_capacity IS NULL OR p_capacity < 1 OR p_capacity > 500 THEN RAISE EXCEPTION 'invalid_input'; END IF;

  SELECT count(*)::integer INTO v_active
  FROM public.bookings b
  WHERE b.slot_id = p_slot_id AND b.university_id = v_uni AND b.status = 'active';
  IF p_capacity < v_active THEN RAISE EXCEPTION 'capacity_below_bookings'; END IF;

  UPDATE public.slots s SET capacity = p_capacity, updated_at = now()
  WHERE s.id = p_slot_id AND s.university_id = v_uni;
  PERFORM private.rebuild_slot_seats(v_period_id);
END $function$;

-- private/upsert_project_link.sql
CREATE OR REPLACE FUNCTION private.upsert_project_link(p_group_id uuid, p_link_id uuid, p_title text, p_url text, p_description text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor public.profiles := private.project_actor(); v_group public.project_groups; v_dash public.project_dashboards; v_is_staff boolean; v_prev public.project_links;
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_group FROM public.project_groups WHERE id = p_group_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = v_group.dashboard_id AND deleted_at IS NULL FOR UPDATE;
  v_is_staff := private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_course_staff(v_dash.course_id));

  IF NOT v_is_staff THEN
    IF v_dash.university_id <> v_actor.university_id THEN RAISE EXCEPTION 'forbidden'; END IF;
    IF v_group.leader_member_id IS DISTINCT FROM (SELECT id FROM public.project_group_members WHERE group_id = v_group.id AND profile_id = v_actor.id) THEN RAISE EXCEPTION 'not_leader'; END IF;
    IF NOT private.project_student_content_allowed(v_group, v_dash) THEN RAISE EXCEPTION 'edit_not_allowed'; END IF;
  END IF;

  IF btrim(coalesce(p_title, '')) = '' OR char_length(btrim(p_title)) > 120 THEN RAISE EXCEPTION 'invalid_input'; END IF;
  IF coalesce(p_url, '') !~* '^https?://[^[:space:]]+$' OR char_length(coalesce(p_url, '')) > 500 THEN RAISE EXCEPTION 'invalid_url'; END IF;

  IF p_link_id IS NULL THEN
    INSERT INTO public.project_links(university_id, created_by, group_id, title, url, description)
    VALUES (v_group.university_id, v_actor.id, v_group.id, btrim(p_title), btrim(p_url), left(coalesce(p_description, ''), 300));
    PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, CASE WHEN v_is_staff THEN 'ta' ELSE 'student' END, v_actor.display_name, 'project.link.changed', 'link', NULL, btrim(p_title), true, NULL, jsonb_build_object('title', btrim(p_title), 'url', btrim(p_url)));
  ELSE
    SELECT * INTO v_prev FROM public.project_links WHERE id = p_link_id AND university_id = v_group.university_id AND group_id = v_group.id;
    IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
    UPDATE public.project_links SET title = btrim(p_title), url = btrim(p_url), description = left(coalesce(p_description, ''), 300) WHERE id = p_link_id;
    PERFORM private.project_log(v_dash.university_id, v_dash.id, v_group.id, v_actor.id, CASE WHEN v_is_staff THEN 'ta' ELSE 'student' END, v_actor.display_name, 'project.link.changed', 'link', p_link_id, btrim(p_title), true, jsonb_build_object('title', v_prev.title, 'url', v_prev.url), jsonb_build_object('title', btrim(p_title), 'url', btrim(p_url)));
  END IF;
END $function$;

-- public/course_analytics.sql
CREATE OR REPLACE FUNCTION public.course_analytics(p_course_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT private.course_analytics(p_course_id) $function$;

-- public/course_marksheet.sql
CREATE OR REPLACE FUNCTION public.course_marksheet(p_course_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.course_marksheet(p_course_id) $function$;

-- public/create_period_with_evaluators.sql
CREATE OR REPLACE FUNCTION public.create_period_with_evaluators(p_university_id uuid, p_course_id uuid, p_section_id uuid, p_title text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_cutoff_hours integer, p_evaluators jsonb)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.create_period_with_evaluators(p_university_id, p_course_id, p_section_id,
  p_title, p_starts_at, p_ends_at, p_cutoff_hours, p_evaluators) $function$;

-- public/create_project_dashboard.sql
CREATE OR REPLACE FUNCTION public.create_project_dashboard(p_university_id uuid, p_course_id uuid, p_section_id uuid, p_title text, p_description text, p_instructions text, p_opens_at timestamp with time zone, p_deadline_at timestamp with time zone, p_late_allowed boolean, p_allow_edit_after_submission boolean, p_allow_member_changes_after_submission boolean, p_require_member_change_approval boolean, p_allow_individual boolean, p_allow_student_groups boolean, p_min_members integer, p_max_members integer, p_group_id_prefix text)
 RETURNS uuid
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.create_project_dashboard(p_university_id, p_course_id, p_section_id, p_title, p_description, p_instructions, p_opens_at, p_deadline_at, p_late_allowed, p_allow_edit_after_submission, p_allow_member_changes_after_submission, p_require_member_change_approval, p_allow_individual, p_allow_student_groups, p_min_members, p_max_members, p_group_id_prefix) $function$;

-- public/delete_course.sql
CREATE OR REPLACE FUNCTION public.delete_course(p_course_id uuid, p_force boolean DEFAULT false)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.delete_course(p_course_id, p_force) $function$;

-- 8. Recreate RLS policies with single Course-owner + permission checks.
-- Member reads stay additive; platform-admin break-glass policies remain.
CREATE POLICY courses_member_read ON public.courses
  FOR SELECT TO authenticated
  USING (university_id IN (SELECT private.current_university_ids()));

CREATE POLICY courses_platform_admin ON public.courses
  FOR ALL TO authenticated
  USING (private.is_platform_admin())
  WITH CHECK (private.is_platform_admin());

CREATE POLICY courses_insert ON public.courses
  FOR INSERT TO authenticated
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND owner_profile_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
    AND created_by = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
    AND private.has_permission(university_id, 'academic.manage_course')
  );

CREATE POLICY courses_update ON public.courses
  FOR UPDATE TO authenticated
  USING (
    private.is_course_owner(id)
    AND private.has_permission(university_id, 'academic.manage_course')
  )
  WITH CHECK (
    private.is_course_owner(id)
    AND private.has_permission(university_id, 'academic.manage_course')
    AND owner_profile_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
  );

CREATE POLICY courses_delete ON public.courses
  FOR DELETE TO authenticated
  USING (
    private.is_course_owner(id)
    AND private.has_permission(university_id, 'academic.manage_course')
  );

CREATE POLICY course_catalog_platform_admin ON public.course_catalog
  FOR ALL TO authenticated
  USING (private.is_platform_admin())
  WITH CHECK (private.is_platform_admin());

CREATE POLICY departments_manage ON public.departments
  FOR ALL TO authenticated
  USING (private.is_platform_admin())
  WITH CHECK (private.is_platform_admin());

CREATE POLICY terms_manage ON public.terms
  FOR ALL TO authenticated
  USING (private.is_platform_admin())
  WITH CHECK (private.is_platform_admin());

CREATE POLICY grading_scales_manage ON public.grading_scales
  FOR ALL TO authenticated
  USING (private.is_platform_admin())
  WITH CHECK (private.is_platform_admin());

CREATE POLICY profiles_manage_read ON public.profiles
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'academic.manage_course')
    AND (
      private.is_platform_admin()
      OR EXISTS (
        SELECT 1 FROM public.courses c
        WHERE c.university_id = profiles.university_id
          AND private.is_course_owner(c.id)
      )
    )
  );

DROP POLICY IF EXISTS profiles_course_owner_read ON public.profiles;
CREATE POLICY profiles_course_owner_read ON public.profiles
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.courses c
      WHERE c.university_id = profiles.university_id
        AND c.owner_profile_id = profiles.id
    )
  );

DROP POLICY IF EXISTS role_assignments_self_read ON public.role_assignments;
CREATE POLICY role_assignments_self_read ON public.role_assignments
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND profile_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
  );

DROP POLICY IF EXISTS roles_self_read ON public.roles;
CREATE POLICY roles_self_read ON public.roles
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.role_assignments ra
      WHERE ra.university_id = roles.university_id
        AND ra.role_id = roles.id
        AND ra.profile_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
        AND ra.revoked_at IS NULL
    )
  );

CREATE POLICY sections_manage ON public.sections
  FOR ALL TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.is_course_staff(course_id)
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.is_course_staff(course_id)
  );

CREATE POLICY assessments_manage ON public.assessments
  FOR ALL TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.is_course_staff(course_id)
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.is_course_staff(course_id)
  );

CREATE POLICY assessments_member_read ON public.assessments
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND (
      private.is_platform_admin()
      OR private.is_course_staff(course_id)
      OR (
        visibility = 'students'
        AND EXISTS (
          SELECT 1 FROM public.sections s
          WHERE s.university_id = assessments.university_id
            AND s.course_id = assessments.course_id
            AND private.is_enrolled(s.id)
            AND (assessments.section_id IS NULL OR assessments.section_id = s.id)
        )
      )
    )
  );

CREATE POLICY announcements_staff_insert ON public.announcements
  FOR INSERT TO authenticated
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND author_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
    AND private.has_permission(university_id, 'academic.manage_course')
    AND EXISTS (
      SELECT 1 FROM public.sections s
      WHERE s.university_id = announcements.university_id
        AND s.id = announcements.section_id
        AND private.is_course_staff(s.course_id)
    )
  );

CREATE POLICY announcements_staff_read ON public.announcements
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND (
      private.is_platform_admin()
      OR private.is_course_staff((
        SELECT s.course_id FROM public.sections s
        WHERE s.university_id = announcements.university_id AND s.id = announcements.section_id
      ))
      OR author_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
      OR private.is_enrolled(section_id)
    )
  );

CREATE POLICY enrollments_manage ON public.enrollments
  FOR ALL TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.sections s
      WHERE s.university_id = enrollments.university_id
        AND s.id = enrollments.section_id
        AND private.is_course_staff(s.course_id)
    )
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.sections s
      WHERE s.university_id = enrollments.university_id
        AND s.id = enrollments.section_id
        AND private.is_course_staff(s.course_id)
    )
  );

CREATE POLICY enrollments_self_read ON public.enrollments
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND profile_id = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
  );

CREATE POLICY enrollment_invites_manage ON public.enrollment_invites
  FOR ALL TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.sections s
      WHERE s.university_id = enrollment_invites.university_id
        AND s.id = enrollment_invites.section_id
        AND private.is_course_staff(s.course_id)
    )
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.sections s
      WHERE s.university_id = enrollment_invites.university_id
        AND s.id = enrollment_invites.section_id
        AND private.is_course_staff(s.course_id)
    )
  );

CREATE POLICY evaluation_periods_read ON public.evaluation_periods
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND (private.is_platform_admin() OR private.is_course_staff(course_id) OR private.is_enrolled(section_id))
  );

CREATE POLICY evaluation_periods_staff_insert ON public.evaluation_periods
  FOR INSERT TO authenticated
  WITH CHECK (
    private.is_platform_admin()
    OR (
      created_by = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
      AND private.has_permission(university_id, 'booking.manage_period')
      AND private.is_course_staff(course_id)
    )
  );

CREATE POLICY evaluation_periods_staff_update ON public.evaluation_periods
  FOR UPDATE TO authenticated
  USING (
    private.is_platform_admin()
    OR (private.has_permission(university_id, 'booking.manage_period') AND private.is_course_staff(course_id))
  )
  WITH CHECK (
    private.is_platform_admin()
    OR (private.has_permission(university_id, 'booking.manage_period') AND private.is_course_staff(course_id))
  );

CREATE POLICY evaluation_periods_staff_delete ON public.evaluation_periods
  FOR DELETE TO authenticated
  USING (
    private.is_platform_admin()
    OR (private.has_permission(university_id, 'booking.manage_period') AND private.is_course_staff(course_id))
  );

CREATE POLICY evaluation_period_evaluators_staff_all ON public.evaluation_period_evaluators
  FOR ALL TO authenticated
  USING (
    private.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.evaluation_periods ep
      WHERE ep.university_id = evaluation_period_evaluators.university_id
        AND ep.id = evaluation_period_evaluators.period_id
        AND private.has_permission(ep.university_id, 'booking.manage_period')
        AND private.is_course_staff(ep.course_id)
    )
  )
  WITH CHECK (
    private.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.evaluation_periods ep
      WHERE ep.university_id = evaluation_period_evaluators.university_id
        AND ep.id = evaluation_period_evaluators.period_id
        AND private.has_permission(ep.university_id, 'booking.manage_period')
        AND private.is_course_staff(ep.course_id)
    )
  );

CREATE POLICY bookings_staff_read ON public.bookings
  FOR SELECT TO authenticated
  USING (
    private.is_platform_admin()
    OR EXISTS (
      SELECT 1 FROM public.evaluation_periods ep
      WHERE ep.university_id = bookings.university_id
        AND ep.id = bookings.period_id
        AND private.is_course_staff(ep.course_id)
    )
  );

CREATE POLICY slots_read ON public.slots
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND EXISTS (
      SELECT 1 FROM public.evaluation_periods ep
      WHERE ep.university_id = slots.university_id
        AND ep.id = slots.period_id
        AND (private.is_platform_admin() OR private.is_course_staff(ep.course_id) OR private.is_enrolled(ep.section_id))
    )
  );

CREATE POLICY slots_staff_insert ON public.slots
  FOR INSERT TO authenticated
  WITH CHECK (
    private.is_platform_admin()
    OR (
      created_by = (SELECT p.id FROM public.profiles p WHERE p.auth_user_id = (SELECT auth.uid()))
      AND private.has_permission(university_id, 'booking.manage_period')
      AND EXISTS (
        SELECT 1 FROM public.evaluation_periods ep
        WHERE ep.university_id = slots.university_id
          AND ep.id = slots.period_id
          AND private.is_course_staff(ep.course_id)
      )
    )
  );

CREATE POLICY slots_staff_update ON public.slots
  FOR UPDATE TO authenticated
  USING (
    private.is_platform_admin()
    OR (
      private.has_permission(university_id, 'booking.manage_period')
      AND EXISTS (
        SELECT 1 FROM public.evaluation_periods ep
        WHERE ep.university_id = slots.university_id
          AND ep.id = slots.period_id
          AND private.is_course_staff(ep.course_id)
      )
    )
  )
  WITH CHECK (
    private.is_platform_admin()
    OR (
      private.has_permission(university_id, 'booking.manage_period')
      AND EXISTS (
        SELECT 1 FROM public.evaluation_periods ep
        WHERE ep.university_id = slots.university_id
          AND ep.id = slots.period_id
          AND private.is_course_staff(ep.course_id)
      )
    )
  );

CREATE POLICY slots_staff_delete ON public.slots
  FOR DELETE TO authenticated
  USING (
    private.is_platform_admin()
    OR (
      private.has_permission(university_id, 'booking.manage_period')
      AND EXISTS (
        SELECT 1 FROM public.evaluation_periods ep
        WHERE ep.university_id = slots.university_id
          AND ep.id = slots.period_id
          AND private.is_course_staff(ep.course_id)
      )
    )
  );

CREATE POLICY slot_seats_staff_read ON public.slot_seats
  FOR SELECT TO authenticated
  USING (
    private.is_platform_admin()
    OR EXISTS (
      SELECT 1
      FROM public.slots s
      JOIN public.evaluation_periods ep
        ON ep.university_id = s.university_id AND ep.id = s.period_id
      WHERE s.university_id = slot_seats.university_id
        AND s.id = slot_seats.slot_id
        AND private.is_course_staff(ep.course_id)
    )
  );

CREATE POLICY marks_staff_insert ON public.marks
  FOR INSERT TO authenticated
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = marks.university_id AND a.id = marks.assessment_id
    ))
  );

CREATE POLICY marks_staff_read ON public.marks
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = marks.university_id AND a.id = marks.assessment_id
    ))
  );

CREATE POLICY marks_staff_update ON public.marks
  FOR UPDATE TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = marks.university_id AND a.id = marks.assessment_id
    ))
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = marks.university_id AND a.id = marks.assessment_id
    ))
  );

CREATE POLICY mark_history_staff_read ON public.mark_history
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id
      FROM public.marks m
      JOIN public.assessments a
        ON a.university_id = m.university_id AND a.id = m.assessment_id
      WHERE m.university_id = mark_history.university_id AND m.id = mark_history.mark_id
    ))
  );

CREATE POLICY import_batches_staff_insert ON public.import_batches
  FOR INSERT TO authenticated
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = import_batches.university_id AND a.id = import_batches.assessment_id
    ))
  );

CREATE POLICY import_batches_staff_read ON public.import_batches
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = import_batches.university_id AND a.id = import_batches.assessment_id
    ))
  );

CREATE POLICY import_batches_staff_update ON public.import_batches
  FOR UPDATE TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = import_batches.university_id AND a.id = import_batches.assessment_id
    ))
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id FROM public.assessments a
      WHERE a.university_id = import_batches.university_id AND a.id = import_batches.assessment_id
    ))
  );

CREATE POLICY import_rows_staff_insert ON public.import_rows
  FOR INSERT TO authenticated
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id
      FROM public.import_batches b
      JOIN public.assessments a
        ON a.university_id = b.university_id AND a.id = b.assessment_id
      WHERE b.university_id = import_rows.university_id AND b.id = import_rows.batch_id
    ))
  );

CREATE POLICY import_rows_staff_read ON public.import_rows
  FOR SELECT TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id
      FROM public.import_batches b
      JOIN public.assessments a
        ON a.university_id = b.university_id AND a.id = b.assessment_id
      WHERE b.university_id = import_rows.university_id AND b.id = import_rows.batch_id
    ))
  );

CREATE POLICY import_rows_staff_update ON public.import_rows
  FOR UPDATE TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id
      FROM public.import_batches b
      JOIN public.assessments a
        ON a.university_id = b.university_id AND a.id = b.assessment_id
      WHERE b.university_id = import_rows.university_id AND b.id = import_rows.batch_id
    ))
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND private.has_permission(university_id, 'marks.manage')
    AND private.is_course_staff((
      SELECT a.course_id
      FROM public.import_batches b
      JOIN public.assessments a
        ON a.university_id = b.university_id AND a.id = b.assessment_id
      WHERE b.university_id = import_rows.university_id AND b.id = import_rows.batch_id
    ))
  );

CREATE POLICY project_dashboards_manage ON public.project_dashboards
  FOR ALL TO authenticated
  USING (
    university_id IN (SELECT private.current_university_ids())
    AND private.project_dashboard_manageable(id)
  )
  WITH CHECK (
    university_id IN (SELECT private.current_university_ids())
    AND (private.is_platform_admin() OR private.is_course_staff(course_id))
  );

-- 9. Function privileges for renamed/recreated/new functions (authenticated +
--    service_role only; no anonymous execute).
REVOKE ALL ON FUNCTION private.is_course_owner(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_course_staff(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_section_staff(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_course_enrolled(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.guard_course_owner_change() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.reassign_course_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.course_analytics(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.course_marksheet(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.delete_course(uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.assert_course_delete_permission(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.assert_period_manage_permission(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.project_assert_course(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.project_validate_members(uuid, uuid, uuid, uuid, jsonb, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.create_period_with_evaluators(uuid, uuid, uuid, text, timestamptz, timestamptz, integer, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.create_project_dashboard(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.course_analytics(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.course_marksheet(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.delete_course(uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reassign_course_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_period_with_evaluators(uuid, uuid, uuid, text, timestamptz, timestamptz, integer, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.create_project_dashboard(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION private.is_course_owner(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_course_staff(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_section_staff(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_course_enrolled(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.guard_course_owner_change() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.reassign_course_owner(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.course_analytics(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.course_marksheet(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.delete_course(uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.assert_course_delete_permission(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.assert_period_manage_permission(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.project_assert_course(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.project_validate_members(uuid, uuid, uuid, uuid, jsonb, integer) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.create_period_with_evaluators(uuid, uuid, uuid, text, timestamptz, timestamptz, integer, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.create_project_dashboard(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.course_analytics(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.course_marksheet(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.delete_course(uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reassign_course_owner(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_period_with_evaluators(uuid, uuid, uuid, text, timestamptz, timestamptz, integer, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.create_project_dashboard(uuid, uuid, uuid, text, text, text, timestamptz, timestamptz, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
