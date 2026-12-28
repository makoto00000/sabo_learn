import { withSentryConfig } from "@sentry/nextjs/config";

/** @type {import('next').NextConfig} */
const nextConfig = {
  reactStrictMode: false,
  // The repository's root has a package-lock.json too, and Next.js would take that folder as the root.
  turbopack: { root: import.meta.dirname },
  // `next dev` would write an AGENTS.md, which tells every AI working here what to do.
  agentRules: false,
  experimental: { agentUpgrade: false },
};

export default withSentryConfig(nextConfig, {
  silent: true,
  org: "makoto-hata",
  project: "sabolearn",
  widenClientFileUpload: true,
  // Without the token (CI, this machine), source maps cannot be sent, so they are not made either.
  sourcemaps: { disable: !process.env.SENTRY_AUTH_TOKEN },
});
