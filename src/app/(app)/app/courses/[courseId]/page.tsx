import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { connection } from "next/server";
import { getTranslations } from "next-intl/server";
import { EmptyState } from "@/components/states/empty-state";
import { createClient } from "@/lib/supabase/server";
import {
  deleteAnnouncementAction,
  deleteAssessmentAction,
  deleteEnrollmentAction,
  deleteSectionAction,
  removeEnrollmentInviteAction,
} from "@/features/academics/actions";
import { compareStudentsByEmail } from "@/lib/student-sort";
import { ConfirmDeleteDialogButton } from "@/components/ui/confirm-delete-dialog";
import { loadCourseAnalytics } from "@/features/academics/analytics";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { AssessmentForm, EnrollmentForm, SectionForm } from "@/features/academics/ui/forms";
import { AnnouncementForm as AnnouncementComposer } from "@/features/academics/ui/announcement-editor";
import { AnnouncementList } from "@/features/academics/ui/announcement-list";
import { EnrollmentImportPanel } from "@/features/academics/ui/enrollment-import-panel";
import { TaAnalytics } from "@/features/academics/ui/ta-analytics";

export const metadata: Metadata = {
  title: "Course Hub",
};

export const instant = false;

type SectionRow = { id: string; section_code: string; capacity: number | null };
type AssessmentRow = {
  id: string;
  title: string;
  assessment_type: string;
  total: number;
  weight: number;
  visibility: string;
  section_id: string | null;
};
type EnrollmentRow = { id: string; section_id: string; profile_id: string; status: string };
type ProfileRow = { id: string; display_name: string; email: string };
type AnnouncementRow = {
  id: string;
  title: string;
  body_html: string;
  section_id: string;
  created_at: string;
};
type PendingInviteRow = {
  id: string;
  email: string;
  roll_input: string | null;
  section_id: string;
};

export default async function CourseDetailPage({
  params,
  searchParams,
}: {
  params: Promise<{ courseId: string }>;
  searchParams: Promise<{ sectionId?: string; tab?: string }>;
}) {
  const { courseId } = await params;
  const { sectionId, tab = "hub" } = await searchParams;

  await connection();
  const t = await getTranslations("Courses");
  const supabase = await createClient();

  const [courseRes, termsRes] = await Promise.all([
    supabase
      .from("courses")
      .select("id, code, title, term_id, owner_profile_id")
      .eq("id", courseId)
      .maybeSingle(),
    supabase.from("terms").select("id, name"),
  ]);

  if (!courseRes.data) {
    notFound();
  }

  const courseRow = courseRes.data as unknown as {
    id: string;
    code: string;
    title: string;
    term_id: string;
    owner_profile_id: string;
  };
  const termName = ((termsRes.data ?? []) as { id: string; name: string }[]).find(
    (term) => term.id === courseRow.term_id,
  )?.name;

  const {
    data: { user },
  } = await supabase.auth.getUser();
  const { data: viewerProfile } = user
    ? await supabase
        .from("profiles")
        .select("id, university_id")
        .eq("auth_user_id", user.id)
        .maybeSingle()
    : { data: null };

  const roles = viewerProfile
    ? await loadViewerRoleInfo(supabase, viewerProfile.id, viewerProfile.university_id)
    : { roleNames: [], canTeach: false, isStudent: false };

  const { data: adminRow } = viewerProfile
    ? await supabase
        .from("platform_admins")
        .select("id")
        .eq("profile_id", viewerProfile.id)
        .is("revoked_at", null)
        .maybeSingle()
    : { data: null };
  const isAdmin = !!adminRow;

  const { data: ownerProfileRow } = await supabase
    .from("profiles")
    .select("id, display_name, email")
    .eq("id", courseRow.owner_profile_id)
    .maybeSingle();
  const ownerProfile = ownerProfileRow as {
    id: string;
    display_name: string | null;
    email: string | null;
  } | null;

  const viewerIsStaff =
    isAdmin ||
    (!!viewerProfile && viewerProfile.id === courseRow.owner_profile_id && roles.canTeach);

  const sectionsRes = await supabase
    .from("sections")
    .select("id, section_code, capacity")
    .eq("course_id", courseId)
    .order("section_code");
  const sections = (sectionsRes.data ?? []) as SectionRow[];

  const [assessmentsRes, enrollmentsRes, profilesRes] = await Promise.all([
    supabase
      .from("assessments")
      .select("id, title, assessment_type, total, weight, visibility, section_id")
      .eq("course_id", courseId)
      .order("created_at"),
    sections.length > 0
      ? supabase
          .from("enrollments")
          .select("id, section_id, profile_id, status")
          .in(
            "section_id",
            sections.map((section) => section.id),
          )
      : Promise.resolve({ data: [] }),
    supabase.from("profiles").select("id, display_name, email"),
  ]);

  const assessments = (assessmentsRes.data ?? []) as AssessmentRow[];
  const enrollments = (enrollmentsRes.data ?? []) as EnrollmentRow[];
  const profiles = new Map(
    ((profilesRes.data ?? []) as ProfileRow[]).map((profile) => [profile.id, profile]),
  );

  const { data: viewerMarks } =
    viewerProfile && assessments.length > 0
      ? await supabase
          .from("marks")
          .select("id")
          .eq("student_id", viewerProfile.id)
          .in(
            "assessment_id",
            assessments.map((assessment) => assessment.id),
          )
          .limit(1)
      : { data: [] as { id: string }[] };
  const viewerHasMarks = (viewerMarks ?? []).length > 0;

  const announcementsRes =
    sections.length > 0
      ? await supabase
          .from("announcements")
          .select("id, title, body_html, section_id, created_at")
          .in(
            "section_id",
            sections.map((section) => section.id),
          )
          .order("created_at", { ascending: false })
      : { data: [] as AnnouncementRow[] };
  const announcements = (announcementsRes.data ?? []) as AnnouncementRow[];
  const visibleAssessments = viewerIsStaff
    ? assessments
    : assessments.filter((assessment) => assessment.visibility === "students");

  const pendingInvitesRes =
    viewerIsStaff && sections.length > 0
      ? await supabase
          .from("enrollment_invites")
          .select("id, email, roll_input, section_id")
          .in(
            "section_id",
            sections.map((section) => section.id),
          )
          .eq("status", "pending")
          .order("created_at")
      : { data: [] as PendingInviteRow[] };
  const pendingInvites = (pendingInvitesRes.data ?? []) as PendingInviteRow[];

  let analytics: Awaited<ReturnType<typeof loadCourseAnalytics>> | null = null;
  if (viewerIsStaff) {
    try {
      analytics = await loadCourseAnalytics(supabase, courseId);
    } catch {
      analytics = null;
    }
  }

  const selectedSection = sections.find((s) => s.id === sectionId);

  // ---------------------------------------------------------------------------
  // Delete-confirmation counts (staff only). The delete RPCs re-check
  // permission server-side; these summaries just make the dialog copy exact.
  // ---------------------------------------------------------------------------
  const assessmentDeleteSummaries = new Map<string, string>();
  const sectionDeleteSummaries = new Map<string, string>();
  if (viewerIsStaff) {
    const assessmentIds = assessments.map((assessment) => assessment.id);
    const overviewSectionIds = sections.map((section) => section.id);
    const [marksRes, periodsRes] = await Promise.all([
      assessmentIds.length > 0
        ? supabase.from("marks").select("assessment_id, score").in("assessment_id", assessmentIds)
        : Promise.resolve({ data: [] as { assessment_id: string; score: number | null }[] }),
      overviewSectionIds.length > 0
        ? supabase
            .from("evaluation_periods")
            .select("id, section_id")
            .in("section_id", overviewSectionIds)
        : Promise.resolve({ data: [] as { id: string; section_id: string }[] }),
    ]);
    const periodRows = (periodsRes.data ?? []) as { id: string; section_id: string }[];
    const periodIds = periodRows.map((row) => row.id);
    const [slotsRes, bookingsRes] = await Promise.all([
      periodIds.length > 0
        ? supabase.from("slots").select("id, period_id").in("period_id", periodIds)
        : Promise.resolve({ data: [] as { id: string; period_id: string }[] }),
      periodIds.length > 0
        ? supabase.from("bookings").select("id, period_id").in("period_id", periodIds)
        : Promise.resolve({ data: [] as { id: string; period_id: string }[] }),
    ]);
    const slotRows = (slotsRes.data ?? []) as { id: string; period_id: string }[];
    const bookingRows = (bookingsRes.data ?? []) as { id: string; period_id: string }[];

    const marksByAssessment = new Map<string, { total: number; released: number }>();
    for (const row of (marksRes.data ?? []) as { assessment_id: string; score: number | null }[]) {
      const entry = marksByAssessment.get(row.assessment_id) ?? { total: 0, released: 0 };
      entry.total += 1;
      const assessment = assessments.find((a) => a.id === row.assessment_id);
      if (row.score != null && assessment?.visibility === "students") entry.released += 1;
      marksByAssessment.set(row.assessment_id, entry);
    }
    for (const assessment of assessments) {
      const entry = marksByAssessment.get(assessment.id);
      if (!entry) continue;
      assessmentDeleteSummaries.set(
        assessment.id,
        t("confirm.assessmentCounts", { marks: entry.total, releasedMarks: entry.released }),
      );
    }

    const sectionPeriodIds = new Map<string, string[]>();
    for (const row of periodRows) {
      sectionPeriodIds.set(row.section_id, [
        ...(sectionPeriodIds.get(row.section_id) ?? []),
        row.id,
      ]);
    }
    const periodsBySection = new Map<string, number>();
    for (const [id] of sectionPeriodIds) periodsBySection.set(id, sectionPeriodIds.get(id)!.length);
    const slotsByPeriod = new Map<string, number>();
    for (const slot of slotRows)
      slotsByPeriod.set(slot.period_id, (slotsByPeriod.get(slot.period_id) ?? 0) + 1);
    const bookingsByPeriod = new Map<string, number>();
    for (const booking of bookingRows) {
      bookingsByPeriod.set(booking.period_id, (bookingsByPeriod.get(booking.period_id) ?? 0) + 1);
    }
    const slotsBySection = new Map<string, number>();
    const bookingsBySection = new Map<string, number>();
    for (const [section, ids] of sectionPeriodIds) {
      slotsBySection.set(
        section,
        ids.reduce((sum, id) => sum + (slotsByPeriod.get(id) ?? 0), 0),
      );
      bookingsBySection.set(
        section,
        ids.reduce((sum, id) => sum + (bookingsByPeriod.get(id) ?? 0), 0),
      );
    }
    for (const section of sections) {
      const assessmentCount = assessments.filter(
        (assessment) => assessment.section_id === section.id,
      ).length;
      sectionDeleteSummaries.set(
        section.id,
        t("confirm.sectionCounts", {
          enrollments: enrollments.filter((enrollment) => enrollment.section_id === section.id)
            .length,
          assessments: assessmentCount,
          periods: periodsBySection.get(section.id) ?? 0,
          slots: slotsBySection.get(section.id) ?? 0,
          bookings: bookingsBySection.get(section.id) ?? 0,
        }),
      );
    }
  }

  const staffPanel = (
    <div className="rounded-xl border bg-card p-4 text-sm" data-testid="course-staff-panel">
      <h2 className="font-semibold">{t("staffPanel.title")}</h2>
      <p className="text-xs text-muted-foreground">{t("staffPanel.readOnlyHint")}</p>
      <div className="mt-2 grid gap-1">
        <p>
          <span className="font-medium">{t("staffPanel.ownerLabel")}:</span>{" "}
          {ownerProfile?.display_name || ownerProfile?.email || t("staffPanel.noOwner")}
          {viewerIsStaff && ownerProfile?.email ? ` (${ownerProfile.email})` : ""}
        </p>
        <p>
          <span className="font-medium">{t("staffPanel.sectionsLabel")}:</span>{" "}
          {sections.length > 0
            ? sections.map((section) => section.section_code).join(", ")
            : t("empty.sectionsTitle")}
        </p>
      </div>
    </div>
  );

  // STEP 2: SECTION SELECTION VIEW (if no sectionId selected)
  if (!sectionId || !selectedSection) {
    return (
      <div className="flex flex-col gap-8 max-w-3xl mx-auto py-4">
        <div className="grid gap-1">
          <Link
            href="/app/courses"
            className="text-sm text-muted-foreground hover:underline"
            data-testid="back-to-courses"
          >
            ← {t("backToList")}
          </Link>
          <h1 className="text-3xl font-bold tracking-tight" data-testid="course-title">
            {courseRow.code} — {courseRow.title}
          </h1>
          <p className="text-sm text-muted-foreground" data-testid="course-meta">
            {courseRow.code} {termName ? `· ${termName}` : ""}
          </p>
        </div>

        {staffPanel}

        <div className="rounded-xl border bg-card p-6 shadow-sm">
          <h2 className="text-lg font-semibold mb-2">Select Section</h2>
          <p className="text-sm text-muted-foreground mb-6">
            Choose a section to manage course announcements, assessments, enrollments, and
            analytics.
          </p>

          {sections.length === 0 ? (
            <div className="space-y-4">
              <EmptyState title={t("empty.sectionsTitle")} description={t("empty.sectionsBody")} />
              {viewerIsStaff ? <SectionForm courseId={courseId} /> : null}
            </div>
          ) : (
            <div className="grid gap-3 sm:grid-cols-2">
              {sections.map((section) => (
                <div
                  key={section.id}
                  className="flex items-center justify-between gap-2 rounded-xl border bg-background p-4"
                >
                  <Link
                    href={`/app/courses/${courseId}?sectionId=${section.id}`}
                    className="flex-1 transition-all hover:border-primary hover:bg-accent/50 focus-visible:outline-2 focus-visible:outline-ring"
                    data-testid="section-item"
                  >
                    <div>
                      <span className="font-semibold text-base">{section.section_code}</span>
                      <p className="text-xs text-muted-foreground mt-0.5">
                        {section.capacity != null
                          ? t("capacityLabel", { count: section.capacity })
                          : t("capacityUnlimited")}
                      </p>
                    </div>
                    <span className="text-primary font-medium text-sm">Select →</span>
                  </Link>
                  {viewerIsStaff ? (
                    <ConfirmDeleteDialogButton
                      label={t("actions.deleteSection")}
                      confirmMessage={t("confirm.deleteSection", {
                        code: section.section_code,
                        counts: sectionDeleteSummaries.get(section.id) ?? "",
                      })}
                      requireTyping={section.section_code}
                      hiddenFields={{ sectionId: section.id, courseId, force: "true" }}
                      action={deleteSectionAction}
                      testId={`delete-section-${section.id.slice(0, 8)}`}
                      buttonClass="inline-flex h-8 items-center rounded-lg border border-destructive/40 bg-background px-2.5 text-xs font-medium text-destructive transition-colors hover:bg-destructive/10 focus-visible:outline-2 focus-visible:outline-ring focus-visible:outline-offset-2"
                    />
                  ) : null}
                </div>
              ))}
            </div>
          )}

          {viewerIsStaff && sections.length > 0 ? (
            <div className="mt-8 pt-6 border-t">
              <h3 className="text-sm font-semibold mb-3">Add Another Section</h3>
              <SectionForm courseId={courseId} />
            </div>
          ) : null}
        </div>
      </div>
    );
  }

  // Data scoped to the selected section: the hub opens per section, so every
  // feature view must show only what belongs to that section. Assessments
  // without a section (legacy/all-section) stay visible, labelled separately,
  // so previously created work never disappears from the TA's view.
  const sectionAssessments = visibleAssessments.filter(
    (assessment) => assessment.section_id === sectionId,
  );
  const allSectionAssessments = visibleAssessments.filter(
    (assessment) => assessment.section_id === null,
  );
  const scopedAnnouncements = announcements.filter(
    (announcement) => announcement.section_id === sectionId,
  );
  const scopedEnrollments = enrollments.filter((enrollment) => enrollment.section_id === sectionId);
  const scopedInvites = pendingInvites.filter((invite) => invite.section_id === sectionId);
  // Within a section context every form targets that section: collapse the
  // options to the single selected section and default the selects to it.
  const selectedSectionOptions = [{ id: selectedSection.id, label: selectedSection.section_code }];

  // STEP 4: SPECIFIC FEATURE VIEW OR STEP 3: FEATURE HUB
  return (
    <div className="flex flex-col gap-8">
      {/* Header with Course & Selected Section */}
      <div className="flex flex-wrap items-start justify-between gap-4 border-b pb-6">
        <div className="grid gap-1">
          <div className="flex items-center gap-2">
            <Link
              href={`/app/courses/${courseId}`}
              className="text-sm text-muted-foreground hover:underline"
            >
              ← Change Section
            </Link>
            <span className="text-muted-foreground">•</span>
            <span className="inline-flex items-center rounded-md bg-primary/10 px-2.5 py-0.5 text-xs font-semibold text-primary">
              Section: {selectedSection.section_code}
            </span>
          </div>
          <h1 className="text-2xl font-semibold tracking-tight" data-testid="course-title">
            {courseRow.code} — {courseRow.title}
          </h1>
          <p className="text-sm text-muted-foreground" data-testid="course-meta">
            {courseRow.code} {termName ? `· ${termName}` : ""}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          {viewerHasMarks ? (
            <Link
              href={`/app/courses/${courseId}/marksheet`}
              className="inline-flex h-9 items-center rounded-lg bg-primary px-4 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90 focus-visible:outline-2 focus-visible:outline-ring"
              data-testid="marksheet-link"
            >
              {t("viewMarksheet")}
            </Link>
          ) : null}
        </div>
      </div>

      {staffPanel}

      {/* Breadcrumb back to Hub if inside a specific feature */}
      {tab !== "hub" ? (
        <div>
          <Link
            href={`/app/courses/${courseId}?sectionId=${sectionId}`}
            className="inline-flex items-center text-sm font-medium text-primary hover:underline"
            data-testid="hub-back"
          >
            ← Back to Course Options Hub
          </Link>
        </div>
      ) : null}

      {/* STEP 3: FEATURE HUB (Grid of options) */}
      {tab === "hub" ? (
        <div className="grid gap-6">
          <div className="grid gap-1">
            <h2 className="text-xl font-semibold">Course Management Options</h2>
            <p className="text-sm text-muted-foreground">
              Select an option below to open its dedicated view for section{" "}
              {selectedSection.section_code}.
            </p>
          </div>

          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <Link
              href={`/app/courses/${courseId}?sectionId=${sectionId}&tab=announcements`}
              className="group flex flex-col justify-between rounded-xl border bg-card p-6 shadow-sm transition-all hover:border-primary hover:shadow-md"
              data-testid="hub-announcements"
            >
              <div>
                <span className="text-2xl">📢</span>
                <h3 className="font-semibold text-lg mt-3 group-hover:text-primary transition-colors">
                  Announcements
                </h3>
                <p className="text-xs text-muted-foreground mt-1">
                  Post and manage announcements for students in this section.
                </p>
              </div>
              <span className="text-xs font-medium text-primary mt-4 inline-block">
                Open View →
              </span>
            </Link>

            <Link
              href={`/app/courses/${courseId}?sectionId=${sectionId}&tab=assessments`}
              className="group flex flex-col justify-between rounded-xl border bg-card p-6 shadow-sm transition-all hover:border-primary hover:shadow-md"
              data-testid="hub-assessments"
            >
              <div>
                <span className="text-2xl">📝</span>
                <h3 className="font-semibold text-lg mt-3 group-hover:text-primary transition-colors">
                  Assessments & Marks
                </h3>
                <p className="text-xs text-muted-foreground mt-1">
                  Create quizzes, assignments, exams, and enter student marks.
                </p>
              </div>
              <span className="text-xs font-medium text-primary mt-4 inline-block">
                Open View →
              </span>
            </Link>

            <Link
              href={`/app/courses/${courseId}?sectionId=${sectionId}&tab=students`}
              className="group flex flex-col justify-between rounded-xl border bg-card p-6 shadow-sm transition-all hover:border-primary hover:shadow-md"
              data-testid="hub-students"
            >
              <div>
                <span className="text-2xl">👥</span>
                <h3 className="font-semibold text-lg mt-3 group-hover:text-primary transition-colors">
                  Students & Enrollments
                </h3>
                <p className="text-xs text-muted-foreground mt-1">
                  Enroll students, import CSV rosters, and manage invites.
                </p>
              </div>
              <span className="text-xs font-medium text-primary mt-4 inline-block">
                Open View →
              </span>
            </Link>

            <Link
              href={`/app/courses/${courseId}?sectionId=${sectionId}&tab=analytics`}
              className="group flex flex-col justify-between rounded-xl border bg-card p-6 shadow-sm transition-all hover:border-primary hover:shadow-md"
              data-testid="hub-analytics"
            >
              <div>
                <span className="text-2xl">📊</span>
                <h3 className="font-semibold text-lg mt-3 group-hover:text-primary transition-colors">
                  Analytics & Reports
                </h3>
                <p className="text-xs text-muted-foreground mt-1">
                  View performance analytics, grade distributions, and statistics.
                </p>
              </div>
              <span className="text-xs font-medium text-primary mt-4 inline-block">
                Open View →
              </span>
            </Link>
          </div>
        </div>
      ) : null}

      {/* STEP 4: FOCUSED FEATURE VIEWS */}

      {/* 1. ANNOUNCEMENTS VIEW */}
      {tab === "announcements" ? (
        <div className="grid gap-6 max-w-3xl">
          <div className="grid gap-1">
            <h2 className="text-xl font-semibold">Announcements</h2>
            <p className="text-sm text-muted-foreground">
              Manage course communications for section {selectedSection.section_code}.
            </p>
          </div>

          {scopedAnnouncements.length === 0 ? (
            <EmptyState
              title={t("empty.announcementsTitle")}
              description={t("empty.announcementsBody")}
            />
          ) : (
            <AnnouncementList
              announcements={scopedAnnouncements.map((announcement) => ({
                id: announcement.id,
                title: announcement.title,
                bodyHtml: announcement.body_html,
                createdAt: announcement.created_at,
              }))}
              renderActions={
                viewerIsStaff
                  ? (announcement) => (
                      <ConfirmDeleteDialogButton
                        label={t("actions.deleteAnnouncement")}
                        confirmMessage={t("confirm.deleteAnnouncement", {
                          title: announcement.title,
                        })}
                        hiddenFields={{ announcementId: announcement.id, courseId }}
                        action={deleteAnnouncementAction}
                        testId="delete-announcement"
                      />
                    )
                  : undefined
              }
            />
          )}

          {viewerIsStaff && selectedSectionOptions.length > 0 ? (
            <div className="mt-4 pt-6 border-t">
              <h3 className="text-sm font-semibold mb-3">Post New Announcement</h3>
              <AnnouncementComposer
                sections={selectedSectionOptions}
                defaultSectionId={selectedSection.id}
              />
            </div>
          ) : null}
        </div>
      ) : null}

      {/* 2. ASSESSMENTS & MARKS VIEW */}
      {tab === "assessments" ? (
        <div className="grid gap-6 max-w-3xl">
          <div className="grid gap-1">
            <h2 className="text-xl font-semibold">Assessments & Marks</h2>
            <p className="text-sm text-muted-foreground">
              Create and manage quizzes, exams, and grade entries.
            </p>
          </div>

          {sectionAssessments.length === 0 && allSectionAssessments.length === 0 ? (
            <EmptyState
              title={t("empty.assessmentsTitle")}
              description={t("empty.assessmentsBody")}
            />
          ) : (
            <div className="grid gap-6">
              {sectionAssessments.length > 0 ? (
                <ul className="grid gap-2" data-testid="assessments-list">
                  {sectionAssessments.map((assessment) => (
                    <li
                      key={assessment.id}
                      className="flex flex-wrap items-center justify-between gap-2 rounded-lg border bg-card px-4 py-3"
                      data-testid="assessment-item"
                    >
                      <span className="grid gap-0.5">
                        <span className="font-medium">{assessment.title}</span>
                        <span
                          className="text-sm text-muted-foreground"
                          data-testid="assessment-meta"
                        >
                          {t(`assessmentTypes.${assessment.assessment_type}`)} · {assessment.total}{" "}
                          · {assessment.weight}%
                        </span>
                      </span>
                      {viewerIsStaff ? (
                        <span className="flex flex-wrap items-center gap-2">
                          <Link
                            href={`/app/marks/${assessment.id}`}
                            className="inline-flex h-9 shrink-0 items-center rounded-lg border border-input bg-background px-3 text-sm font-medium transition-colors hover:bg-accent focus-visible:outline-2 focus-visible:outline-ring"
                            data-testid="marks-link"
                          >
                            {t("enterMarks")}
                          </Link>
                          <ConfirmDeleteDialogButton
                            label={t("actions.deleteAssessment")}
                            confirmMessage={t("confirm.deleteAssessment", {
                              title: assessment.title,
                              counts: assessmentDeleteSummaries.get(assessment.id) ?? "",
                            })}
                            requireTyping={
                              (assessmentDeleteSummaries.get(assessment.id) ?? "").length > 0
                                ? assessment.title
                                : undefined
                            }
                            hiddenFields={{
                              assessmentId: assessment.id,
                              courseId,
                              force: "true",
                            }}
                            action={deleteAssessmentAction}
                            testId="delete-assessment"
                          />
                        </span>
                      ) : null}
                    </li>
                  ))}
                </ul>
              ) : null}
              {allSectionAssessments.length > 0 ? (
                <div className="grid gap-2">
                  <h3 className="text-base font-semibold">Shared with all sections</h3>
                  <p className="text-sm text-muted-foreground">
                    These assessments were created without a section and apply to every section of
                    the Course.
                  </p>
                  <ul className="grid gap-2">
                    {allSectionAssessments.map((assessment) => (
                      <li
                        key={assessment.id}
                        className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-dashed bg-card px-4 py-3"
                        data-testid="assessment-item"
                      >
                        <span className="grid gap-0.5">
                          <span className="font-medium">{assessment.title}</span>
                          <span
                            className="text-sm text-muted-foreground"
                            data-testid="assessment-meta"
                          >
                            {t(`assessmentTypes.${assessment.assessment_type}`)} ·{" "}
                            {assessment.total} · {assessment.weight}%
                          </span>
                        </span>
                        {viewerIsStaff ? (
                          <span className="flex flex-wrap items-center gap-2">
                            <Link
                              href={`/app/marks/${assessment.id}`}
                              className="inline-flex h-9 shrink-0 items-center rounded-lg border border-input bg-background px-3 text-sm font-medium transition-colors hover:bg-accent focus-visible:outline-2 focus-visible:outline-ring"
                              data-testid="marks-link"
                            >
                              {t("enterMarks")}
                            </Link>
                            <ConfirmDeleteDialogButton
                              label={t("actions.deleteAssessment")}
                              confirmMessage={t("confirm.deleteAssessment", {
                                title: assessment.title,
                                counts: assessmentDeleteSummaries.get(assessment.id) ?? "",
                              })}
                              requireTyping={
                                (assessmentDeleteSummaries.get(assessment.id) ?? "").length > 0
                                  ? assessment.title
                                  : undefined
                              }
                              hiddenFields={{
                                assessmentId: assessment.id,
                                courseId,
                                force: "true",
                              }}
                              action={deleteAssessmentAction}
                              testId="delete-assessment"
                            />
                          </span>
                        ) : null}
                      </li>
                    ))}
                  </ul>
                </div>
              ) : null}
            </div>
          )}

          {viewerIsStaff ? (
            <div className="mt-4 pt-6 border-t">
              <h3 className="text-sm font-semibold mb-3">Create Assessment</h3>
              <AssessmentForm
                courseId={courseId}
                sections={selectedSectionOptions}
                defaultSectionId={selectedSection.id}
              />
            </div>
          ) : null}
        </div>
      ) : null}

      {/* 3. STUDENTS & ENROLLMENTS VIEW */}
      {tab === "students" ? (
        <div className="grid gap-6 max-w-3xl">
          <div className="grid gap-1">
            <h2 className="text-xl font-semibold">Students & Enrollments</h2>
            <p className="text-sm text-muted-foreground">
              Manage student rosters and section enrollments.
            </p>
          </div>

          {scopedEnrollments.length === 0 ? (
            <EmptyState title={t("empty.studentsTitle")} description={t("empty.studentsBody")} />
          ) : !viewerIsStaff ? (
            // Privacy rule (T-A): non-staff viewers get counts, never names or emails.
            <p className="text-sm text-muted-foreground" data-testid="enrollments-count">
              {t("studentsCountOnly", { count: scopedEnrollments.length })}
            </p>
          ) : (
            <ul className="grid gap-2" data-testid="enrollments-list">
              {[...scopedEnrollments]
                .sort((a, b) =>
                  compareStudentsByEmail(
                    {
                      email: profiles.get(a.profile_id)?.email ?? "",
                      displayName: profiles.get(a.profile_id)?.display_name ?? "",
                    },
                    {
                      email: profiles.get(b.profile_id)?.email ?? "",
                      displayName: profiles.get(b.profile_id)?.display_name ?? "",
                    },
                  ),
                )
                .map((enrollment) => {
                  const profile = profiles.get(enrollment.profile_id);
                  return (
                    <li
                      key={enrollment.id}
                      className="flex flex-wrap items-center justify-between gap-2 rounded-lg border bg-card px-4 py-3"
                      data-testid="enrollment-item"
                    >
                      <span className="grid gap-0.5">
                        <span className="font-medium">
                          {profile?.display_name ?? t("unknownStudent")}
                        </span>
                        <span className="text-sm text-muted-foreground">{profile?.email}</span>
                      </span>
                      <span className="text-sm text-muted-foreground">{enrollment.status}</span>
                      <ConfirmDeleteDialogButton
                        label={t("actions.removeStudent")}
                        confirmMessage={t("confirm.removeStudent", {
                          name: profile?.display_name ?? t("unknownStudent"),
                          section: selectedSection.section_code,
                        })}
                        hiddenFields={{ enrollmentId: enrollment.id, courseId }}
                        action={deleteEnrollmentAction}
                        testId="delete-enrollment"
                      />
                    </li>
                  );
                })}
            </ul>
          )}

          {viewerIsStaff && scopedInvites.length > 0 ? (
            <div className="grid gap-2">
              <h3 className="text-base font-semibold">{t("enrollImport.pendingTitle")}</h3>
              <p className="text-sm text-muted-foreground">{t("enrollImport.pendingHintList")}</p>
              <ul className="grid gap-2" data-testid="pending-invites-list">
                {scopedInvites.map((invite) => (
                  <li
                    key={invite.id}
                    className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-dashed bg-card px-4 py-3"
                    data-testid="pending-invite-item"
                  >
                    <span className="grid gap-0.5">
                      <span className="font-medium">{invite.roll_input ?? invite.email}</span>
                      <span className="text-sm text-muted-foreground">{invite.email}</span>
                    </span>
                    <form action={removeEnrollmentInviteAction}>
                      <input type="hidden" name="inviteId" value={invite.id} />
                      <input type="hidden" name="courseId" value={courseId} />
                      <button
                        type="submit"
                        className="inline-flex h-9 items-center rounded-lg border border-input bg-background px-3 text-sm font-medium transition-colors hover:bg-accent focus-visible:outline-2 focus-visible:outline-ring"
                        data-testid="pending-invite-remove"
                      >
                        {t("enrollImport.remove")}
                      </button>
                    </form>
                  </li>
                ))}
              </ul>
            </div>
          ) : null}

          {viewerIsStaff && selectedSectionOptions.length > 0 ? (
            <div className="mt-4 pt-6 border-t">
              <h3 className="text-sm font-semibold mb-3">CSV Roster Import</h3>
              <EnrollmentImportPanel sections={selectedSectionOptions} />
            </div>
          ) : null}

          {viewerIsStaff ? (
            <div className="mt-4 pt-6 border-t">
              <h3 className="text-sm font-semibold mb-3">Enroll Single Student</h3>
              {selectedSectionOptions.length > 0 ? (
                <EnrollmentForm
                  sections={selectedSectionOptions}
                  defaultSectionId={selectedSection.id}
                />
              ) : (
                <p className="text-sm text-muted-foreground">{t("enrollmentNeedsSection")}</p>
              )}
            </div>
          ) : null}
        </div>
      ) : null}

      {/* 4. ANALYTICS & REPORTS VIEW */}
      {tab === "analytics" ? (
        <div className="grid gap-6 max-w-4xl">
          <div className="grid gap-1">
            <h2 className="text-xl font-semibold">Analytics & Reports</h2>
            <p className="text-sm text-muted-foreground">
              Course performance metrics and distribution statistics.
            </p>
          </div>

          {viewerIsStaff && analytics ? (
            <TaAnalytics analytics={analytics} />
          ) : (
            <EmptyState
              title="No analytics available"
              description="Analytics require staff permissions and populated student marks."
            />
          )}
        </div>
      ) : null}
    </div>
  );
}
