export async function logOut(): Promise<boolean> {
  return (await fetch("/api/v1/session", { method: "DELETE" })).ok;
}
