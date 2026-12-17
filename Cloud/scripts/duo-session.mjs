// A short-lived isolated development identity. No capability to join another workspace.
import { randomBytes, createHash } from "node:crypto";
import { writeFileSync } from "node:fs";
const ids = [
  ["dev-duo", "William · Duo"],
  ["dev-simulator", "Simulator"],
];
const sql = ids.map(([id, name]) => {
  const key = randomBytes(32).toString("hex");
  const digest = createHash("sha256").update(key).digest("hex");
  writeFileSync("../.build/" + id + ".session", key, { mode: 0o600 });
  return `insert or ignore into people(id,name) values('${id}','${name}'); delete from sessions where person='${id}'; insert into sessions values('${digest}','${id}',${Date.now() + 7 * 86400000});`;
});
writeFileSync("../.build/duo-dev.sql", sql.join("\n"), { mode: 0o600 });
