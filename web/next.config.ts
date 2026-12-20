import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  /* config options here */
  cacheComponents: true,
  // The Windows installer is too big to keep here: it's on GitHub, with each release
  async redirects() {
    return [
      {
        source: "/download/Compartmentalize-Setup.exe",
        destination: "https://github.com/justin06lee/compartmentalize/releases/latest/download/Compartmentalize-Setup.exe",
        permanent: false,
      },
    ];
  },
  partialPrefetching: true,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
