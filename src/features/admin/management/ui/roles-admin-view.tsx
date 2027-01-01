"use client";

import { useActionState } from "react";
import { useTranslations } from "next-intl";
import { formatDateTime } from "@/lib/time-format";
import { assignRoleAction, revokeRoleAction } from "../actions";
import { ROLE_NAMES, type ActionResult, type RoleName } from "../contracts";
import type { RoleAssignmentRow, RolesAdminData, RolesAdminProfile, RolesAdminRole } from "../data";

const primaryButtonClass =
  "inline-flex h-9 items-center rounded-lg bg-primary px-3 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90 focus-visible:outline-2 focus-visible:outline-ring disabled:opacity-50";
const dangerButtonClass =
  "inline-flex h-9 items-center rounded-lg border border-destructive/40 bg-background px-3 text-sm font-medium text-destructive transition-colors hover:bg-destructive/10 focus-visible:outline-2 focus-visible:outline-ring disabled:opacity-50";
const selectClass =
  "h-9 w-full rounded-lg border border-input bg-background px-3 text-sm focus-visible:outline-2 focus-visible:outline-ring disabled:opacity-50";

function isAllowedRole(roleName: string): roleName is RoleName {
  return (ROLE_NAMES as readonly string[]).includes(roleName);
}

function AssignRoleForm({
  profiles,
  roles,
}: {
  profiles: RolesAdminProfile[];
  roles: RolesAdminRole[];
}) {
  const t = useTranslations("AdminRoles");
  const [state, formAction, pending] = useActionState<ActionResult | null, FormData>(
    async (_prev, formData) => assignRoleAction(formData),
    null,
  );
  const disabled = pending || profiles.length === 0 || roles.length === 0;

  return (
    <form action={formAction} className="space-y-4" data-testid="assign-role-form">
      <div className="grid gap-3 sm:grid-cols-2">
        <label className="grid gap-1 text-sm">
          <span className="font-medium">{t("profileLabel")}</span>
          <select
            name="profileId"
            required
            defaultValue=""
            disabled={profiles.length === 0}
            className={selectClass}
          >
            <option value="" disabled>
              {t("selectProfile")}
            </option>
            {profiles.map((profile) => (
              <option key={profile.id} value={profile.id}>
                {profile.displayName ? `${profile.displayName} — ${profile.email}` : profile.email}
              </option>
            ))}
          </select>
        </label>
        <label className="grid gap-1 text-sm">
          <span className="font-medium">{t("roleLabel")}</span>
          <select
            name="roleName"
            required
            defaultValue=""
            disabled={roles.length === 0}
            className={selectClass}
          >
            <option value="" disabled>
              {t("selectRole")}
            </option>
            {roles.map((role) => (
              <option key={role.id} value={role.name}>
                {t(`roleOptions.${role.name}`)}
              </option>
            ))}
          </select>
        </label>
      </div>
      <div className="flex flex-wrap items-center gap-3">
        <button
          type="submit"
          disabled={disabled}
          className={primaryButtonClass}
          data-testid="assign-role-submit"
        >
          {pending ? t("actions.saving") : t("actions.assign")}
        </button>
        {state && !state.ok && (
          <p role="alert" data-testid="assign-role-error" className="text-sm text-destructive">
            {t(`errors.${state.error}`)}
          </p>
        )}
        {state?.ok && (
          <p role="status" data-testid="assign-role-success" className="text-sm text-green-600">
            {t("saved")}
          </p>
        )}
      </div>
    </form>
  );
}

function AssignmentActionForm({
  action,
  fields,
  label,
  pendingLabel,
  testId,
  tone = "danger",
}: {
  action: (formData: FormData) => Promise<ActionResult>;
  fields: Record<string, string>;
  label: string;
  pendingLabel: string;
  testId: string;
  tone?: "primary" | "danger";
}) {
  const t = useTranslations("AdminRoles");
  const [state, formAction, pending] = useActionState<ActionResult | null, FormData>(
    async (_prev, formData) => action(formData),
    null,
  );

  return (
    <form action={formAction} className="flex flex-col items-end gap-1">
      {Object.entries(fields).map(([name, value]) => (
        <input key={name} type="hidden" name={name} value={value} />
      ))}
      <button
        type="submit"
        disabled={pending}
        className={tone === "primary" ? primaryButtonClass : dangerButtonClass}
        data-testid={testId}
      >
        {pending ? pendingLabel : label}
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

export function RolesAdminView({ data }: { data: RolesAdminData }) {
  const t = useTranslations("AdminRoles");

  return (
    <div className="space-y-6" data-testid="roles-admin-view">
      <section className="rounded-lg border bg-card p-6 shadow-sm">
        <h2 className="text-lg font-semibold">{t("assignTitle")}</h2>
        <p className="mt-1 text-sm text-muted-foreground">{t("assignHint")}</p>
        <div className="mt-4">
          <AssignRoleForm profiles={data.profiles} roles={data.roles} />
        </div>
      </section>

      <section className="rounded-lg border bg-card p-6 shadow-sm">
        <h2 className="text-lg font-semibold">{t("listTitle")}</h2>
        {data.assignments.length === 0 ? (
          <p className="mt-4 text-sm text-muted-foreground">{t("empty")}</p>
        ) : (
          <div className="mt-4 space-y-2">
            {data.assignments.map((assignment) => (
              <AssignmentRow key={assignment.id} assignment={assignment} />
            ))}
          </div>
        )}
      </section>
    </div>
  );
}

function AssignmentRow({ assignment }: { assignment: RoleAssignmentRow }) {
  const t = useTranslations("AdminRoles");
  const active = assignment.revokedAt === null;
  const canReassign = !active && isAllowedRole(assignment.roleName);

  return (
    <div className="flex flex-wrap items-center justify-between gap-4 rounded-lg border p-4 transition-colors hover:bg-muted/50">
      <div className="min-w-0 flex-1">
        <div className="flex flex-wrap items-center gap-2">
          <h3 className="truncate font-medium">{assignment.email}</h3>
          <span className="inline-flex items-center rounded-full bg-blue-100 px-2 py-0.5 text-xs font-medium text-blue-800">
            {isAllowedRole(assignment.roleName)
              ? t(`roleOptions.${assignment.roleName}`)
              : assignment.roleName}
          </span>
          <span
            className={`inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium ${
              active ? "bg-green-100 text-green-800" : "bg-muted text-muted-foreground"
            }`}
          >
            {active ? t("active") : t("revoked")}
          </span>
        </div>
        {assignment.displayName && assignment.displayName !== assignment.email && (
          <p className="text-sm text-muted-foreground">{assignment.displayName}</p>
        )}
        <p className="mt-1 text-xs text-muted-foreground">
          {t("assignedAt")}: {formatDateTime(assignment.createdAt)}
        </p>
        {assignment.revokedAt && (
          <p className="mt-1 text-xs text-destructive">
            {t("revokedAt")}: {formatDateTime(assignment.revokedAt)}
          </p>
        )}
      </div>
      <div className="flex shrink-0 items-center gap-2">
        {active && (
          <AssignmentActionForm
            action={revokeRoleAction}
            fields={{ assignmentId: assignment.id }}
            label={t("actions.revoke")}
            pendingLabel={t("actions.saving")}
            testId="revoke-role-button"
          />
        )}
        {canReassign && (
          <AssignmentActionForm
            action={assignRoleAction}
            fields={{ profileId: assignment.profileId, roleName: assignment.roleName }}
            label={t("actions.reassign")}
            pendingLabel={t("actions.saving")}
            testId="assign-role-button"
            tone="primary"
          />
        )}
      </div>
    </div>
  );
}
