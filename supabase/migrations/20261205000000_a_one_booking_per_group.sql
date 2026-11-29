-- One active booking per project group per evaluation period.
--
-- The booking row has no group_id; the group is resolved live from the period's
-- offering/section through project_dashboards -> project_groups ->
-- project_group_members, exactly like the group-aware export. A second member of
-- that group is refused with a safe detail payload naming the existing booker
-- and slot so the UI can explain the conflict.

BEGIN;

CREATE OR REPLACE FUNCTION private.book_slot(
  p_university_id uuid,
  p_period_id uuid,
  p_slot_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_profile_id uuid;
  v_offering_id uuid;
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
  SELECT ep.offering_id, ep.section_id INTO v_offering_id, v_section_id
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
    AND pd.offering_id = v_offering_id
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
END $$;

COMMIT;
