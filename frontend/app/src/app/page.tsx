import HomeContent from "@/app/features/home/components/homeContent/HomeContent";
import ResultModal from "@/app/features/room/components/ResultModal";
import { getRouteApi } from "@tanstack/react-router";

const route = getRouteApi("/");

export default function Home() {
  return (
    <main className="main">
      <HomeContent {...route.useLoaderData()} />
      <ResultModal />
    </main>
  );
}
