import { defineCloudflareConfig } from "@opennextjs/cloudflare";
import staticAssetsIncrementalCache from "@opennextjs/cloudflare/overrides/incremental-cache/static-assets-incremental-cache";

// The pages that are the same for everyone are made once, in the build, and never again until the next one.
export default defineCloudflareConfig({ incrementalCache: staticAssetsIncrementalCache });
