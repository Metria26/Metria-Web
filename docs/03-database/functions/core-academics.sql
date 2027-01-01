> Purpose: RPC signatures and transaction boundaries
> Audience: founders and coding agents
> Prerequisites: `docs/00-INDEX.md`, `docs/DECISIONS.md`, `docs/SYMBOL_REGISTRY.md`
> Owner lane: A
> Last verified against SYMBOL_REGISTRY version: v1

-- NOTE (2027-01-01 D1 extension, plan-d1.md): historical RPC names in this design file are renamed in the live schema:
-- offering_marksheet -> course_marksheet; offering_analytics -> course_analytics; delete_course_offering -> delete_course;
-- all offering_id parameters/payload keys -> course_id; permissions academic.manage_offering -> academic.manage_course and
-- academic.view_offering_analytics -> academic.view_course_analytics; audited admin RPC reassign_course_owner added.
-- See SYMBOL_REGISTRY.md 2027-01-01 D1 extension delta.

-- Security-definer RPCs must set search_path to empty, validate auth.uid(), verify tenant and role, and be granted narrowly.
-- Transactional module operations are defined as narrowly scoped RPCs in the API contract before UI consumers are implemented.
-- Rollback: revoke execute first; preserve append-only audit and financial history.

## Self-check
- [x] Header and audience are stated.
- [x] Scope, tests, and operational constraints are present.
