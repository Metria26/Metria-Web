import { describe, expect, it } from "vitest";
import {
  ROLE_NAMES,
  assignRoleSchema,
  mapAdminRpcError,
  membershipStatusSchema,
  revokeRoleSchema,
  type AdminErrorKey,
} from "./contracts";

const MEMBERSHIP_ID = "11111111-1111-4111-8111-111111111111";
const PROFILE_ID = "22222222-2222-4222-8222-222222222222";
const ASSIGNMENT_ID = "33333333-3333-4333-8333-333333333333";

describe("admin management contracts", () => {
  it("exposes the allowlisted role names only", () => {
    expect(ROLE_NAMES).toEqual(["student", "ta", "teacher"]);
  });

  it("accepts approve/suspend status changes", () => {
    expect(
      membershipStatusSchema.safeParse({ membershipId: MEMBERSHIP_ID, status: "active" }).success,
    ).toBe(true);
    expect(
      membershipStatusSchema.safeParse({ membershipId: MEMBERSHIP_ID, status: "suspended" })
        .success,
    ).toBe(true);
  });

  it("rejects pending or malformed membership status inputs", () => {
    expect(
      membershipStatusSchema.safeParse({ membershipId: MEMBERSHIP_ID, status: "pending" }).success,
    ).toBe(false);
    expect(
      membershipStatusSchema.safeParse({ membershipId: "not-a-uuid", status: "active" }).success,
    ).toBe(false);
    expect(membershipStatusSchema.safeParse({ membershipId: MEMBERSHIP_ID }).success).toBe(false);
  });

  it("accepts each allowlisted role for a valid profile", () => {
    for (const roleName of ROLE_NAMES) {
      expect(assignRoleSchema.safeParse({ profileId: PROFILE_ID, roleName }).success).toBe(true);
    }
  });

  it("rejects non-allowlisted roles and malformed profile ids", () => {
    expect(assignRoleSchema.safeParse({ profileId: PROFILE_ID, roleName: "admin" }).success).toBe(
      false,
    );
    expect(assignRoleSchema.safeParse({ profileId: "bad", roleName: "ta" }).success).toBe(false);
    expect(assignRoleSchema.safeParse({ roleName: "ta" }).success).toBe(false);
  });

  it("requires a uuid assignment id for revoke", () => {
    expect(revokeRoleSchema.safeParse({ assignmentId: ASSIGNMENT_ID }).success).toBe(true);
    expect(revokeRoleSchema.safeParse({ assignmentId: "bad" }).success).toBe(false);
    expect(revokeRoleSchema.safeParse({}).success).toBe(false);
  });
});

describe("mapAdminRpcError", () => {
  it.each<[string | null | undefined, AdminErrorKey]>([
    ["unauthenticated", "notAuthorized"],
    ["forbidden", "notAuthorized"],
    ["permission denied for function assign_role", "notAuthorized"],
    ['new row violates row-level security policy for table "profiles"', "notAuthorized"],
    ["not_found", "notFound"],
    ["already_assigned", "alreadyAssigned"],
    ["invalid_transition", "invalidTransition"],
    ["cannot_suspend_self", "cannotSuspendSelf"],
    ["not_active", "notActive"],
    ["invalid_input", "invalidInput"],
    ['new row violates check constraint "university_memberships_status_check"', "invalidInput"],
    ['null value in column "status" violates not-null constraint', "invalidInput"],
    ["duplicate key value violates unique constraint", "alreadyAssigned"],
    ["Could not find the function public.assign_role in the schema cache", "serviceUnavailable"],
    ["unexpected failure", "generic"],
    [null, "generic"],
    [undefined, "generic"],
  ])("maps %s to %s", (message, expected) => {
    expect(mapAdminRpcError(message)).toBe(expected);
  });

  it("trims messages before mapping", () => {
    expect(mapAdminRpcError("  already_assigned  ")).toBe("alreadyAssigned");
  });
});
