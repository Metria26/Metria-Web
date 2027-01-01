import type { Metadata } from "next";
import Link from "next/link";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { EmptyState } from "@/components/states/empty-state";
import { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { PeriodForm } from "@/features/booking/ui/forms";

export const metadata: Metadata = {
  title: "New period",
};

export const instant = false;

export default async function NewBookingPeriodPage() {
  await connection();
  const t = await getTranslations("Booking");
  const supabase = await createClient();

  const {
    data: { user },
  } = await supabase.auth.getUser();

  const { data: profile } = user
    ? await supabase
        .from("profiles")
        .select("id, university_id")
        .eq("auth_user_id", user.id)
        .maybeSingle()
    : { data: null };

  const roles = profile
    ? await loadViewerRoleInfo(supabase, profile.id, profile.university_id)
    : { roleNames: [], canTeach: false, isStudent: false };

  let courseRows: { id: string; code: string; title: string }[] = [];
  if (profile && roles.canTeach) {
    const { data } = await supabase
      .from("courses")
      .select("id, code, title")
      .eq("owner_profile_id", profile.id)
      .order("code");
    courseRows = (data ?? []) as { id: string; code: string; title: string }[];
  }
  const ownedCourseIds = courseRows.map((course) => course.id);

  const sectionsRes =
    ownedCourseIds.length > 0
      ? await supabase
          .from("sections")
          .select("id, section_code, course_id")
          .in("course_id", ownedCourseIds)
          .order("section_code")
      : { data: [] as { id: string; section_code: string; course_id: string }[] };

  const courses = courseRows.map((course) => ({
    id: course.id,
    label: `${course.code} — ${course.title}`,
  }));
  const sections = (sectionsRes.data ?? []).map((section) => ({
    id: section.id,
    label: section.section_code,
    courseId: section.course_id,
  }));

  return (
    <div className="flex flex-col gap-6">
      <div className="grid gap-1">
        <Link
          href="/app/bookings"
          className="text-sm text-primary hover:underline"
          data-testid="back-to-bookings"
        >
          {t("backToList")}
        </Link>
        <h1 className="text-2xl font-semibold tracking-tight">{t("newPeriod")}</h1>
      </div>
      {courses.length === 0 ? (
        <div data-testid="no-owned-courses">
          <EmptyState title={t("notStaffTitle")} description={t("notStaffHint")} />
        </div>
      ) : (
        <PeriodForm courses={courses} sections={sections} />
      )}
    </div>
  );
}
