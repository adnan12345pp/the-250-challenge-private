// After an admin password reset the account carries must_change_password in its user metadata.
// This is a soft, UI-level enforcement: the user can edit their own metadata, so the flag only
// steers the app; it is not a security boundary.
export function mustChangePassword(
  user: { user_metadata?: Record<string, unknown> | null } | null | undefined,
): boolean {
  return user?.user_metadata?.must_change_password === true;
}
