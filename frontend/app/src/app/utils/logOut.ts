import { signOut } from "next-auth/react";

export async function logOut(): Promise<boolean> {
  const response = await fetch("/api/logout", { method: "POST" });
  if (response.status !== 200) return false;
  await signOut({ redirect: false });
  return true;
}
