import Room from "@/app/features/room/components/SoloRoom";
import { getRouteApi } from "@tanstack/react-router";

const route = getRouteApi("/soloroom");

export default function SoloRoom() {
  return (
    <main className="main">
      <Room currentUser={route.useLoaderData()} />
    </main>
  );
}
