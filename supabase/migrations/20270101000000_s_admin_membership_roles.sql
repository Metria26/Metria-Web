-- 20270101000000_s_admin_membership_roles.sql
-- W0-A: admin membership activation + role assignment actions (plan.md §6 W0-A)
-- Lane: s  Module: admin_management
--
-- Adds three audited SECURITY DEFINER RPCs in `private` with thin
-- SECURITY INVOKER public wrappers of the same name (D-k PostgREST transport):
--   private/public set_membership_status(p_membership_id uuid, p_status text)
--   private/public assign_role(p_profile_id uuid, p_role_name text)
--   private/public revoke_role(p_assignment_id uuid)
--
-- Guards: caller must be authenticated (unauthenticated) and a platform admin
-- (private.is_platform_admin(), else forbidden). Tenant is derived from the
-- caller's profiles.university_id; cross-tenant targets return not_found.
-- Mutations are atomic with role_assignment_history + audit_log writes.
--
-- Expand/contract (P7): additive only (new functions; no table, column or
-- policy changes; audit/history tables stay append-only). Rollback (contract):
-- revoke execute on the public and private functions from authenticated, then
-- drop the public wrappers and private functions in reverse order. No data
-- rollback is needed; additive audit/history rows are preserved.
--
-- Registry delta: docs/SYMBOL_REGISTRY.md 2027-01-01 - W0-A Admin membership
-- activation + role assignment.

-- ----------------------------------------------------------------------------
-- SECTION 1: private.set_membership_status
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION private.set_membership_status(p_membership_id uuid, p_status text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid;
  v_university_id uuid;
  v_membership public.university_memberships%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'unauthenticated';
  END IF;

  IF NOT private.is_platform_admin() THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT p.id, p.university_id
    INTO v_actor_id, v_university_id
  FROM public.profiles p
  WHERE p.auth_user_id = (SELECT auth.uid())
    AND p.deleted_at IS NULL;
  IF v_actor_id IS NULL THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  IF p_status IS NULL OR p_status NOT IN ('active', 'suspended') THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  SELECT m.*
    INTO v_membership
  FROM public.university_memberships m
  WHERE m.id = p_membership_id
    AND m.university_id = v_university_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  IF v_membership.profile_id = v_actor_id AND p_status = 'suspended' THEN
    RAISE EXCEPTION 'cannot_suspend_self';
  END IF;

  IF p_status = 'active' THEN
    IF v_membership.status NOT IN ('pending', 'suspended') THEN
      RAISE EXCEPTION 'invalid_transition';
    END IF;
  ELSIF v_membership.status <> 'active' THEN
    RAISE EXCEPTION 'invalid_transition';
  END IF;

  UPDATE public.university_memberships
     SET status = p_status
   WHERE id = v_membership.id;

  INSERT INTO public.audit_log (
    university_id, created_by, actor_id, event_type, target_type, target_id, payload
  )
  VALUES (
    v_membership.university_id,
    v_actor_id,
    v_actor_id,
    'membership.status.changed',
    'university_membership',
    v_membership.id,
    jsonb_build_object(
      'profile_id', v_membership.profile_id,
      'from', v_membership.status,
      'to', p_status
    )
  );

  RETURN v_membership.id;
END $$;

-- ----------------------------------------------------------------------------
-- SECTION 2: private.assign_role
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION private.assign_role(p_profile_id uuid, p_role_name text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid;
  v_university_id uuid;
  v_role_id uuid;
  v_target_profile_id uuid;
  v_assignment_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'unauthenticated';
  END IF;

  IF NOT private.is_platform_admin() THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT p.id, p.university_id
    INTO v_actor_id, v_university_id
  FROM public.profiles p
  WHERE p.auth_user_id = (SELECT auth.uid())
    AND p.deleted_at IS NULL;
  IF v_actor_id IS NULL THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  IF p_role_name IS NULL OR p_role_name NOT IN ('student', 'ta', 'teacher') THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  SELECT r.id
    INTO v_role_id
  FROM public.roles r
  WHERE r.university_id = v_university_id
    AND r.name = p_role_name;
  IF v_role_id IS NULL THEN
    RAISE EXCEPTION 'invalid_input';
  END IF;

  -- Lock the target profile row so duplicate-active checks serialize per member.
  SELECT p.id
    INTO v_target_profile_id
  FROM public.profiles p
  WHERE p.id = p_profile_id
    AND p.university_id = v_university_id
    AND p.deleted_at IS NULL
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.role_assignments ra
    WHERE ra.university_id = v_university_id
      AND ra.profile_id = p_profile_id
      AND ra.role_id = v_role_id
      AND ra.revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'already_assigned';
  END IF;

  INSERT INTO public.role_assignments (
    university_id, created_by, profile_id, role_id, assigned_by
  )
  VALUES (
    v_university_id, v_actor_id, p_profile_id, v_role_id, v_actor_id
  )
  RETURNING id INTO v_assignment_id;

  INSERT INTO public.role_assignment_history (
    university_id, created_by, role_assignment_id, action, actor_id, before_state, after_state
  )
  VALUES (
    v_university_id, v_actor_id, v_assignment_id, 'assigned', v_actor_id, NULL, p_role_name
  );

  INSERT INTO public.audit_log (
    university_id, created_by, actor_id, event_type, target_type, target_id, payload
  )
  VALUES (
    v_university_id,
    v_actor_id,
    v_actor_id,
    'role.assignment.changed',
    'role_assignment',
    v_assignment_id,
    jsonb_build_object(
      'action', 'assigned',
      'profile_id', p_profile_id,
      'role', p_role_name
    )
  );

  RETURN v_assignment_id;
END $$;

-- ----------------------------------------------------------------------------
-- SECTION 3: private.revoke_role
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION private.revoke_role(p_assignment_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid;
  v_university_id uuid;
  v_assignment public.role_assignments%ROWTYPE;
  v_role_name text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'unauthenticated';
  END IF;

  IF NOT private.is_platform_admin() THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT p.id, p.university_id
    INTO v_actor_id, v_university_id
  FROM public.profiles p
  WHERE p.auth_user_id = (SELECT auth.uid())
    AND p.deleted_at IS NULL;
  IF v_actor_id IS NULL THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT ra.*
    INTO v_assignment
  FROM public.role_assignments ra
  WHERE ra.id = p_assignment_id
    AND ra.university_id = v_university_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  IF v_assignment.revoked_at IS NOT NULL THEN
    RAISE EXCEPTION 'not_active';
  END IF;

  SELECT r.name
    INTO v_role_name
  FROM public.roles r
  WHERE r.id = v_assignment.role_id
    AND r.university_id = v_university_id;
  IF v_role_name IS NULL THEN
    RAISE EXCEPTION 'not_found';
  END IF;

  UPDATE public.role_assignments
     SET revoked_at = now()
   WHERE id = v_assignment.id;

  INSERT INTO public.role_assignment_history (
    university_id, created_by, role_assignment_id, action, actor_id, before_state, after_state
  )
  VALUES (
    v_university_id, v_actor_id, v_assignment.id, 'revoked', v_actor_id, v_role_name, NULL
  );

  INSERT INTO public.audit_log (
    university_id, created_by, actor_id, event_type, target_type, target_id, payload
  )
  VALUES (
    v_university_id,
    v_actor_id,
    v_actor_id,
    'role.assignment.changed',
    'role_assignment',
    v_assignment.id,
    jsonb_build_object(
      'action', 'revoked',
      'profile_id', v_assignment.profile_id,
      'role', v_role_name
    )
  );

  RETURN v_assignment.id;
END $$;

-- ----------------------------------------------------------------------------
-- SECTION 4: grants and public wrappers (D-f grants, D-k transport)
-- ----------------------------------------------------------------------------

REVOKE ALL ON FUNCTION private.set_membership_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.set_membership_status(uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION private.assign_role(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.assign_role(uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION private.revoke_role(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.revoke_role(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_membership_status(p_membership_id uuid, p_status text) RETURNS uuid
LANGUAGE sql SET search_path = '' AS $$ SELECT private.set_membership_status(p_membership_id, p_status) $$;
CREATE OR REPLACE FUNCTION public.assign_role(p_profile_id uuid, p_role_name text) RETURNS uuid
LANGUAGE sql SET search_path = '' AS $$ SELECT private.assign_role(p_profile_id, p_role_name) $$;
CREATE OR REPLACE FUNCTION public.revoke_role(p_assignment_id uuid) RETURNS uuid
LANGUAGE sql SET search_path = '' AS $$ SELECT private.revoke_role(p_assignment_id) $$;

REVOKE ALL ON FUNCTION public.set_membership_status(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_membership_status(uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION public.assign_role(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_role(uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION public.revoke_role(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_role(uuid) TO authenticated;
