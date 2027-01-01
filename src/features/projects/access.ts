import type { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";

type Supabase = Awaited<ReturnType<typeof createClient>>;

export async function isCourseOwnerStaff(
  supabase: Supabase,
  profile: { id: string; university_id: string } | null,
  courseId: string,
): Promise<boolean> {
  if (!profile) return false;
  const { data: admin } = await supabase
    .from("platform_admins")
    .select("id")
    .eq("profile_id", profile.id)
    .is("revoked_at", null)
    .maybeSingle();
  if (admin) return true;

  const roles = await loadViewerRoleInfo(supabase, profile.id, profile.university_id);
  if (!roles.canTeach) return false;

  const { data: course } = await supabase
    .from("courses")
    .select("owner_profile_id")
    .eq("id", courseId)
    .maybeSingle();
  return course?.owner_profile_id === profile.id;
}
