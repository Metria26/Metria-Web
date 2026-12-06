-- 20261206000000_a_marks_section_scope.sql
-- Fix: student gradebook leaked assessments/marks from other sections of the same
-- offering because the SECURITY DEFINER marksheet/dashboard RPCs only checked
-- enrollment in the offering, not the assessment's section. The student marks RLS
-- policy had the same gap.
--
-- Scope: students see released assessments where section_id IS NULL (offering-wide)
-- OR section_id is one of their active sections. Marks are readable only for those
-- assessments, and the marksheet cohort/stats are scoped to the caller's sections.
--
-- Reversible: this migration only replaces definitions. To roll back, re-apply the
-- previous bodies from:
--   - 20261015190000_a_marks_import.sql (private.offering_marksheet, marks_student_read)
--   - 20261016180000_a_evaluation_booking.sql (private.student_dashboard)
-- No data is changed or deleted.

-- ----------------------------------------------------------------------------
-- SECTION 1: marks_student_read — match the assessment section to an active
-- enrollment, not just any section of the offering.
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS marks_student_read ON public.marks;
CREATE POLICY marks_student_read ON public.marks FOR SELECT TO authenticated
USING (
  university_id IN (SELECT private.current_university_ids())
  AND student_id IN (
    SELECT p.id FROM public.profiles p
    WHERE p.auth_user_id = (SELECT auth.uid())
  )
  AND EXISTS (
    SELECT 1
    FROM public.assessments a
    WHERE a.university_id = marks.university_id
      AND a.id = marks.assessment_id
      AND a.visibility = 'students'
      AND EXISTS (
        SELECT 1
        FROM public.sections s
        WHERE s.university_id = marks.university_id
          AND s.offering_id = a.offering_id
          AND private.is_enrolled(s.id)
      )
      AND (a.section_id IS NULL OR private.is_enrolled(a.section_id))
  )
);

-- ----------------------------------------------------------------------------
-- SECTION 2: private.offering_marksheet — filter assessments to the caller's
-- sections and scope cohort/stats to those same sections.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.offering_marksheet(p_offering_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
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

  IF NOT EXISTS (SELECT 1 FROM public.course_offerings co WHERE co.id = p_offering_id AND co.university_id = v_uni) THEN
    RAISE EXCEPTION 'not_found';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.enrollments e
    JOIN public.sections s ON s.university_id = e.university_id AND s.id = e.section_id
    WHERE e.university_id = v_uni AND s.offering_id = p_offering_id
      AND e.profile_id = v_profile.id AND e.status = 'active'
  ) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT array_agg(DISTINCT e.section_id) INTO v_section_ids
  FROM public.enrollments e
  JOIN public.sections s ON s.university_id = e.university_id AND s.id = e.section_id
  WHERE e.university_id = v_uni AND s.offering_id = p_offering_id
    AND e.profile_id = v_profile.id AND e.status = 'active';

  IF v_section_ids IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;

  SELECT count(DISTINCT e.profile_id) INTO v_cohort
  FROM public.enrollments e
  WHERE e.university_id = v_uni AND e.status = 'active'
    AND e.section_id = ANY(v_section_ids);

  SELECT COALESCE(jsonb_agg(jsonb_build_object('id', a2.id, 'title', a2.title, 'type', a2.assessment_type, 'total', a2.total, 'weight', a2.weight) ORDER BY a2.created_at), '[]'::jsonb)
  INTO v_assessments
  FROM public.assessments a2
  WHERE a2.university_id = v_uni AND a2.offering_id = p_offering_id AND a2.visibility = 'students'
    AND (a2.section_id IS NULL OR a2.section_id = ANY(v_section_ids));

  SELECT COALESCE(jsonb_object_agg(m.assessment_id, jsonb_build_object('score', m.score, 'status', m.status)), '{}'::jsonb)
  INTO v_own
  FROM public.marks m
  WHERE m.university_id = v_uni AND m.student_id = v_profile.id
    AND m.assessment_id IN (SELECT (v_el->>'id')::uuid FROM jsonb_array_elements(v_assessments) v_el);

  FOR a IN SELECT * FROM public.assessments a2
    WHERE a2.university_id = v_uni AND a2.offering_id = p_offering_id AND a2.visibility = 'students'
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
      WHERE a2.university_id = v_uni AND a2.offering_id = p_offering_id AND a2.visibility = 'students'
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
      WHERE a2.university_id = v_uni AND a2.offering_id = p_offering_id AND a2.visibility = 'students'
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
    'offeringId', p_offering_id,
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
END $$;

-- ----------------------------------------------------------------------------
-- SECTION 3: private.student_dashboard — latest marks and upcoming assessments
-- are limited to the student's sections (or offering-wide assessments).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION private.student_dashboard()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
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
          'course_code', c.code,
          'course_title', c.title,
          'offering_id', o.id,
          'score', m.score,
          'total', a.total,
          'recorded_at', m.updated_at
        ) AS row_json
        FROM public.marks m
        JOIN public.assessments a
          ON a.university_id = m.university_id AND a.id = m.assessment_id
        JOIN public.course_offerings o
          ON o.university_id = a.university_id AND o.id = a.offering_id
        JOIN public.courses c
          ON c.university_id = o.university_id AND c.id = o.course_id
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
              AND s.offering_id = a.offering_id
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
          'course_code', c.code,
          'offering_id', s.offering_id,
          'created_at', an.created_at
        ) AS row_json
        FROM public.announcements an
        JOIN public.sections s
          ON s.university_id = an.university_id AND s.id = an.section_id
        JOIN public.course_offerings o
          ON o.university_id = s.university_id AND o.id = s.offering_id
        JOIN public.courses c
          ON c.university_id = o.university_id AND c.id = o.course_id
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
          'course_code', c.code,
          'offering_id', o.id,
          'created_at', a.created_at
        ) AS row_json
        FROM public.assessments a
        JOIN public.course_offerings o
          ON o.university_id = a.university_id AND o.id = a.offering_id
        JOIN public.courses c
          ON c.university_id = o.university_id AND c.id = o.course_id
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
              AND s.offering_id = o.id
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
          'course_code', c.code,
          'offering_id', ep.offering_id,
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
        JOIN public.course_offerings o
          ON o.university_id = ep.university_id AND o.id = ep.offering_id
        JOIN public.courses c
          ON c.university_id = o.university_id AND c.id = o.course_id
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
$$;

GRANT EXECUTE ON FUNCTION private.student_dashboard() TO authenticated;
