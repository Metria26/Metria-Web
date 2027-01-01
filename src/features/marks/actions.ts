"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { assessmentReleaseSchema, markInputSchema, type ActionResult } from "./contracts";

/** i18n-safe error keys returned to forms (never leak Postgres details). */
type ErrorKey =
  "notAuthorized" | "invalidInput" | "scoreTooHigh" | "notEnrolled" | "duplicate" | "generic";

function mapError(code: string | undefined): ErrorKey {
  switch (code) {
    case "42501":
      return "notAuthorized";
    case "23505":
      return "duplicate";
    case "23503":
    case "23502":
      return "notEnrolled";
    default:
      return "generic";
  }
}

function emptyToUndefined(value: FormDataEntryValue | null): string | undefined {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

/**
 * Manual mark entry (Course owner only — RLS marks_staff_* enforces Course
 * ownership + marks.manage). Writes go straight to `marks`;
 * private.record_mark_history appends the P6 history row in the same
 * transaction (source defaults to 'manual').
 */
export async function saveMarkAction(formData: FormData): Promise<ActionResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return { ok: false, error: "notAuthorized" };

  const { data: profile } = await supabase
    .from("profiles")
    .select("id, university_id")
    .eq("auth_user_id", user.id)
    .maybeSingle();
  if (!profile) return { ok: false, error: "notAuthorized" };

  const parsed = markInputSchema.safeParse({
    assessmentId: emptyToUndefined(formData.get("assessmentId")),
    studentId: emptyToUndefined(formData.get("studentId")),
    score: typeof formData.get("score") === "string" ? formData.get("score") : "",
  });
  if (!parsed.success) return { ok: false, error: "invalidInput" };

  const { data: assessment } = await supabase
    .from("assessments")
    .select("id, course_id, total, university_id, section_id")
    .eq("id", parsed.data.assessmentId)
    .maybeSingle();
  if (!assessment || assessment.university_id !== profile.university_id) {
    return { ok: false, error: "notAuthorized" };
  }
  if (parsed.data.score !== null && parsed.data.score > assessment.total) {
    return { ok: false, error: "scoreTooHigh" };
  }

  // A mark may only exist for a student actively enrolled in the Course —
  // and when the assessment targets one section, only in that section.
  const { data: enrollment } = await supabase
    .from("enrollments")
    .select("id, section_id, sections!inner(course_id)")
    .eq("profile_id", parsed.data.studentId)
    .eq("status", "active")
    .eq("sections.course_id", assessment.course_id)
    .limit(1)
    .maybeSingle();
  if (!enrollment) return { ok: false, error: "notEnrolled" };
  if (assessment.section_id != null && enrollment.section_id !== assessment.section_id) {
    return { ok: false, error: "notEnrolled" };
  }

  const score = parsed.data.score;
  const status = score === null ? "pending" : "graded";
  const { data: existing } = await supabase
    .from("marks")
    .select("id")
    .eq("assessment_id", assessment.id)
    .eq("student_id", parsed.data.studentId)
    .maybeSingle();

  let error;
  if (existing) {
    ({ error } = await supabase.from("marks").update({ score, status }).eq("id", existing.id));
  } else {
    ({ error } = await supabase.from("marks").insert({
      university_id: profile.university_id,
      created_by: profile.id,
      assessment_id: assessment.id,
      student_id: parsed.data.studentId,
      score,
      status,
    }));
  }
  if (error) return { ok: false, error: mapError(error.code) };

  revalidatePath(`/app/marks/${assessment.id}`);
  revalidatePath(`/app/courses/${assessment.course_id}`);
  revalidatePath(`/app/courses/${assessment.course_id}/marksheet`);
  revalidatePath("/app/marks");
  revalidatePath("/app");
  return { ok: true };
}

/**
 * Release (or hide) an assessment's marks for students. Student-facing reads
 * all filter `assessments.visibility = 'students'`, so without this a saved
 * mark stays invisible forever. RLS assessments_manage gates the update to the
 * Course owner.
 */
export async function setAssessmentReleaseAction(formData: FormData): Promise<ActionResult> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return { ok: false, error: "notAuthorized" };

  const parsed = assessmentReleaseSchema.safeParse({
    assessmentId: emptyToUndefined(formData.get("assessmentId")),
    visibility: emptyToUndefined(formData.get("visibility")),
  });
  if (!parsed.success) return { ok: false, error: "invalidInput" };

  const { data: updated, error } = await supabase
    .from("assessments")
    .update({ visibility: parsed.data.visibility })
    .eq("id", parsed.data.assessmentId)
    .select("id, course_id")
    .maybeSingle();
  if (error) return { ok: false, error: mapError(error.code) };
  if (!updated) return { ok: false, error: "notAuthorized" };

  revalidatePath(`/app/marks/${updated.id}`);
  revalidatePath(`/app/courses/${updated.course_id}`);
  revalidatePath(`/app/courses/${updated.course_id}/marksheet`);
  revalidatePath("/app/marks");
  revalidatePath("/app");
  return { ok: true };
}
