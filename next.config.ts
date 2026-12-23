import path from "node:path";
import type { NextConfig } from "next";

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
