import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { CourseForm } from "@/features/academics/ui/forms";

export const metadata: Metadata = {
  title: "New Course",
};

export const instant = false;

export default async function NewCoursePage() {
  await connection();
  const t = await getTranslations("Courses");
  const supabase = await createClient();

  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) redirect("/auth/sign-in");

  const { data: profile } = await supabase
    .from("profiles")
    .select("id, university_id")
    .eq("auth_user_id", user.id)
    .maybeSingle();

  if (!profile) redirect("/app/courses");

  const roles = await loadViewerRoleInfo(supabase, profile.id, profile.university_id);
  if (!roles.canTeach) redirect("/app/courses");

  const [terms, departments] = await Promise.all([
    supabase.from("terms").select("id, name").order("starts_on", { ascending: false }),
    supabase.from("departments").select("id, name").order("name"),
  ]);

  const termOptions = ((terms.data ?? []) as { id: string; name: string }[]).map((row) => ({
    id: row.id,
    label: row.name,
  }));
  const departmentOptions = ((departments.data ?? []) as { id: string; name: string }[]).map(
    (row) => ({ id: row.id, label: row.name }),
  );

  return (
    <div className="flex flex-col gap-6">
      <div className="grid gap-2">
        <h1 className="text-2xl font-semibold tracking-tight">{t("newCourse")}</h1>
        <p className="text-sm text-muted-foreground">{t("newCourseHint")}</p>
      </div>

      {termOptions.length === 0 ? (
        <p className="text-sm text-muted-foreground" data-testid="course-form-hint">
          {t("courseNeedsTerm")}
        </p>
      ) : null}

      <CourseForm departments={departmentOptions} terms={termOptions} />
    </div>
  );
}
