import "@/app/styles/globals.css";
import "ress";
import { RouterProvider } from "@tanstack/react-router";
import { createRoot } from "react-dom/client";
import { startAnalytics } from "./analytics";
import { router } from "./router";

if (import.meta.env.PROD) startAnalytics();

// Until the first page has its data, index.html shows a dark screen.
void router.load().then(() => createRoot(document.getElementById("root")!).render(<RouterProvider router={router} />));
