import type { Metadata } from "next";
import Link from "next/link";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { EmptyState } from "@/components/states/empty-state";
import { createClient } from "@/lib/supabase/server";
import { deleteCourseAction } from "@/features/academics/actions";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { ConfirmDeleteDialogButton } from "@/components/ui/confirm-delete-dialog";

export const metadata: Metadata = {
  title: "Courses",
};

export const instant = false;

type CourseRow = {
  id: string;
  code: string;
  title: string;
  term_id: string;
  owner_profile_id: string;
};

export default async function CoursesPage() {
  await connection();
  const t = await getTranslations("Courses");
  const supabase = await createClient();

  const {
    data: { user },
  } = await supabase.auth.getUser();

  const { data: userProfile } = user
    ? await supabase
        .from("profiles")
        .select("id, university_id")
        .eq("auth_user_id", user.id)
        .maybeSingle()
    : { data: null };

  const { data: adminRow } = userProfile
    ? await supabase
        .from("platform_admins")
        .select("id")
        .eq("profile_id", userProfile.id)
        .is("revoked_at", null)
        .maybeSingle()
    : { data: null };

  const isAdmin = !!adminRow;
  const roles = userProfile
    ? await loadViewerRoleInfo(supabase, userProfile.id, userProfile.university_id)
    : { roleNames: [], canTeach: false, isStudent: false };

  const [coursesRes, termsRes] = await Promise.all([
    supabase
      .from("courses")
      .select("id, code, title, term_id, owner_profile_id")
      .order("created_at", { ascending: false }),
    supabase.from("terms").select("id, name"),
  ]);

  const allCourses = (coursesRes.data ?? []) as CourseRow[];
  const termsById = new Map(
    ((termsRes.data ?? []) as { id: string; name: string }[]).map((term) => [term.id, term.name]),
  );

  let enrolledCourseIds = new Set<string>();
  if (userProfile) {
    const { data: myEnrollments } = await supabase
      .from("enrollments")
      .select("section_id")
      .eq("profile_id", userProfile.id)
      .eq("status", "active");
    const sectionIds = (myEnrollments ?? []).map((row) => row.section_id);
    if (sectionIds.length > 0) {
      const { data: sections } = await supabase
        .from("sections")
        .select("course_id")
        .in("id", sectionIds);
      enrolledCourseIds = new Set(
        ((sections ?? []) as { course_id: string }[]).map((section) => section.course_id),
      );
    }
  }

  const ownedCourseIds = new Set(
    userProfile && roles.canTeach
      ? allCourses
          .filter((course) => course.owner_profile_id === userProfile.id)
          .map((course) => course.id)
      : [],
  );

  const visibleCourses = isAdmin
    ? allCourses
    : allCourses.filter(
        (course) => ownedCourseIds.has(course.id) || enrolledCourseIds.has(course.id),
      );

  const courses = visibleCourses.map((course) => ({
    ...course,
    termName: course.term_id ? (termsById.get(course.term_id) ?? null) : null,
    isOwner: ownedCourseIds.has(course.id),
    isEnrolled: enrolledCourseIds.has(course.id),
  }));

  return (
    <div className="flex flex-col gap-6 max-w-5xl mx-auto py-2">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b pb-6">
        <div>
          <h1 className="text-3xl font-bold tracking-tight">{t("title")}</h1>
          <p className="text-sm text-muted-foreground mt-1">
            Courses you own and Courses you are enrolled in.
          </p>
        </div>
        {roles.canTeach ? (
          <Link
            href="/app/courses/new"
            className="inline-flex h-10 items-center rounded-lg bg-primary px-4 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90 focus-visible:outline-2 focus-visible:outline-ring"
            data-testid="new-course-link"
          >
            + {t("newCourse")}
          </Link>
        ) : null}
      </div>

      {courses.length === 0 ? (
        <EmptyState
          title={t("empty.title")}
          description={t("empty.body")}
          action={roles.canTeach ? { href: "/app/courses/new", label: t("newCourse") } : undefined}
        />
      ) : (
        <ul className="grid gap-3 sm:grid-cols-2" data-testid="courses-list">
          {courses.map((course) => {
            const canDelete = isAdmin || course.isOwner;
            return (
              <li key={course.id} className="flex flex-col">
                <Link
                  href={`/app/courses/${course.id}`}
                  className="flex items-center justify-between rounded-xl border bg-card p-5 transition-all hover:border-primary hover:shadow-md focus-visible:outline-2 focus-visible:outline-ring"
                  data-testid="course-item"
                >
                  <span className="grid gap-1">
                    <span className="font-semibold text-base">
                      {course.code} — {course.title}
                    </span>
                    <span className="text-xs text-muted-foreground">
                      {course.termName ?? ""}
                      {course.isOwner ? " · Owner TA" : course.isEnrolled ? " · Enrolled" : ""}
                    </span>
                  </span>
                  <span aria-hidden className="text-muted-foreground text-lg">
                    →
                  </span>
                </Link>
                {canDelete ? (
                  <div className="mt-2 flex justify-end">
                    <ConfirmDeleteDialogButton
                      label={t("actions.deleteCourse")}
                      confirmMessage={t("confirm.deleteCourse", { code: course.code })}
                      requireTyping={course.code}
                      hiddenFields={{ courseId: course.id, force: "true" }}
                      action={deleteCourseAction}
                      testId={`delete-course-${course.id.slice(0, 8)}`}
                      buttonClass="inline-flex h-8 items-center rounded-lg border border-destructive/40 bg-background px-2.5 text-xs font-medium text-destructive transition-colors hover:bg-destructive/10 focus-visible:outline-2 focus-visible:outline-ring focus-visible:outline-offset-2"
                    />
                  </div>
                ) : null}
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
