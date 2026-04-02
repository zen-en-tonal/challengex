import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    environment: "node",
    alias: {
      "@challengex/shared": new URL("../shared/src/index.ts", import.meta.url)
        .pathname,
    },
  },
});
