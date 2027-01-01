import type { Metadata } from "next";
import Link from "next/link";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { EmptyState } from "@/components/states/empty-state";
import { createClient } from "@/lib/supabase/server";
import { deletePeriodAction } from "@/features/booking/actions";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { ConfirmDeleteDialogButton } from "@/components/ui/confirm-delete-dialog";
import { formatDateTime } from "@/lib/time-format";

export const metadata: Metadata = {
  title: "Bookings",
};

export const instant = false;

type PeriodRow = {
  id: string;
  title: string;
  starts_at: string;
  ends_at: string;
  cutoff_hours: number;
  course_id: string;
  section_id: string;
};

export default async function BookingsPage() {
  await connection();
  const t = await getTranslations("Booking");
  const supabase = await createClient();

  const { data: periods } = await supabase
    .from("evaluation_periods")
    .select("id, title, starts_at, ends_at, cutoff_hours, course_id, section_id")
    .order("starts_at", { ascending: true });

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
  const { data: adminRow } = profile
    ? await supabase
        .from("platform_admins")
        .select("id")
        .eq("profile_id", profile.id)
        .is("revoked_at", null)
        .maybeSingle()
    : { data: null };
  const isAdmin = !!adminRow;

  let ownedCourseIds: string[] = [];
  if (profile && (roles.canTeach || isAdmin)) {
    let ownedQuery = supabase.from("courses").select("id, code, title, owner_profile_id");
    if (!isAdmin) ownedQuery = ownedQuery.eq("owner_profile_id", profile.id);
    const { data: ownedCourses } = await ownedQuery;
    ownedCourseIds = ((ownedCourses ?? []) as { id: string }[]).map((course) => course.id);
  }
  const canManage = ownedCourseIds.length > 0;

  const courseIds = [...new Set((periods ?? []).map((period) => period.course_id))];
  const sectionIds = [...new Set((periods ?? []).map((period) => period.section_id))];
  const [coursesRes, sectionsRes] = await Promise.all([
    courseIds.length > 0
      ? supabase.from("courses").select("id, code, title").in("id", courseIds)
      : Promise.resolve({ data: [] as { id: string; code: string; title: string }[] }),
    sectionIds.length > 0
      ? supabase.from("sections").select("id, section_code").in("id", sectionIds)
      : Promise.resolve({ data: [] as { id: string; section_code: string }[] }),
  ]);

  const courseRows = (coursesRes.data ?? []) as { id: string; code: string; title: string }[];
  const courseLabels = new Map(courseRows.map((course) => [course.id, course]));
  const sectionLabels = new Map(
    ((sectionsRes.data ?? []) as { id: string; section_code: string }[]).map((section) => [
      section.id,
      section.section_code,
    ]),
  );

  const rows = (periods ?? []) as PeriodRow[];

  return (
    <div className="flex flex-col gap-8 max-w-5xl mx-auto py-2">
      <div className="flex flex-wrap items-center justify-between gap-4 border-b pb-6">
        <div>
          <h1 className="text-3xl font-bold tracking-tight">{t("title")}</h1>
          <p className="text-sm text-muted-foreground mt-1">{t("hubHint")}</p>
        </div>
        {canManage ? (
          <Link
            href="/app/bookings/new"
            className="inline-flex h-10 items-center rounded-lg bg-primary px-4 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90 focus-visible:outline-2 focus-visible:outline-ring"
            data-testid="new-period-link"
          >
            + {t("newPeriod")}
          </Link>
        ) : null}
      </div>

      {rows.length === 0 ? (
        <EmptyState title={t("noPeriods")} description={t("noPeriodsHint")} />
      ) : (
        <div className="grid gap-4 sm:grid-cols-2" data-testid="booking-periods">
          {rows.map((period) => {
            const course = courseLabels.get(period.course_id);
            const courseCode = course?.code ?? "";
            const courseTitle = course?.title ?? "";
            const sectionCode = sectionLabels.get(period.section_id) ?? "";
            const canDelete = isAdmin || ownedCourseIds.includes(period.course_id);
            return (
              <div
                key={period.id}
                className="group flex min-w-0 flex-col justify-between rounded-2xl border border-white/20 bg-card/75 p-6 shadow-sm backdrop-blur-md transition-all hover:border-primary/50 hover:shadow-md dark:border-white/10"
                data-testid="booking-period"
              >
                <div className="grid gap-2">
                  <div className="flex items-center justify-between gap-2">
                    <span className="inline-flex items-center rounded-md bg-primary/10 px-2 py-1 text-xs font-semibold text-primary">
                      {courseCode} {sectionCode ? `· Sec ${sectionCode}` : ""}
                    </span>
                    <span className="text-xs text-muted-foreground font-medium whitespace-nowrap">
                      {t("cutoffChip", { hours: period.cutoff_hours })}
                    </span>
                  </div>
                  <Link
                    href={`/app/bookings/${period.id}`}
                    data-testid="booking-period-link"
                    className="rounded focus-visible:outline-2 focus-visible:outline-ring"
                  >
                    <h2 className="break-words font-semibold text-lg group-hover:text-primary transition-colors">
                      {period.title}
                    </h2>
                    {courseTitle ? (
                      <p className="text-xs text-muted-foreground mt-0.5">{courseTitle}</p>
                    ) : null}
                  </Link>
                  <div className="mt-2 flex min-w-0 flex-wrap items-center gap-1.5 border-t pt-3 text-xs text-muted-foreground">
                    <span>🕒</span>
                    <span>
                      {t("window", {
                        start: formatDateTime(period.starts_at),
                        end: formatDateTime(period.ends_at),
                      })}
                    </span>
                  </div>
                </div>
                <div className="mt-4 pt-3 border-t flex items-center justify-between gap-2 text-xs font-semibold text-primary">
                  <Link
                    href={`/app/bookings/${period.id}`}
                    className="inline-flex items-center gap-1 rounded focus-visible:outline-2 focus-visible:outline-ring"
                  >
                    {t("viewSlot")}
                    <span className="group-hover:translate-x-1 transition-transform">→</span>
                  </Link>
                  {canDelete ? (
                    <ConfirmDeleteDialogButton
                      label={t("actions.delete")}
                      confirmMessage={t("confirm.deletePeriod", { title: period.title })}
                      requireTyping={period.title}
                      hiddenFields={{ periodId: period.id }}
                      action={deletePeriodAction}
                      testId={`delete-period-${period.id.slice(0, 8)}`}
                      buttonClass="inline-flex h-7 items-center rounded-md border border-destructive/40 bg-background px-2 text-xs font-medium text-destructive transition-colors hover:bg-destructive/10 focus-visible:outline-2 focus-visible:outline-ring"
                    />
                  ) : null}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
