import { createClient } from "@/lib/supabase/server";
import { ROLE_NAMES, type RoleName } from "./contracts";

export type AdminContext = {
  supabase: Awaited<ReturnType<typeof createClient>>;
  profileId: string;
  universityId: string;
};

export async function requireAdmin(): Promise<AdminContext | null> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return null;

  const { data: profile } = await supabase
    .from("profiles")
    .select("id, university_id")
    .eq("auth_user_id", user.id)
    .maybeSingle();
  if (!profile) return null;

  const { data: adminRow } = await supabase
    .from("platform_admins")
    .select("id")
    .eq("profile_id", profile.id)
    .is("revoked_at", null)
    .maybeSingle();
  if (!adminRow) return null;

  return { supabase, profileId: profile.id, universityId: profile.university_id };
}

export type MembershipStatus = "pending" | "active" | "suspended";

export type MembershipRow = {
  membershipId: string;
  profileId: string;
  email: string;
  displayName: string;
  status: MembershipStatus;
  createdAt: string;
  roles: string[];
};

export type RoleAssignmentRow = {
  id: string;
  profileId: string;
  email: string;
  displayName: string;
  roleName: string;
  createdAt: string;
  revokedAt: string | null;
};

export type RolesAdminProfile = {
  id: string;
  email: string;
  displayName: string;
};

export type RolesAdminRole = {
  id: string;
  name: RoleName;
};

export type RolesAdminData = {
  assignments: RoleAssignmentRow[];
  profiles: RolesAdminProfile[];
  roles: RolesAdminRole[];
};

const roleOrder = new Map<string, number>(ROLE_NAMES.map((name, index) => [name, index]));
const allowedRoles = new Set<string>(ROLE_NAMES);

function normalizeMembershipStatus(status: string): MembershipStatus {
  if (status === "pending" || status === "suspended") return status;
  return "active";
}

function sortRoleNames(roles: Set<string>): string[] {
  return [...roles].sort(
    (a, b) =>
      (roleOrder.get(a) ?? ROLE_NAMES.length) - (roleOrder.get(b) ?? ROLE_NAMES.length) ||
      a.localeCompare(b),
  );
}

export async function loadMembershipsAdminData(ctx: AdminContext): Promise<MembershipRow[]> {
  const { supabase, universityId } = ctx;

  const [profilesRes, membershipsRes, rolesRes, assignmentsRes] = await Promise.all([
    supabase.from("profiles").select("id, email, display_name").eq("university_id", universityId),
    supabase
      .from("university_memberships")
      .select("id, profile_id, status, created_at")
      .eq("university_id", universityId),
    supabase.from("roles").select("id, name").eq("university_id", universityId),
    supabase
      .from("role_assignments")
      .select("profile_id, role_id")
      .eq("university_id", universityId)
      .is("revoked_at", null),
  ]);

  if (profilesRes.error) throw profilesRes.error;
  if (membershipsRes.error) throw membershipsRes.error;
  if (rolesRes.error) throw rolesRes.error;
  if (assignmentsRes.error) throw assignmentsRes.error;

  const profileMap = new Map<string, { email: string; displayName: string }>();
  for (const p of profilesRes.data ?? []) {
    profileMap.set(p.id, { email: p.email, displayName: p.display_name });
  }

  const roleNameMap = new Map<string, string>();
  for (const r of rolesRes.data ?? []) {
    roleNameMap.set(r.id, r.name);
  }

  const userRolesMap = new Map<string, Set<string>>();
  for (const a of assignmentsRes.data ?? []) {
    const rName = roleNameMap.get(a.role_id);
    if (!rName) continue;
    const roles = userRolesMap.get(a.profile_id) ?? new Set<string>();
    roles.add(rName);
    userRolesMap.set(a.profile_id, roles);
  }

  const statusOrder: Record<MembershipStatus, number> = { pending: 0, active: 1, suspended: 2 };

  const rows: MembershipRow[] = [];
  for (const m of membershipsRes.data ?? []) {
    const profile = profileMap.get(m.profile_id);
    if (!profile) continue;
    rows.push({
      membershipId: m.id,
      profileId: m.profile_id,
      email: profile.email,
      displayName: profile.displayName,
      status: normalizeMembershipStatus(m.status),
      createdAt: m.created_at,
      roles: sortRoleNames(userRolesMap.get(m.profile_id) ?? new Set<string>()),
    });
  }

  rows.sort(
    (a, b) =>
      statusOrder[a.status] - statusOrder[b.status] ||
      new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime() ||
      a.email.localeCompare(b.email),
  );

  return rows;
}

export async function loadRolesAdminData(ctx: AdminContext): Promise<RolesAdminData> {
  const { supabase, universityId } = ctx;

  const [profilesRes, rolesRes, assignmentsRes] = await Promise.all([
    supabase
      .from("profiles")
      .select("id, email, display_name")
      .eq("university_id", universityId)
      .is("deleted_at", null)
      .order("email"),
    supabase.from("roles").select("id, name").eq("university_id", universityId),
    supabase
      .from("role_assignments")
      .select("id, profile_id, role_id, created_at, revoked_at")
      .eq("university_id", universityId),
  ]);

  if (profilesRes.error) throw profilesRes.error;
  if (rolesRes.error) throw rolesRes.error;
  if (assignmentsRes.error) throw assignmentsRes.error;

  const profiles: RolesAdminProfile[] = (profilesRes.data ?? []).map((p) => ({
    id: p.id,
    email: p.email,
    displayName: p.display_name,
  }));
  const profileMap = new Map<string, RolesAdminProfile>();
  for (const p of profiles) profileMap.set(p.id, p);

  const roles: RolesAdminRole[] = (rolesRes.data ?? [])
    .filter((r): r is { id: string; name: RoleName } => allowedRoles.has(r.name))
    .sort((a, b) => (roleOrder.get(a.name) ?? 0) - (roleOrder.get(b.name) ?? 0));
  const roleMap = new Map<string, RolesAdminRole>();
  for (const r of roles) roleMap.set(r.id, r);

  const assignments: RoleAssignmentRow[] = [];
  for (const a of assignmentsRes.data ?? []) {
    const profile = profileMap.get(a.profile_id);
    const role = roleMap.get(a.role_id);
    if (!profile || !role) continue;
    assignments.push({
      id: a.id,
      profileId: a.profile_id,
      email: profile.email,
      displayName: profile.displayName,
      roleName: role.name,
      createdAt: a.created_at,
      revokedAt: a.revoked_at,
    });
  }

  assignments.sort(
    (a, b) =>
      Number(a.revokedAt !== null) - Number(b.revokedAt !== null) ||
      new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime() ||
      a.email.localeCompare(b.email),
  );

  return { assignments, profiles, roles };
}
