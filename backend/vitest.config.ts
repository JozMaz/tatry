import path from "node:path";
import { cloudflareTest, readD1Migrations } from "@cloudflare/vitest-plugin";
import { defineConfig } from "vitest/config";

export default defineConfig({
  plugins: [
    cloudflareTest(async () => {
      const migrations = await readD1Migrations(path.join(import.meta.dirname, "migrations"));
      return {
        wrangler: { configPath: "./wrangler.jsonc" },
        miniflare: {
          // test-only bindings: the migrations to apply, client ids the test tokens are made for
          bindings: {
            TEST_MIGRATIONS: migrations,
            GOOGLE_CLIENT_IDS: "test-google-client",
            APPLE_KEY_ID: "",
            APPLE_PRIVATE_KEY: "",
            RESEND_API_KEY: "test-resend-key",
            MAIL_FROM: "Tatry <test@example.com>",
            MAIL_DEV_LOG: "0",
            APNS_KEY_ID: "APNSKEY123",
          },
        },
      };
    }),
  ],
  test: { setupFiles: ["./test/apply-migrations.ts"] },
});
