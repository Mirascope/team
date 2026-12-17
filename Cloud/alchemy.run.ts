import * as Alchemy from "alchemy";
import * as Cloudflare from "@alchemy.run/cloudflare";
import * as Effect from "effect/Effect";

export default Alchemy.Stack(
  "MirascopeTeam",
  {
    providers: Cloudflare.providers(),
    state: Alchemy.localState(),
  },
  Effect.gen(function* () {
    const database = yield* Cloudflare.D1.Database("Data", { migrations: "./migrations" });
    const api = yield* Cloudflare.Worker("Api", {
      main: "./src/worker.ts",
      compatibility: { date: "2026-10-01", flags: ["nodejs_compat"] },
      env: {
        DB: database,
        HUB: Cloudflare.DurableObject("Workspace"),
        GOOGLE_CLIENT_ID: process.env.GOOGLE_CLIENT_ID ?? "",
      },
    });
    return { api: api.url, database: database.databaseName };
  }),
);
