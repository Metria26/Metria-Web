import type { createClient } from "@/lib/supabase/server";

type Supabase = Awaited<ReturnType<typeof createClient>>;

export type ViewerRoleInfo = {
  roleNames: string[];
  canTeach: boolean;
  isStudent: boolean;
};

/**
 * Active role capabilities for the signed-in member. Relies on the
 * role_assignments_self_read + roles_self_read RLS policies.
 */
export async function loadViewerRoleInfo(
  supabase: Supabase,
  profileId: string,
  universityId: string,
): Promise<ViewerRoleInfo> {
  const { data: assignments } = await supabase
    .from("role_assignments")
    .select("role_id")
    .eq("profile_id", profileId)
    .eq("university_id", universityId)
    .is("revoked_at", null);

  const roleIds = [...new Set((assignments ?? []).map((row) => row.role_id))];
  if (roleIds.length === 0) {
    return { roleNames: [], canTeach: false, isStudent: false };
  }

  const { data: roles } = await supabase
    .from("roles")
    .select("name")
    .in("id", roleIds)
    .eq("university_id", universityId);

  const roleNames = [...new Set((roles ?? []).map((row) => String(row.name).toLowerCase()))];
  return {
    roleNames,
    canTeach: roleNames.includes("ta") || roleNames.includes("teacher"),
    isStudent: roleNames.includes("student"),
  };
}
