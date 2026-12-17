import { createHash, randomBytes } from "node:crypto";
import { writeFileSync } from "node:fs";
const base = process.env.MIRASCOPE_FIXTURE_DIR ?? "../.build";
const accounts = ["a", "b", "c", "d", "g-first"];
const tokens = accounts.map(() => randomBytes(32).toString("hex"));
const statements = accounts.map((id, i) => {
  const digest = createHash("sha256").update(tokens[i]).digest("hex");
  return `insert or ignore into people(id,name,confirmed) values('${id}','Local ${id}',${i === 4 ? 0 : 1}); insert into sessions values('${digest}','${id}',${Date.now() + 3600000});`;
});
writeFileSync(base + "/sessions.sql", statements.join("\n"), { mode: 0o600 });
writeFileSync(base + "/test-sessions.json", JSON.stringify(tokens), { mode: 0o600 });
