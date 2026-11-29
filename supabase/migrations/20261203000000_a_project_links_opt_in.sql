-- Project links used to appear on every group page with Title / URL /
-- Description inputs. Make the section opt-in per dashboard instead: existing
-- and new dashboards default to hidden, and a TA can enable it in dashboard
-- settings. Existing link rows are kept, just not shown while disabled.

BEGIN;

ALTER TABLE public.project_dashboards
  ADD COLUMN IF NOT EXISTS allow_project_links boolean NOT NULL DEFAULT false;

-- Replace (not overload) the old update RPC so every caller must supply the new
-- flag explicitly and cannot silently leave it unchanged.
DROP FUNCTION IF EXISTS public.update_project_dashboard(uuid, text, text, text, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text);
DROP FUNCTION IF EXISTS private.update_project_dashboard(uuid, text, text, text, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text);

CREATE OR REPLACE FUNCTION private.update_project_dashboard(
  p_dashboard_id uuid,
  p_title text,
  p_description text,
  p_instructions text,
  p_late_allowed boolean,
  p_allow_edit_after_submission boolean,
  p_allow_member_changes_after_submission boolean,
  p_require_member_change_approval boolean,
  p_allow_individual boolean,
  p_allow_student_groups boolean,
  p_allow_project_links boolean,
  p_min_members integer,
  p_max_members integer,
  p_group_id_prefix text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor public.profiles := private.project_actor();
  v_dash public.project_dashboards;
  v_prefix text := left(btrim(coalesce(p_group_id_prefix, '')), 32);
BEGIN
  IF v_actor.id IS NULL THEN RAISE EXCEPTION 'unauthenticated'; END IF;
  SELECT * INTO v_dash FROM public.project_dashboards WHERE id = p_dashboard_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF NOT (private.is_platform_admin() OR (v_dash.university_id = v_actor.university_id AND private.is_offering_staff(v_dash.offering_id))) THEN RAISE EXCEPTION 'forbidden'; END IF;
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
END $$;

CREATE OR REPLACE FUNCTION public.update_project_dashboard(
  p_dashboard_id uuid,
  p_title text,
  p_description text,
  p_instructions text,
  p_late_allowed boolean,
  p_allow_edit_after_submission boolean,
  p_allow_member_changes_after_submission boolean,
  p_require_member_change_approval boolean,
  p_allow_individual boolean,
  p_allow_student_groups boolean,
  p_allow_project_links boolean,
  p_min_members integer,
  p_max_members integer,
  p_group_id_prefix text
)
RETURNS void
LANGUAGE sql
SET search_path = ''
AS $$
  SELECT private.update_project_dashboard(
    p_dashboard_id, p_title, p_description, p_instructions, p_late_allowed,
    p_allow_edit_after_submission, p_allow_member_changes_after_submission,
    p_require_member_change_approval, p_allow_individual, p_allow_student_groups,
    p_allow_project_links, p_min_members, p_max_members, p_group_id_prefix
  )
$$;

REVOKE ALL ON FUNCTION public.update_project_dashboard(uuid, text, text, text, boolean, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_project_dashboard(uuid, text, text, text, boolean, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) TO authenticated;
REVOKE ALL ON FUNCTION private.update_project_dashboard(uuid, text, text, text, boolean, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.update_project_dashboard(uuid, text, text, text, boolean, boolean, boolean, boolean, boolean, boolean, boolean, integer, integer, text) TO authenticated;

COMMIT;
