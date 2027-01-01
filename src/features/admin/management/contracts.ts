import { z } from "zod";

/**
 * Zod contracts + stable error mapping for the admin memberships/roles actions
 * (W0-A). The RPCs re-check every guard server-side; these only reject malformed
 * FormData before calling PostgREST and map stable RAISE codes to i18n keys.
 */

export const ROLE_NAMES = ["student", "ta", "teacher"] as const;
export type RoleName = (typeof ROLE_NAMES)[number];

export const membershipStatusSchema = z.object({
  membershipId: z.string().uuid(),
  status: z.enum(["active", "suspended"]),
});

export const assignRoleSchema = z.object({
  profileId: z.string().uuid(),
  roleName: z.enum(ROLE_NAMES),
});

export const revokeRoleSchema = z.object({
  assignmentId: z.string().uuid(),
});

export type AdminErrorKey =
  | "notAuthorized"
  | "invalidInput"
  | "notFound"
  | "alreadyAssigned"
  | "invalidTransition"
  | "cannotSuspendSelf"
  | "notActive"
  | "serviceUnavailable"
  | "generic";

export type ActionResult = { ok: true } | { ok: false; error: AdminErrorKey };

/** Stable RPC error codes → i18n keys (messages pass through verbatim). */
export function mapAdminRpcError(message: string | null | undefined): AdminErrorKey {
  const normalized = (message ?? "").trim();
  if (/could not find the function|schema cache/i.test(normalized)) return "serviceUnavailable";
  if (/permission denied|row-level security/i.test(normalized)) return "notAuthorized";
  if (/duplicate key value violates unique constraint/i.test(normalized)) return "alreadyAssigned";
  if (/violates check constraint|violates not-null constraint/i.test(normalized)) {
    return "invalidInput";
  }
  switch (normalized) {
    case "unauthenticated":
    case "forbidden":
      return "notAuthorized";
    case "not_found":
      return "notFound";
    case "already_assigned":
      return "alreadyAssigned";
    case "invalid_transition":
      return "invalidTransition";
    case "cannot_suspend_self":
      return "cannotSuspendSelf";
    case "not_active":
      return "notActive";
    case "invalid_input":
      return "invalidInput";
    default:
      return "generic";
  }
}
