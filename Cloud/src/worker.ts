import { DurableObject } from "cloudflare:workers";
import { drizzle } from "drizzle-orm/d1";
import { and, eq } from "drizzle-orm";
import { createRemoteJWKSet, jwtVerify } from "jose";
import * as Effect from "effect/Effect";
import { workspaceIdentity } from "./identity";
import { sessions, people } from "./database";
import { action, append, Failure, hash, openChat, requireValue, sync } from "./sync";

interface Env {
  DB: D1Database;
  HUB: DurableObjectNamespace;
  GOOGLE_CLIENT_ID: string;
}
const google = createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs"));
const json = (value: unknown, status = 200) =>
  Response.json(value, { status, headers: { "Cache-Control": "no-store" } });
async function data(request: Request) {
  const text = await request.text();
  requireValue(text.length <= 32000, 413);
  try {
    const obj = JSON.parse(text);
    requireValue(obj && typeof obj === "object" && !Array.isArray(obj));
    return obj as Record<string, unknown>;
  } catch {
    throw new Failure(400, "Expected a JSON object");
  }
}
async function authenticate(request: Request, env: Env) {
  requireValue(env.GOOGLE_CLIENT_ID, 503, "Google sign-in is not configured");
  const { token } = await data(request);
  requireValue(typeof token === "string");
  const { payload } = await jwtVerify(token, google, {
    issuer: ["https://accounts.google.com", "accounts.google.com"],
    audience: env.GOOGLE_CLIENT_ID,
    algorithms: ["RS256"],
    requiredClaims: ["exp", "iat", "sub"],
  }).catch(() => {
    throw new Failure(401, "Google sign-in failed");
  });
  const user = workspaceIdentity(payload);
  requireValue(user, 403, "Sign in with a verified @mirascope.com Google account.");
  const id = user.id;
  const db = drizzle(env.DB);
  const key = crypto.randomUUID() + crypto.randomUUID();
  const [, rows] = await db.batch([
    db.insert(people).values(user).onConflictDoNothing(),
    db.select().from(people).where(eq(people.id,id)),
    db
      .insert(sessions)
      .values({ person: id, digest: await hash(key), expires: Date.now() + 7 * 86400000 }),
  ]);
  return json({ token: key, person: rows[0] });
}

export class Workspace extends DurableObject<Env> {
  private publish(members: string[]) {
    for (const user of members)
      for (const ws of this.ctx.getWebSockets(user)) {
        if (ws.deserializeAttachment()?.expires <= Date.now()) {
          ws.close(1008, "Sign in again");
          continue;
        }
        try {
          ws.send("sync");
        } catch {
          /* A reconnect always reads the journal. */
        }
      }
  }
  webSocketMessage(socket: WebSocket) {
    socket.close(1008, "Read only");
  }
  webSocketClose(socket: WebSocket, code: number, reason: string) {
    socket.close(code, reason);
  }
  async fetch(req: Request) {
    const url = new URL(req.url);
    const path = req.method + " " + url.pathname;
    const result = action(async () => {
      const auth = req.headers.get("Authorization");
      requireValue(auth?.startsWith("Bearer ") && auth.length <= 256, 401, "Sign in to continue");
      const digest = await hash(auth!.slice(7));
      const db = drizzle(this.env.DB);
      const session = await db.select({
        person: sessions.person, expires: sessions.expires, confirmed: people.confirmed,
      }).from(sessions).innerJoin(people, eq(sessions.person, people.id)).where(eq(sessions.digest, digest)).get();
      requireValue(session && session.expires > Date.now(), 401, "Sign in to continue");
      const me = session.person;
      if (path === "POST /v1/profile") {
        const input = await data(req);
        const name = typeof input.name === "string" ? input.name.trim() : "";
        requireValue(name.length >= 1 && name.length <= 80 && !/[\u0000-\u001f\u007f]/.test(name), 400, "Enter a name up to 80 characters.");
        requireValue(typeof input.usePhoto === "boolean");
        const updated = await db.update(people)
          .set({ name, confirmed: true, ...(input.usePhoto ? {} : { picture: null }) })
          .where(and(eq(people.id, me), eq(people.confirmed, false))).returning();
        const person = updated[0] ?? await db.select().from(people).where(eq(people.id, me)).get();
        if (updated.length) this.publish((await db.select({id:people.id}).from(people)).map(p=>p.id));
        return json(person);
      }
      if (!session.confirmed && path !== "POST /v1/signout" && path !== "GET /v1/sync") {
        throw new Failure(403, "Confirm your profile first.");
      }
      if (path === "GET /v1/live") {
        requireValue(req.headers.get("Upgrade")?.toLowerCase() === "websocket");
        const pair = new WebSocketPair();
        this.ctx.acceptWebSocket(pair[1], [me]);
        pair[1].serializeAttachment({ digest, expires: session.expires });
        pair[1].send("sync");
        return new Response(null, { status: 101, webSocket: pair[0] });
      }
      if (path === "POST /v1/signout") {
        await db.delete(sessions).where(eq(sessions.digest, digest));
        for (const ws of this.ctx.getWebSockets(me))
          if (ws.deserializeAttachment()?.digest === digest) ws.close(1008, "Signed out");
        return json({ ok: true });
      }
      if (path === "GET /v1/sync") {
        const cursor = Number(url.searchParams.get("after") ?? 0);
        requireValue(Number.isSafeInteger(cursor) && cursor >= 0);
        if (!session.confirmed) {
          const own = await db.select().from(people).where(eq(people.id,me));
          return json({ me, people: own, chats: [], messages: [], cursor: 0, more: false });
        }
        return json(await Effect.runPromise(sync(this.env.DB, me, cursor)));
      }
      if (path === "POST /v1/chats") {
        const room = await openChat(this.env.DB, me, await data(req));
        this.publish(room.members);
        return json({ id: room.id });
      }
      if (path === "POST /v1/messages") {
        const saved = await append(this.env.DB, me, await data(req));
        this.publish(saved.members);
        return json(saved.message);
      }
      return json({ error: "Not found" }, 404);
    });
    return Effect.runPromise(
      result.pipe(Effect.catch((e) => Effect.succeed(json({ error: e.message }, e.status)))),
    );
  }
}
export default {
  async fetch(request: Request, env: Env) {
    const path = new URL(request.url).pathname;
    if (path === "/health") return json({ ok: true, protocol: 1 });
    if (path === "/v1/config") return json({ googleClientID: env.GOOGLE_CLIENT_ID || null });
    if (path === "/v1/google" && request.method === "POST") {
      return Effect.runPromise(
        action(() => authenticate(request, env)).pipe(
          Effect.catch((e) => Effect.succeed(json({ error: e.message }, e.status))),
        ),
      );
    }
    if (!request.headers.has("Authorization")) return json({ error: "Sign in to continue" }, 401);
    return env.HUB.get(env.HUB.idFromName("mirascope-v1")).fetch(request);
  },
} satisfies ExportedHandler<Env>;
