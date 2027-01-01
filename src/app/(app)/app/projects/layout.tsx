import { createClient } from "@/lib/supabase/server";
import { loadViewerRoleInfo } from "@/features/academics/viewer";
import { StudentProjectGuide } from "@/features/projects/ui/student-guide";

export const instant = false;

export default async function ProjectsLayout({ children }: { children: React.ReactNode }) {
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

  const roles = profile
    ? await loadViewerRoleInfo(supabase, profile.id, profile.university_id)
    : { roleNames: [], canTeach: false, isStudent: false };

  return (
    <>
      {children}
      {profile ? <StudentProjectGuide profileId={profile.id} autoOpen={roles.isStudent} /> : null}
    </>
  );
}
