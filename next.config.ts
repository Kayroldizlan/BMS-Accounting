import path from "node:path";
import type { NextConfig } from "next";

import { assertNoPublicSecrets } from "./src/lib/env";

assertNoPublicSecrets();

const nextConfig: NextConfig = {
  // Authenticated pages read the session cookie on every request.
  cacheComponents: false,
  turbopack: {
    root: path.join(__dirname),
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
