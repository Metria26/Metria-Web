"use server";

import { revalidatePath } from "next/cache";
import { rpcTransport } from "@/lib/supabase/rpc";
import {
  assignRoleSchema,
  mapAdminRpcError,
  membershipStatusSchema,
  revokeRoleSchema,
  type ActionResult,
} from "./contracts";
import { requireAdmin } from "./data";

/**
 * /admin/memberships and /admin/roles server actions (W0-A). Each action
 * re-checks requireAdmin(), parses FormData with the shared Zod contracts, then
 * calls the audited public wrapper (tenant + platform-admin guards + audit row
 * live inside the RPC). Error keys stay i18n-safe.
 */

function emptyToUndefined(value: FormDataEntryValue | null): string | undefined {
  if (typeof value !== "string") return undefined;
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : undefined;
}

export async function setMembershipStatusAction(formData: FormData): Promise<ActionResult> {
  const ctx = await requireAdmin();
  if (!ctx) return { ok: false, error: "notAuthorized" };

  const parsed = membershipStatusSchema.safeParse({
    membershipId: emptyToUndefined(formData.get("membershipId")),
    status: emptyToUndefined(formData.get("status")),
  });
  if (!parsed.success) return { ok: false, error: "invalidInput" };

  const { error } = await rpcTransport(ctx.supabase).rpc("set_membership_status", {
    p_membership_id: parsed.data.membershipId,
    p_status: parsed.data.status,
  });
  if (error) return { ok: false, error: mapAdminRpcError(error.message) };

  revalidatePath("/admin/memberships");
  return { ok: true };
}

export async function assignRoleAction(formData: FormData): Promise<ActionResult> {
  const ctx = await requireAdmin();
  if (!ctx) return { ok: false, error: "notAuthorized" };

  const parsed = assignRoleSchema.safeParse({
    profileId: emptyToUndefined(formData.get("profileId")),
    roleName: emptyToUndefined(formData.get("roleName")),
  });
  if (!parsed.success) return { ok: false, error: "invalidInput" };

  const { error } = await rpcTransport(ctx.supabase).rpc("assign_role", {
    p_profile_id: parsed.data.profileId,
    p_role_name: parsed.data.roleName,
  });
  if (error) return { ok: false, error: mapAdminRpcError(error.message) };

  revalidatePath("/admin/roles");
  revalidatePath("/admin/memberships");
  return { ok: true };
}

export async function revokeRoleAction(formData: FormData): Promise<ActionResult> {
  const ctx = await requireAdmin();
  if (!ctx) return { ok: false, error: "notAuthorized" };

  const parsed = revokeRoleSchema.safeParse({
    assignmentId: emptyToUndefined(formData.get("assignmentId")),
  });
  if (!parsed.success) return { ok: false, error: "invalidInput" };

  const { error } = await rpcTransport(ctx.supabase).rpc("revoke_role", {
    p_assignment_id: parsed.data.assignmentId,
  });
  if (error) return { ok: false, error: mapAdminRpcError(error.message) };

  revalidatePath("/admin/roles");
  revalidatePath("/admin/memberships");
  return { ok: true };
}
