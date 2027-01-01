"use client";

import { useActionState } from "react";
import { useTranslations } from "next-intl";
import { formatDateTime } from "@/lib/time-format";
import { setMembershipStatusAction } from "../actions";
import type { ActionResult } from "../contracts";
import type { MembershipRow, MembershipStatus } from "../data";

const primaryButtonClass =
  "inline-flex h-9 items-center rounded-lg bg-green-600 px-3 text-sm font-medium text-white transition-colors hover:bg-green-700 focus-visible:outline-2 focus-visible:outline-ring disabled:opacity-50";
const dangerButtonClass =
  "inline-flex h-9 items-center rounded-lg border border-destructive/40 bg-background px-3 text-sm font-medium text-destructive transition-colors hover:bg-destructive/10 focus-visible:outline-2 focus-visible:outline-ring disabled:opacity-50";

const statusBadgeClass: Record<MembershipStatus, string> = {
  pending: "bg-yellow-100 text-yellow-800",
  active: "bg-green-100 text-green-800",
  suspended: "bg-red-100 text-red-800",
};

function MembershipActionForm({
  membershipId,
  status,
  label,
  testId,
  tone = "primary",
}: {
  membershipId: string;
  status: "active" | "suspended";
  label: string;
  testId: string;
  tone?: "primary" | "danger";
}) {
  const t = useTranslations("AdminMemberships");
  const [state, formAction, pending] = useActionState<ActionResult | null, FormData>(
    async (_prev, formData) => setMembershipStatusAction(formData),
    null,
  );

  return (
    <form action={formAction} className="flex flex-col items-end gap-1">
      <input type="hidden" name="membershipId" value={membershipId} />
      <input type="hidden" name="status" value={status} />
      <button
        type="submit"
        disabled={pending}
        className={tone === "danger" ? dangerButtonClass : primaryButtonClass}
        data-testid={testId}
      >
        {pending ? t("actions.saving") : label}
      </button>
      {state && !state.ok && (
        <p role="alert" data-testid={`${testId}-error`} className="text-xs text-destructive">
          {t(`errors.${state.error}`)}
        </p>
      )}
      {state?.ok && (
        <p role="status" data-testid={`${testId}-success`} className="text-xs text-green-600">
          {t("saved")}
        </p>
      )}
    </form>
  );
}

export function MembershipsAdminView({
  data,
  currentProfileId,
}: {
  data: MembershipRow[];
  currentProfileId: string;
}) {
  const t = useTranslations("AdminMemberships");

  return (
    <div className="space-y-6" data-testid="memberships-admin-view">
      {data.length === 0 ? (
        <p className="rounded-lg border bg-card p-6 text-sm text-muted-foreground">{t("empty")}</p>
      ) : (
        <div className="space-y-2">
          {data.map((member) => {
            const isSelf = member.profileId === currentProfileId;
            return (
              <div
                key={member.membershipId}
                className="flex flex-wrap items-center justify-between gap-4 rounded-lg border bg-card p-4 transition-colors hover:bg-muted/50"
              >
                <div className="min-w-0 flex-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h3 className="truncate font-medium">{member.email}</h3>
                    <span
                      className={`inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium ${statusBadgeClass[member.status]}`}
                      data-testid={`membership-status-${member.status}`}
                    >
                      {t(`status.${member.status}`)}
                    </span>
                    {isSelf && (
                      <span className="inline-flex items-center rounded-full bg-muted px-2 py-0.5 text-xs font-medium text-muted-foreground">
                        {t("you")}
                      </span>
                    )}
                  </div>
                  {member.displayName && member.displayName !== member.email && (
                    <p className="text-sm text-muted-foreground">{member.displayName}</p>
                  )}
                  <p className="mt-1 text-sm text-muted-foreground">
                    {t("rolesLabel")}:{" "}
                    {member.roles.length > 0 ? (
                      <span className="font-medium text-foreground">{member.roles.join(", ")}</span>
                    ) : (
                      <span>{t("noRoles")}</span>
                    )}
                  </p>
                  <p className="mt-1 text-xs text-muted-foreground">
                    {t("joinedAt")}: {formatDateTime(member.createdAt)}
                  </p>
                </div>
                <div className="flex shrink-0 items-center gap-2">
                  {member.status === "pending" && (
                    <MembershipActionForm
                      membershipId={member.membershipId}
                      status="active"
                      label={t("actions.approve")}
                      testId="approve-member-button"
                    />
                  )}
                  {member.status === "suspended" && (
                    <MembershipActionForm
                      membershipId={member.membershipId}
                      status="active"
                      label={t("actions.reactivate")}
                      testId="reactivate-member-button"
                    />
                  )}
                  {member.status === "active" && !isSelf && (
                    <MembershipActionForm
                      membershipId={member.membershipId}
                      status="suspended"
                      label={t("actions.suspend")}
                      testId="suspend-member-button"
                      tone="danger"
                    />
                  )}
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
