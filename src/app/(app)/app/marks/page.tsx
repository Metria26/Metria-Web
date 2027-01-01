import type { Metadata } from "next";
import Link from "next/link";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { EmptyState } from "@/components/states/empty-state";
import { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";

export const metadata: Metadata = {
  title: "Marks",
};

// Per-user, RLS-scoped data behind auth: request-time only.
export const instant = false;

type CourseRow = {
  id: string;
  code: string;
  title: string;
  owner_profile_id: string;
};

export default async function MarksHubPage() {
  await connection();
  const t = await getTranslations("Marks.hub");
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  const { data: profile } = user
    ? await supabase
        .from("profiles")
        .select("id, display_name, university_id")
        .eq("auth_user_id", user.id)
        .maybeSingle()
    : { data: null };

  if (!user || !profile) {
    return <EmptyState title={t("empty.signedOutTitle")} description={t("empty.signedOutBody")} />;
  }

  const roles = await loadViewerRoleInfo(supabase, profile.id, profile.university_id);
  const { data: adminRow } = await supabase
    .from("platform_admins")
    .select("id")
    .eq("profile_id", profile.id)
    .is("revoked_at", null)
    .maybeSingle();
  const isAdmin = !!adminRow;

  // --- Owned Courses (single owner) + admin break-glass all tenant Courses.
  const { data: allCoursesRes } = await supabase
    .from("courses")
    .select("id, code, title, owner_profile_id")
    .order("created_at", { ascending: false });
  const allCourses = (allCoursesRes.data ?? []) as CourseRow[];
  const ownedCourses = isAdmin
    ? allCourses
    : roles.canTeach
      ? allCourses.filter((course) => course.owner_profile_id === profile.id)
      : [];
  const ownedCourseIds = ownedCourses.map((course) => course.id);

  const [assessmentsRes, sectionsRes] = await Promise.all([
    ownedCourseIds.length > 0
      ? supabase
          .from("assessments")
          .select("id, title, course_id, assessment_type, section_id")
          .in("course_id", ownedCourseIds)
          .order("created_at")
      : Promise.resolve({
          data: [] as {
            id: string;
            title: string;
            course_id: string;
            section_id: string | null;
          }[],
        }),
    ownedCourseIds.length > 0
      ? supabase
          .from("sections")
          .select("id, section_code")
          .in("course_id", ownedCourseIds)
          .order("section_code")
      : Promise.resolve({ data: [] as { id: string; section_code: string }[] }),
  ]);

  const staffAssessments = (assessmentsRes.data ?? []) as {
    id: string;
    title: string;
    course_id: string;
    section_id: string | null;
  }[];
  const sectionCodeById = new Map(
    ((sectionsRes.data ?? []) as { id: string; section_code: string }[]).map((section) => [
      section.id,
      section.section_code,
    ]),
  );

  // --- Own marks (student read policy: released assessments, own rows only).
  const { data: ownMarks } = await supabase
    .from("marks")
    .select("score, status, assessments ( id, title, course_id, courses ( id, code, title ) )")
    .eq("student_id", profile.id);

  const marksheetCards = new Map<
    string,
    { courseId: string; label: string; graded: number; pending: number }
  >();
  for (const row of ownMarks ?? []) {
    const assessment = row.assessments as unknown as {
      id: string;
      title: string;
      course_id: string;
      courses: CourseRow | null;
    } | null;
    if (!assessment) continue;
    const course = assessment.courses;
    const label = course ? `${course.code} — ${course.title}` : assessment.title;
    const entry = marksheetCards.get(assessment.course_id) ?? {
      courseId: assessment.course_id,
      label,
      graded: 0,
      pending: 0,
    };
    if (row.score === null) entry.pending += 1;
    else entry.graded += 1;
    marksheetCards.set(assessment.course_id, entry);
  }

  return (
    <div className="flex flex-col gap-10">
      <div className="grid gap-1">
        <h1 className="text-2xl font-semibold tracking-tight" data-testid="marks-title">
          {t("title", { name: profile.display_name })}
        </h1>
        <p className="text-sm text-muted-foreground">{t("subtitle")}</p>
      </div>

      <section className="grid gap-3" aria-labelledby="teaching-heading">
        <h2 id="teaching-heading" className="text-lg font-semibold">
          {t("teaching")}
        </h2>
        {ownedCourses.length === 0 ? (
          <EmptyState title={t("empty.staffTitle")} description={t("empty.staffBody")} />
        ) : (
          <ul className="grid gap-3" data-testid="hub-teaching-list">
            {ownedCourses.map((course) => {
              const assessments = staffAssessments.filter(
                (assessment) => assessment.course_id === course.id,
              );
              return (
                <li
                  key={course.id}
                  className="grid gap-2 rounded-lg border bg-card p-4"
                  data-testid="hub-course-card"
                >
                  <span className="font-medium">
                    {course.code} — {course.title}
                  </span>
                  {assessments.length === 0 ? (
                    <span className="text-sm text-muted-foreground">{t("noAssessments")}</span>
                  ) : (
                    <ul className="flex flex-wrap gap-2">
                      {assessments.map((assessment) => {
                        const sectionCode = assessment.section_id
                          ? sectionCodeById.get(assessment.section_id)
                          : null;
                        return (
                          <li key={assessment.id} className="flex items-center gap-1">
                            <Link
                              href={`/app/marks/${assessment.id}`}
                              className="inline-flex h-9 items-center rounded-lg border border-input bg-background px-3 text-sm font-medium transition-colors hover:bg-accent focus-visible:outline-2 focus-visible:outline-ring"
                              data-testid="hub-assessment-link"
                            >
                              {t("enterMarks", { title: assessment.title })}
                            </Link>
                            {sectionCode ? (
                              <span
                                className="text-xs text-muted-foreground"
                                data-testid="hub-assessment-section"
                              >
                                {sectionCode}
                              </span>
                            ) : null}
                          </li>
                        );
                      })}
                    </ul>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </section>

      <section className="grid gap-3" aria-labelledby="sheets-heading">
        <h2 id="sheets-heading" className="text-lg font-semibold">
          {t("myMarksheets")}
        </h2>
        {marksheetCards.size === 0 ? (
          <EmptyState title={t("empty.studentTitle")} description={t("empty.studentBody")} />
        ) : (
          <ul className="grid gap-2" data-testid="hub-marksheet-list">
            {[...marksheetCards.values()].map((card) => (
              <li
                key={card.courseId}
                className="flex flex-wrap items-center justify-between gap-3 rounded-lg border bg-card px-4 py-3"
                data-testid="hub-marksheet-card"
              >
                <span className="grid gap-0.5">
                  <span className="font-medium">{card.label}</span>
                  <span className="text-sm text-muted-foreground">
                    {t("scoreSummary", { graded: card.graded, pending: card.pending })}
                  </span>
                </span>
                <Link
                  href={`/app/courses/${card.courseId}/marksheet`}
                  className="inline-flex h-9 items-center rounded-lg bg-primary px-4 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90 focus-visible:outline-2 focus-visible:outline-ring"
                  data-testid="marksheet-link"
                >
                  {t("openMarksheet")}
                </Link>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
