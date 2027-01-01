-- pgTAP RLS + RPC tests for W0-A admin membership activation + role assignment
-- (20270101000000_s_admin_membership_roles.sql). Covers grants, auth/admin
-- guards, tenant scoping, membership transitions, role assignment/revocation,
-- audit_log rows and role_assignment_history rows.
-- Mirrors the fixture/JWT-claim style of admin-ads-audit.rls.test.sql.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;

SELECT plan(56);

-- ---------------------------------------------------------------------------
-- A. Structural checks and grants
-- ---------------------------------------------------------------------------
SELECT ok(to_regprocedure('private.set_membership_status(uuid,text)') IS NOT NULL,'private.set_membership_status installed');
SELECT ok(to_regprocedure('public.set_membership_status(uuid,text)') IS NOT NULL,'public.set_membership_status wrapper installed');
SELECT ok(to_regprocedure('private.assign_role(uuid,text)') IS NOT NULL,'private.assign_role installed');
SELECT ok(to_regprocedure('public.assign_role(uuid,text)') IS NOT NULL,'public.assign_role wrapper installed');
SELECT ok(to_regprocedure('private.revoke_role(uuid)') IS NOT NULL,'private.revoke_role installed');
SELECT ok(to_regprocedure('public.revoke_role(uuid)') IS NOT NULL,'public.revoke_role wrapper installed');
SELECT ok(NOT has_function_privilege('anon','public.set_membership_status(uuid,text)','EXECUTE'),'anonymous cannot execute set_membership_status');
SELECT ok(NOT has_function_privilege('anon','public.assign_role(uuid,text)','EXECUTE'),'anonymous cannot execute assign_role');
SELECT ok(NOT has_function_privilege('anon','public.revoke_role(uuid)','EXECUTE'),'anonymous cannot execute revoke_role');
SELECT ok(has_function_privilege('authenticated','public.set_membership_status(uuid,text)','EXECUTE'),'authenticated can execute set_membership_status');
SELECT ok(has_function_privilege('authenticated','public.assign_role(uuid,text)','EXECUTE'),'authenticated can execute assign_role');
SELECT ok(has_function_privilege('authenticated','public.revoke_role(uuid)','EXECUTE'),'authenticated can execute revoke_role');

-- ---------------------------------------------------------------------------
-- B. Superuser fixtures
-- ---------------------------------------------------------------------------
INSERT INTO public.universities (id, slug, name)
VALUES ('99999999-9999-4999-8999-999999999990', 'other-uni-w0a', 'Other W0A University');

INSERT INTO public.profiles (university_id, auth_user_id, display_name, email)
SELECT u.id, v.auth_user_id::uuid, v.display_name, v.email
FROM public.universities u
CROSS JOIN (VALUES
  ('b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00001', 'W0A Admin', 'w0a.admin@lhr.nu.edu.pk'),
  ('b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00002', 'W0A Pending One', 'w0a.pending1@lhr.nu.edu.pk'),
  ('b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00003', 'W0A Pending Two', 'w0a.pending2@lhr.nu.edu.pk'),
  ('b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00004', 'W0A Active Member', 'w0a.member@lhr.nu.edu.pk')
) AS v(auth_user_id, display_name, email)
WHERE u.slug = 'fast-nuces-lahore';

INSERT INTO public.profiles (university_id, auth_user_id, display_name, email)
VALUES ('99999999-9999-4999-8999-999999999990', 'b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00005'::uuid, 'W0A Cross Member', 'w0a.cross@other.edu');

INSERT INTO public.roles (university_id, name, scope)
VALUES
  ('99999999-9999-4999-8999-999999999990', 'student', 'university'),
  ('99999999-9999-4999-8999-999999999990', 'ta', 'university'),
  ('99999999-9999-4999-8999-999999999990', 'teacher', 'university');

INSERT INTO public.university_memberships (university_id, profile_id, status)
SELECT u.id, p.id, v.status
FROM public.universities u
JOIN public.profiles p ON p.university_id = u.id
JOIN (VALUES
  ('w0a.admin@lhr.nu.edu.pk', 'active'),
  ('w0a.pending1@lhr.nu.edu.pk', 'pending'),
  ('w0a.pending2@lhr.nu.edu.pk', 'pending'),
  ('w0a.member@lhr.nu.edu.pk', 'active')
) AS v(email, status) ON v.email = p.email
WHERE u.slug = 'fast-nuces-lahore';

INSERT INTO public.university_memberships (university_id, profile_id, status)
SELECT u.id, p.id, 'pending'
FROM public.universities u
JOIN public.profiles p ON p.university_id = u.id AND p.email = 'w0a.cross@other.edu'
WHERE u.id = '99999999-9999-4999-8999-999999999990';

INSERT INTO public.platform_admins (university_id, profile_id, granted_by)
SELECT u.id, p.id, p.id
FROM public.universities u
JOIN public.profiles p ON p.university_id = u.id AND p.email = 'w0a.admin@lhr.nu.edu.pk'
WHERE u.slug = 'fast-nuces-lahore';

INSERT INTO public.role_assignments (university_id, profile_id, role_id, assigned_by)
SELECT u.id, p.id, r.id, p.id
FROM public.universities u
JOIN public.profiles p ON p.university_id = u.id AND p.email = 'w0a.member@lhr.nu.edu.pk'
JOIN public.roles r ON r.university_id = u.id AND r.name = 'student'
WHERE u.slug = 'fast-nuces-lahore';

INSERT INTO public.role_assignments (university_id, profile_id, role_id, assigned_by)
SELECT u.id, p.id, r.id, p.id
FROM public.universities u
JOIN public.profiles p ON p.university_id = u.id AND p.email = 'w0a.cross@other.edu'
JOIN public.roles r ON r.university_id = u.id AND r.name = 'ta'
WHERE u.id = '99999999-9999-4999-8999-999999999990';

SELECT set_config('test.w0a_fast', (SELECT id::text FROM public.universities WHERE slug = 'fast-nuces-lahore'), false);
SELECT set_config('test.w0a_other', '99999999-9999-4999-8999-999999999990', false);
SELECT set_config('test.w0a_admin_sub', 'b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00001', false);
SELECT set_config('test.w0a_pending1_sub', 'b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00002', false);
SELECT set_config('test.w0a_member_sub', 'b0b0b0b0-b0b0-4b0b-8b0b-b0b0b0b00004', false);
SELECT set_config('test.w0a_admin_profile', (SELECT p.id::text FROM public.profiles p WHERE p.email = 'w0a.admin@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_pending1_profile', (SELECT p.id::text FROM public.profiles p WHERE p.email = 'w0a.pending1@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_member_profile', (SELECT p.id::text FROM public.profiles p WHERE p.email = 'w0a.member@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_cross_profile', (SELECT p.id::text FROM public.profiles p WHERE p.email = 'w0a.cross@other.edu'), false);
SELECT set_config('test.w0a_admin_membership', (SELECT m.id::text FROM public.university_memberships m JOIN public.profiles p ON p.id = m.profile_id WHERE p.email = 'w0a.admin@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_pending1_membership', (SELECT m.id::text FROM public.university_memberships m JOIN public.profiles p ON p.id = m.profile_id WHERE p.email = 'w0a.pending1@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_pending2_membership', (SELECT m.id::text FROM public.university_memberships m JOIN public.profiles p ON p.id = m.profile_id WHERE p.email = 'w0a.pending2@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_member_membership', (SELECT m.id::text FROM public.university_memberships m JOIN public.profiles p ON p.id = m.profile_id WHERE p.email = 'w0a.member@lhr.nu.edu.pk'), false);
SELECT set_config('test.w0a_cross_membership', (SELECT m.id::text FROM public.university_memberships m JOIN public.profiles p ON p.id = m.profile_id WHERE p.email = 'w0a.cross@other.edu'), false);
SELECT set_config('test.w0a_member_assignment', (SELECT ra.id::text FROM public.role_assignments ra JOIN public.profiles p ON p.id = ra.profile_id WHERE p.email = 'w0a.member@lhr.nu.edu.pk' AND ra.revoked_at IS NULL), false);
SELECT set_config('test.w0a_cross_assignment', (SELECT ra.id::text FROM public.role_assignments ra JOIN public.profiles p ON p.id = ra.profile_id WHERE p.email = 'w0a.cross@other.edu' AND ra.revoked_at IS NULL), false);

-- ---------------------------------------------------------------------------
-- C. Unauthenticated caller
-- ---------------------------------------------------------------------------
SELECT set_config('request.jwt.claims', '{"role":"authenticated"}', false);
SET ROLE authenticated;

SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending1_membership')::uuid, 'active')$sql$,
  'P0001', 'unauthenticated',
  'unauthenticated caller rejected'
);

-- ---------------------------------------------------------------------------
-- D. Pending member cannot resolve tenant before approval
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_pending1_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT ok(
  NOT EXISTS (
    SELECT 1 FROM private.current_university_ids() u
    WHERE u = current_setting('test.w0a_fast')::uuid
  ),
  'pending member cannot resolve the tenant yet'
);

-- ---------------------------------------------------------------------------
-- E. Non-admin active member is forbidden from every admin RPC
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_member_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending1_membership')::uuid, 'active')$sql$,
  'P0001', 'forbidden',
  'non-admin cannot change membership status'
);
SELECT throws_ok(
  $sql$SELECT public.assign_role(current_setting('test.w0a_pending1_profile')::uuid, 'ta')$sql$,
  'P0001', 'forbidden',
  'non-admin cannot assign roles'
);
SELECT throws_ok(
  $sql$SELECT public.revoke_role(current_setting('test.w0a_member_assignment')::uuid)$sql$,
  'P0001', 'forbidden',
  'non-admin cannot revoke roles'
);

-- ---------------------------------------------------------------------------
-- F. Platform admin membership transitions
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_admin_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT lives_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending1_membership')::uuid, 'active')$sql$,
  'platform admin approves a pending membership'
);
SELECT is(
  (SELECT status FROM public.university_memberships WHERE id = current_setting('test.w0a_pending1_membership')::uuid),
  'active',
  'pending membership becomes active'
);
SELECT is(
  (SELECT count(*)::int FROM public.audit_log
   WHERE event_type = 'membership.status.changed'
     AND target_id = current_setting('test.w0a_pending1_membership')::uuid),
  1,
  'approval writes one membership.status.changed audit row'
);
SELECT is(
  (SELECT payload->>'from' || '->' || payload->>'to' FROM public.audit_log
   WHERE event_type = 'membership.status.changed'
     AND target_id = current_setting('test.w0a_pending1_membership')::uuid),
  'pending->active',
  'approval audit payload records from/to'
);
SELECT is(
  (SELECT target_type || ':' || actor_id::text FROM public.audit_log
   WHERE event_type = 'membership.status.changed'
     AND target_id = current_setting('test.w0a_pending1_membership')::uuid),
  'university_membership:' || current_setting('test.w0a_admin_profile'),
  'approval audit row records target type and actor'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending1_membership')::uuid, 'active')$sql$,
  'P0001', 'invalid_transition',
  'active -> active rejected as invalid_transition'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending2_membership')::uuid, 'suspended')$sql$,
  'P0001', 'invalid_transition',
  'pending -> suspended rejected as invalid_transition'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending1_membership')::uuid, 'pending')$sql$,
  'P0001', 'invalid_input',
  'setting status to pending rejected as invalid_input'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_pending1_membership')::uuid, NULL::text)$sql$,
  'P0001', 'invalid_input',
  'null target status rejected as invalid_input'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(gen_random_uuid(), 'active')$sql$,
  'P0001', 'not_found',
  'unknown membership id rejected as not_found'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_cross_membership')::uuid, 'active')$sql$,
  'P0001', 'not_found',
  'cross-tenant membership rejected as not_found'
);
SELECT throws_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_admin_membership')::uuid, 'suspended')$sql$,
  'P0001', 'cannot_suspend_self',
  'admin cannot suspend own membership'
);

SELECT lives_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_member_membership')::uuid, 'suspended')$sql$,
  'platform admin suspends an active membership'
);
SELECT is(
  (SELECT status FROM public.university_memberships WHERE id = current_setting('test.w0a_member_membership')::uuid),
  'suspended',
  'active membership becomes suspended'
);
SELECT is(
  (SELECT count(*)::int FROM public.audit_log
   WHERE event_type = 'membership.status.changed'
     AND target_id = current_setting('test.w0a_member_membership')::uuid),
  1,
  'suspension writes one audit row'
);
SELECT is(
  (SELECT count(*)::int FROM public.audit_log
   WHERE event_type = 'membership.status.changed'
     AND target_id = current_setting('test.w0a_member_membership')::uuid
     AND payload->>'to' = 'suspended'),
  1,
  'suspension audit payload records the suspended target'
);
SELECT lives_ok(
  $sql$SELECT public.set_membership_status(current_setting('test.w0a_member_membership')::uuid, 'active')$sql$,
  'platform admin reactivates a suspended membership'
);
SELECT is(
  (SELECT status FROM public.university_memberships WHERE id = current_setting('test.w0a_member_membership')::uuid),
  'active',
  'suspended membership becomes active again'
);
SELECT is(
  (SELECT count(*)::int FROM public.audit_log
   WHERE event_type = 'membership.status.changed'
     AND target_id = current_setting('test.w0a_member_membership')::uuid),
  2,
  'reactivation writes a second audit row'
);

-- ---------------------------------------------------------------------------
-- G. Approved member now resolves the tenant
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_pending1_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT ok(
  EXISTS (
    SELECT 1 FROM private.current_university_ids() u
    WHERE u = current_setting('test.w0a_fast')::uuid
  ),
  'approved member resolves the tenant'
);

-- ---------------------------------------------------------------------------
-- H. Platform admin role assignment
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_admin_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT lives_ok(
  $sql$SELECT public.assign_role(current_setting('test.w0a_member_profile')::uuid, 'ta')$sql$,
  'platform admin assigns the ta role'
);
SELECT set_config(
  'test.w0a_ta_assignment',
  (SELECT ra.id::text
   FROM public.role_assignments ra
   JOIN public.roles r ON r.id = ra.role_id AND r.university_id = ra.university_id
   WHERE ra.university_id = current_setting('test.w0a_fast')::uuid
     AND ra.profile_id = current_setting('test.w0a_member_profile')::uuid
     AND r.name = 'ta'
     AND ra.revoked_at IS NULL),
  false
);
SELECT is(
  (SELECT count(*)::int
   FROM public.role_assignments ra
   JOIN public.roles r ON r.id = ra.role_id AND r.university_id = ra.university_id
   WHERE ra.university_id = current_setting('test.w0a_fast')::uuid
     AND ra.profile_id = current_setting('test.w0a_member_profile')::uuid
     AND r.name = 'ta'
     AND ra.revoked_at IS NULL),
  1,
  'ta role assignment row inserted'
);
SELECT is(
  (SELECT assigned_by::text FROM public.role_assignments WHERE id = current_setting('test.w0a_ta_assignment')::uuid),
  current_setting('test.w0a_admin_profile'),
  'assignment records the admin as assigned_by'
);
SELECT is(
  (SELECT action || ':' || coalesce(before_state, 'null') || '->' || coalesce(after_state, 'null')
   FROM public.role_assignment_history
   WHERE role_assignment_id = current_setting('test.w0a_ta_assignment')::uuid),
  'assigned:null->ta',
  'assignment writes role_assignment_history'
);
SELECT is(
  (SELECT count(*)::int FROM public.audit_log
   WHERE event_type = 'role.assignment.changed'
     AND target_type = 'role_assignment'
     AND target_id = current_setting('test.w0a_ta_assignment')::uuid),
  1,
  'assignment writes one role.assignment.changed audit row'
);
SELECT is(
  (SELECT payload->>'action' || ':' || payload->>'role' FROM public.audit_log
   WHERE event_type = 'role.assignment.changed'
     AND target_type = 'role_assignment'
     AND target_id = current_setting('test.w0a_ta_assignment')::uuid),
  'assigned:ta',
  'assignment audit payload records action and role'
);
SELECT throws_ok(
  $sql$SELECT public.assign_role(current_setting('test.w0a_member_profile')::uuid, 'ta')$sql$,
  'P0001', 'already_assigned',
  'duplicate active role rejected as already_assigned'
);
SELECT throws_ok(
  $sql$SELECT public.assign_role(current_setting('test.w0a_member_profile')::uuid, 'admin')$sql$,
  'P0001', 'invalid_input',
  'non-allowlisted role rejected as invalid_input'
);
SELECT throws_ok(
  $sql$SELECT public.assign_role(current_setting('test.w0a_cross_profile')::uuid, 'ta')$sql$,
  'P0001', 'not_found',
  'cross-tenant profile rejected as not_found'
);
SELECT throws_ok(
  $sql$SELECT public.assign_role(gen_random_uuid(), 'ta')$sql$,
  'P0001', 'not_found',
  'unknown profile rejected as not_found'
);

-- ---------------------------------------------------------------------------
-- I. Permission granted through the new TA role
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_member_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT ok(
  private.has_permission(current_setting('test.w0a_fast')::uuid, 'academic.manage_offering'),
  'assigned ta role grants academic.manage_offering'
);

-- ---------------------------------------------------------------------------
-- J. Platform admin revokes the role
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_admin_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT lives_ok(
  $sql$SELECT public.revoke_role(current_setting('test.w0a_ta_assignment')::uuid)$sql$,
  'platform admin revokes the assignment'
);
SELECT ok(
  (SELECT revoked_at IS NOT NULL FROM public.role_assignments WHERE id = current_setting('test.w0a_ta_assignment')::uuid),
  'assignments.revoked_at is set'
);
SELECT is(
  (SELECT action || ':' || coalesce(before_state, 'null') || '->' || coalesce(after_state, 'null')
   FROM public.role_assignment_history
   WHERE role_assignment_id = current_setting('test.w0a_ta_assignment')::uuid
     AND action = 'revoked'),
  'revoked:ta->null',
  'revocation writes role_assignment_history'
);
SELECT is(
  (SELECT count(*)::int FROM public.audit_log
   WHERE event_type = 'role.assignment.changed'
     AND target_type = 'role_assignment'
     AND target_id = current_setting('test.w0a_ta_assignment')::uuid
     AND payload->>'action' = 'revoked'),
  1,
  'revocation writes a role.assignment.changed audit row'
);
SELECT throws_ok(
  $sql$SELECT public.revoke_role(current_setting('test.w0a_ta_assignment')::uuid)$sql$,
  'P0001', 'not_active',
  'revoking an already revoked assignment rejected as not_active'
);
SELECT throws_ok(
  $sql$SELECT public.revoke_role(current_setting('test.w0a_cross_assignment')::uuid)$sql$,
  'P0001', 'not_found',
  'cross-tenant assignment rejected as not_found'
);
SELECT throws_ok(
  $sql$SELECT public.revoke_role(gen_random_uuid())$sql$,
  'P0001', 'not_found',
  'unknown assignment rejected as not_found'
);

-- ---------------------------------------------------------------------------
-- K. Revoked role removes the permission
-- ---------------------------------------------------------------------------
RESET ROLE;
SELECT set_config('request.jwt.claims', json_build_object('sub', current_setting('test.w0a_member_sub'), 'role', 'authenticated')::text, false);
SET ROLE authenticated;

SELECT ok(
  NOT private.has_permission(current_setting('test.w0a_fast')::uuid, 'academic.manage_offering'),
  'revoked ta role removes academic.manage_offering'
);

RESET ROLE;
SELECT set_config('request.jwt.claims', '', false);
SELECT * FROM finish();
ROLLBACK;
