import Room from "@/app/features/room/components/MultiRoom";
import { getRouteApi } from "@tanstack/react-router";

const route = getRouteApi("/multiroom");

export default function MultiRoom() {
  const currentUser = route.useLoaderData();
  return (
    <main className="main">
      <Room currentUser={currentUser} userName={currentUser.name ?? ""} />
    </main>
  );
}
