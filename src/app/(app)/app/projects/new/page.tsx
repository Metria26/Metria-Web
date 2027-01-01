import type { Metadata } from "next";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { DashboardForm } from "@/features/projects/ui/dashboard-form";

export const metadata: Metadata = {
  title: "New project dashboard",
};

export const instant = false;

export default async function NewProjectDashboardPage() {
  await connection();
  const t = await getTranslations("Projects");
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

  if (!profile) {
    return (
      <main className="mx-auto w-full max-w-4xl px-4 py-10">
        <h1 className="text-2xl font-bold">{t("new.title")}</h1>
        <p className="mt-4 text-sm text-muted-foreground">{t("hub.signIn")}</p>
      </main>
    );
  }

  const roles = await loadViewerRoleInfo(supabase, profile.id, profile.university_id);
  let courseRows: { id: string; code: string; title: string }[] = [];
  if (roles.canTeach) {
    const { data } = await supabase
      .from("courses")
      .select("id, code, title")
      .eq("owner_profile_id", profile.id)
      .order("code");
    courseRows = (data ?? []) as { id: string; code: string; title: string }[];
  }
  const courseIds = courseRows.map((row) => row.id);

  const sectionsRes =
    courseIds.length > 0
      ? await supabase
          .from("sections")
          .select("id, section_code, course_id")
          .in("course_id", courseIds)
          .order("section_code")
      : { data: [] as { id: string; section_code: string; course_id: string }[] };

  const courses = courseRows
    .map((row) => ({
      id: row.id,
      label: `${row.code} — ${row.title}`,
    }))
    .sort((a, b) => a.label.localeCompare(b.label));

  const sections = (
    (sectionsRes.data ?? []) as { id: string; section_code: string; course_id: string }[]
  ).map((row) => ({ id: row.id, label: row.section_code, courseId: row.course_id }));

  return (
    <main className="mx-auto w-full max-w-4xl px-4 py-10">
      <h1 className="text-2xl font-bold" data-testid="new-dashboard-title">
        {t("new.title")}
      </h1>
      <p className="mt-1 text-sm text-muted-foreground">{t("new.subtitle")}</p>
      <div className="mt-6">
        {courses.length === 0 ? (
          <p className="rounded-xl border border-dashed p-6 text-center text-sm text-muted-foreground">
            {t("new.noCourses")}
          </p>
        ) : (
          <DashboardForm courses={courses} sections={sections} mode="create" />
        )}
      </div>
    </main>
  );
}
