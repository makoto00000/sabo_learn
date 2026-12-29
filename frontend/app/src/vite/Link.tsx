import { Link as RouterLink } from "@tanstack/react-router";
import type { ComponentProps } from "react";

// Takes what the screens give next/link.
export default function Link({ href = "", ...props }: ComponentProps<"a">) {
  if (/^https?:/.test(href)) return <a href={href} {...props} />;
  return <RouterLink to={href} activeProps={{}} {...props} />;
}
