-- Staff can move one active booking to another slot in the same period without
-- cancelling/rebooking it. The booking id and original created_at stay intact;
-- the target seat carries the evaluator (including manual swaps inside that
-- slot), matching normal book_slot behaviour.

BEGIN;

CREATE OR REPLACE FUNCTION private.staff_move_booking(p_booking_id uuid, p_slot_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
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
    OR (private.is_offering_staff(v_period.offering_id)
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
END $$;

CREATE OR REPLACE FUNCTION public.move_booking_slot(p_booking_id uuid, p_slot_id uuid)
RETURNS void
LANGUAGE sql
SET search_path = ''
AS $$ SELECT private.staff_move_booking(p_booking_id, p_slot_id) $$;

REVOKE ALL ON FUNCTION private.staff_move_booking(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.staff_move_booking(uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.move_booking_slot(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.move_booking_slot(uuid, uuid) TO authenticated;

COMMIT;
