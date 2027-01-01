import type { Metadata } from "next";
import Link from "next/link";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { DashboardStatusBadge, GroupStatusBadge } from "@/features/projects/ui/status-badge";
import {
  PendingRequestsDropdown,
  type PendingRequestItem,
} from "@/features/projects/ui/pending-requests-dropdown";
import { formatDateTime } from "@/lib/time-format";

export const metadata: Metadata = {
  title: "Projects",
};

export const instant = false;

type DashboardRow = {
  id: string;
  title: string;
  status: string;
  opens_at: string | null;
  deadline_at: string | null;
  course_id: string;
  section_id: string | null;
  min_members: number;
  max_members: number;
  group_id_prefix: string;
};

type GroupRow = {
  id: string;
  dashboard_id: string;
  group_id: string;
  project_title: string;
  status: string;
  submission_status: string;
};

type MemberRequestRow = {
  id: string;
  group_id: string;
  request_type: string;
  payload: Record<string, unknown> | null;
  created_at: string;
};

export default async function ProjectsHubPage() {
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
      <main className="mx-auto w-full max-w-6xl px-4 py-10">
        <h1 className="text-2xl font-bold">{t("hub.title")}</h1>
        <p className="mt-4 text-sm text-muted-foreground">{t("hub.signIn")}</p>
      </main>
    );
  }

  const roles = await loadViewerRoleInfo(supabase, profile.id, profile.university_id);
  const { data: adminRow } = await supabase
    .from("platform_admins")
    .select("id")
    .eq("profile_id", profile.id)
    .is("revoked_at", null)
    .maybeSingle();
  const isAdmin = !!adminRow;

  let ownedCourseIds: string[] = [];
  if (roles.canTeach || isAdmin) {
    const { data } = await supabase.from("courses").select("id").eq("owner_profile_id", profile.id);
    ownedCourseIds = ((data ?? []) as { id: string }[]).map((row) => row.id);
  }
  if (isAdmin) {
    const { data } = await supabase.from("courses").select("id");
    ownedCourseIds = ((data ?? []) as { id: string }[]).map((row) => row.id);
  }
  const ownedCourseSet = new Set(ownedCourseIds);

  const { data: myEnrollments } = await supabase
    .from("enrollments")
    .select("section_id")
    .eq("profile_id", profile.id)
    .eq("status", "active");
  let enrolledCourseIds = new Set<string>();
  const sectionIds = (myEnrollments ?? []).map((row) => row.section_id);
  if (sectionIds.length > 0) {
    const { data: sections } = await supabase
      .from("sections")
      .select("course_id")
      .in("id", sectionIds);
    enrolledCourseIds = new Set(
      ((sections ?? []) as { course_id: string }[]).map((row) => row.course_id),
    );
  }

  const [dashboardsRes, myMembersRes] = await Promise.all([
    supabase
      .from("project_dashboards")
      .select(
        "id, title, status, opens_at, deadline_at, course_id, section_id, min_members, max_members, group_id_prefix",
      )
      .order("created_at", { ascending: false }),
    supabase.from("project_group_members").select("group_id").eq("profile_id", profile.id),
  ]);

  const dashboards = (dashboardsRes.data ?? []) as DashboardRow[];
  const myMemberRows = (myMembersRes.data ?? []) as { group_id: string }[];

  const courseIds = [...new Set(dashboards.map((row) => row.course_id))];
  const dashboardSectionIds = [
    ...new Set(dashboards.map((row) => row.section_id).filter((id): id is string => id !== null)),
  ];
  const [coursesRes, sectionsRes] = await Promise.all([
    courseIds.length > 0
      ? supabase.from("courses").select("id, code, title").in("id", courseIds)
      : Promise.resolve({ data: [] as unknown[] }),
    dashboardSectionIds.length > 0
      ? supabase.from("sections").select("id, section_code").in("id", dashboardSectionIds)
      : Promise.resolve({ data: [] as unknown[] }),
  ]);
  const courseLabels = new Map(
    (
      (coursesRes.data ?? []) as {
        id: string;
        code: string;
        title: string;
      }[]
    ).map((row) => [row.id, `${row.code} — ${row.title}`]),
  );
  const sectionLabels = new Map(
    ((sectionsRes.data ?? []) as { id: string; section_code: string }[]).map((row) => [
      row.id,
      row.section_code,
    ]),
  );

  const dashboardIds = dashboards.map((row) => row.id);
  const [groupsRes, requestsRes] = await Promise.all([
    dashboardIds.length > 0
      ? supabase
          .from("project_groups")
          .select("id, dashboard_id, group_id, project_title, status, submission_status")
          .in("dashboard_id", dashboardIds)
          .is("deleted_at", null)
      : Promise.resolve({ data: [] as unknown[] }),
    supabase
      .from("project_member_requests")
      .select("id, group_id, request_type, payload, created_at")
      .eq("status", "pending"),
  ]);
  const groups = (groupsRes.data ?? []) as GroupRow[];
  const requests = (requestsRes.data ?? []) as MemberRequestRow[];

  const { data: myGroupRows } =
    myMemberRows.length > 0
      ? await supabase
          .from("project_groups")
          .select("id, dashboard_id, group_id, project_title, status, submission_status")
          .in(
            "id",
            myMemberRows.map((row) => row.group_id),
          )
          .is("deleted_at", null)
      : { data: [] as unknown[] };
  const myGroups = (myGroupRows ?? []) as GroupRow[];
  const myGroupByDashboard = new Map(myGroups.map((group) => [group.dashboard_id, group]));

  const ownedDashboards = isAdmin
    ? dashboards
    : dashboards.filter((dashboard) => ownedCourseSet.has(dashboard.course_id));
  const ownedDashboardIds = new Set(ownedDashboards.map((dashboard) => dashboard.id));
  const studentDashboards = dashboards.filter(
    (dashboard) =>
      (dashboard.status === "published" || dashboard.status === "closed") &&
      !ownedDashboardIds.has(dashboard.id) &&
      (enrolledCourseIds.has(dashboard.course_id) || myGroupByDashboard.has(dashboard.id)),
  );
  const showStaff = roles.canTeach || isAdmin || ownedDashboards.length > 0;
  const showStudent = roles.isStudent || studentDashboards.length > 0 || myGroups.length > 0;

  const ownedGroups = groups.filter((group) => ownedDashboardIds.has(group.dashboard_id));
  const requestsByGroup = new Map<string, MemberRequestRow[]>();
  for (const request of requests) {
    const groupRequests = requestsByGroup.get(request.group_id) ?? [];
    groupRequests.push(request);
    requestsByGroup.set(request.group_id, groupRequests);
  }
  const pendingItems: PendingRequestItem[] = ownedGroups.flatMap((group) => {
    const groupRequests = requestsByGroup.get(group.id) ?? [];
    if (groupRequests.length === 0) return [];
    const dashboard = ownedDashboards.find((row) => row.id === group.dashboard_id);
    return [
      {
        id: group.id,
        primary: dashboard?.title ?? t("groups.title"),
        secondary: [
          t("hub.pendingGroup", { group: group.group_id }),
          t("hub.pendingProject", { project: group.project_title || "—" }),
          t("hub.pendingRequestCount", { count: groupRequests.length }),
        ].join(" · "),
        count: groupRequests.length,
        href: `/app/projects/${group.dashboard_id}/groups/${group.id}`,
        changes: groupRequests.map((request) => {
          if (request.request_type !== "add") return t("requests.remove");
          const payload = request.payload ?? {};
          const name = typeof payload.name === "string" ? payload.name : "";
          const regNo =
            typeof payload.reg_no === "string"
              ? payload.reg_no
              : typeof payload.regNo === "string"
                ? payload.regNo
                : "";
          return `${t("requests.add")}: ${[name, regNo].filter(Boolean).join(" ")}`.trim();
        }),
      },
    ];
  });
  const awaitingReview = ownedGroups.filter(
    (group) => group.status === "submitted" || group.status === "under_review",
  );

  return (
    <main className="mx-auto w-full max-w-6xl px-4 py-10">
      <header className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="text-2xl font-bold" data-testid="projects-title">
            {t("hub.title")}
          </h1>
          <p className="text-sm text-muted-foreground">
            {showStaff && showStudent
              ? `${t("hub.staffSubtitle")} · ${t("hub.studentSubtitle")}`
              : showStaff
                ? t("hub.staffSubtitle")
                : t("hub.studentSubtitle")}
          </p>
        </div>
        {showStaff ? (
          <div className="flex gap-2">
            <Link
              href="/app/projects/new"
              className="inline-flex h-9 items-center rounded-lg bg-primary px-3 text-sm font-medium text-primary-foreground hover:bg-primary/90"
              data-testid="projects-new"
            >
              {t("hub.newDashboard")}
            </Link>
          </div>
        ) : null}
      </header>

      {showStaff ? (
        <>
          <dl className="mt-6 grid gap-3 sm:grid-cols-4" data-testid="projects-stats">
            <Stat label={t("stats.dashboards")} value={ownedDashboards.length} />
            <Stat
              label={t("stats.published")}
              value={ownedDashboards.filter((row) => row.status === "published").length}
            />
            <Stat
              label={t("stats.groups")}
              value={ownedGroups.filter((group) => group.status !== "archived").length}
            />
            <Stat label={t("stats.awaitingReview")} value={awaitingReview.length} />
          </dl>
          <PendingRequestsDropdown
            title={t("hub.pendingRequests", {
              count: pendingItems.reduce((sum, item) => sum + item.count, 0),
            })}
            hint={t("hub.pendingRequestsHint")}
            reviewLabel={t("hub.pendingReview")}
            items={pendingItems}
          />

          <section className="mt-8 grid gap-3">
            <h2 className="text-lg font-semibold">{t("hub.dashboardsHeading")}</h2>
            {ownedDashboards.map((dashboard) => {
              const dashboardGroups = ownedGroups.filter(
                (group) => group.dashboard_id === dashboard.id,
              );
              return (
                <article
                  key={dashboard.id}
                  className="rounded-xl border p-4"
                  data-testid={`dashboard-card-${dashboard.id}`}
                >
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="min-w-0">
                      <Link
                        href={`/app/projects/${dashboard.id}`}
                        className="text-base font-semibold underline-offset-4 hover:underline"
                      >
                        {dashboard.title}
                      </Link>
                      <p className="text-xs text-muted-foreground">
                        {courseLabels.get(dashboard.course_id) ?? ""}
                        {dashboard.section_id
                          ? ` · ${t("hub.section")} ${sectionLabels.get(dashboard.section_id) ?? ""}`
                          : ""}
                      </p>
                      <p className="text-xs text-muted-foreground">
                        {t("hub.groupPrefix", { prefix: dashboard.group_id_prefix || "—" })} ·{" "}
                        {t("hub.deadline", {
                          date: dashboard.deadline_at ? formatDateTime(dashboard.deadline_at) : "—",
                        })}
                      </p>
                    </div>
                    <div className="flex flex-wrap items-center gap-2">
                      <DashboardStatusBadge
                        status={dashboard.status as never}
                        label={t(`statuses.dashboard.${dashboard.status}`)}
                      />
                      <span className="text-xs text-muted-foreground">
                        {t("hub.groupCount", { count: dashboardGroups.length })}
                      </span>
                      <Link
                        href={`/app/projects/${dashboard.id}/groups`}
                        className="inline-flex h-8 items-center rounded-lg border border-input bg-background px-2.5 text-xs font-medium hover:bg-muted"
                      >
                        {t("hub.manage")}
                      </Link>
                    </div>
                  </div>
                </article>
              );
            })}
            {ownedDashboards.length === 0 ? (
              <p className="rounded-xl border border-dashed p-6 text-center text-sm text-muted-foreground">
                {t("hub.emptyStaff")}
              </p>
            ) : null}
          </section>
        </>
      ) : null}

      {showStudent ? (
        <>
          <section className="mt-8 grid gap-3">
            <h2 className="text-lg font-semibold">{t("hub.studentSubtitle")}</h2>
            {studentDashboards.map((dashboard) => {
              const myGroup = myGroupByDashboard.get(dashboard.id);
              const canCreate = dashboard.status === "published" && !myGroup;
              return (
                <article
                  key={dashboard.id}
                  className="rounded-xl border p-4"
                  data-testid={`dashboard-card-${dashboard.id}`}
                >
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="min-w-0">
                      <Link
                        href={`/app/projects/${dashboard.id}`}
                        className="text-base font-semibold underline-offset-4 hover:underline"
                      >
                        {dashboard.title}
                      </Link>
                      <p className="text-xs text-muted-foreground">
                        {courseLabels.get(dashboard.course_id) ?? ""}
                        {dashboard.section_id
                          ? ` · ${t("hub.section")} ${sectionLabels.get(dashboard.section_id) ?? ""}`
                          : ""}
                      </p>
                      <p className="text-xs text-muted-foreground">
                        {t("hub.teamSize", {
                          min: dashboard.min_members,
                          max: dashboard.max_members,
                        })}{" "}
                        ·{" "}
                        {t("hub.deadline", {
                          date: dashboard.deadline_at ? formatDateTime(dashboard.deadline_at) : "—",
                        })}
                      </p>
                    </div>
                    <div className="flex flex-wrap items-center gap-2">
                      <DashboardStatusBadge
                        status={dashboard.status as never}
                        label={t(`statuses.dashboard.${dashboard.status}`)}
                      />
                      {myGroup ? (
                        <>
                          <GroupStatusBadge
                            status={myGroup.status as never}
                            label={t(`statuses.group.${myGroup.status}`)}
                          />
                          <Link
                            href={`/app/projects/${dashboard.id}/my-group`}
                            className="inline-flex h-8 items-center rounded-lg bg-primary px-2.5 text-xs font-medium text-primary-foreground hover:bg-primary/90"
                          >
                            {t("hub.myGroup")}
                          </Link>
                        </>
                      ) : canCreate ? (
                        <span className="text-xs text-muted-foreground">{t("hub.canCreate")}</span>
                      ) : null}
                    </div>
                  </div>
                </article>
              );
            })}
            {studentDashboards.length === 0 ? (
              <p className="rounded-xl border border-dashed p-6 text-center text-sm text-muted-foreground">
                {t("hub.emptyStudent")}
              </p>
            ) : null}
          </section>

          {myGroups.length > 0 ? (
            <section className="mt-8 grid gap-3">
              <h2 className="text-lg font-semibold">{t("hub.myGroups")}</h2>
              {myGroups.map((group) => (
                <StudentGroupCard key={group.id} group={group} t={t} />
              ))}
            </section>
          ) : null}
        </>
      ) : null}
    </main>
  );
}

function Stat({ label, value }: { label: string; value: number }) {
  return (
    <div className="rounded-xl border p-4">
      <dt className="text-xs uppercase tracking-wide text-muted-foreground">{label}</dt>
      <dd className="mt-1 text-2xl font-bold" data-testid="stat-value">
        {value}
      </dd>
    </div>
  );
}

function StudentGroupCard({
  group,
  t,
}: {
  group: GroupRow;
  t: Awaited<ReturnType<typeof getTranslations<"Projects">>>;
}) {
  return (
    <article className="rounded-xl border p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <p className="font-mono text-xs text-muted-foreground">{group.group_id}</p>
          <p className="text-sm font-semibold">{group.project_title || "—"}</p>
        </div>
        <div className="flex items-center gap-2">
          <GroupStatusBadge
            status={group.status as never}
            label={t(`statuses.group.${group.status}`)}
          />
          <Link
            href={`/app/projects/${group.dashboard_id}/my-group`}
            className="inline-flex h-8 items-center rounded-lg border border-input bg-background px-2.5 text-xs font-medium hover:bg-muted"
          >
            {t("hub.myGroup")}
          </Link>
        </div>
      </div>
    </article>
  );
}
