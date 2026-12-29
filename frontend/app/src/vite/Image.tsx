import type { ComponentProps } from "react";

// Takes what the screens give next/image. The files in public/ are already small, so nothing resizes them.
export default function Image({ priority, alt, ...props }: ComponentProps<"img"> & { priority?: boolean }) {
  // eslint-disable-next-line @next/next/no-img-element
  return <img {...props} alt={alt} loading={priority ? "eager" : "lazy"} decoding="async" />;
}
