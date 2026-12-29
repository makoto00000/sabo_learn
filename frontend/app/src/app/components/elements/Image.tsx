import type { ComponentProps } from "react";

// Loads a picture when it comes near the screen, or at once with priority. The files in public/ are already small.
export default function Image({ priority, alt, ...props }: ComponentProps<"img"> & { priority?: boolean }) {
  return <img {...props} alt={alt} loading={priority ? "eager" : "lazy"} decoding="async" />;
}
