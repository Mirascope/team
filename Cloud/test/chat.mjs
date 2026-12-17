import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { WebSocket } from "undici";
import { once } from "node:events";
const keys = JSON.parse(
  readFileSync((process.env.MIRASCOPE_FIXTURE_DIR ?? "../.build") + "/test-sessions.json"),
);
const endpoint = "http://127.0.0.1:" + (process.env.MIRASCOPE_TEST_PORT ?? "8793") + "/v1/";
async function call(i, path, body, status = 200) {
  const r = await fetch(endpoint + path, {
    method: body ? "POST" : "GET",
    headers: { Authorization: "Bearer " + keys[i] },
    body: body ? JSON.stringify(body) : undefined,
  });
  const result = await r.json();
  assert.equal(r.status, status, JSON.stringify(result).slice(0, 140));
  return result;
}
test(
  "membership, replay, ordering, realtime invalidation and revocation",
  { timeout: 30000 },
  async () => {
    await call(8, "sync", null, 401);
    await call(0, "sync?after=-1", null, 400);
    const dm = await call(0, "chats", { members: ["b"] });
    assert.equal((await call(1, "chats", { members: ["a"] })).id, dm.id);
    const group = await call(1, "chats", { members: ["a", "c"], title: "Story" });
    await call(3, "messages", { chat: group.id, body: "no", id: crypto.randomUUID() }, 403);
    const socket = new WebSocket(endpoint.replace("http", "ws") + "live", {
      headers: { Authorization: "Bearer " + keys[1] },
    });
    const ping = () =>
      new Promise((resolve, reject) => {
        socket.addEventListener("message", (e) => resolve(e.data), { once: true });
        socket.addEventListener("error", () => reject(new Error("socket error")), { once: true });
      });
    try {
      assert.equal(await ping(), "sync");
      const request = { chat: dm.id, body: "A little frog", id: crypto.randomUUID() };
      const next = ping();
      const sent = await call(0, "messages", request);
      assert.equal(await next, "sync");
      assert.equal((await call(0, "messages", request)).seq, sent.seq);
      await call(0, "messages", { ...request, body: "changed" }, 409);
      const groupPost = await call(2, "messages", {
        chat: group.id,
        id: crypto.randomUUID(),
        body: "Group",
      });
      assert.ok(groupPost.seq > sent.seq);
      const catchup = await call(1, "sync?after=" + sent.seq);
      assert.deepEqual(
        catchup.messages.map((m) => m.id),
        [groupPost.id],
      );
      assert.equal(
        (await call(2, "sync")).messages.some((m) => m.id === request.id),
        false,
      );
      assert.equal((await call(3, "sync")).chats.length, 0);
      const closed = once(socket, "close");
      await call(1, "signout", {});
      await closed;
      await call(1, "sync", null, 401);
    } finally {
      socket.close();
    }
  },
);

test("catch-up paginates without gaps or duplicates", { timeout: 30000 }, async () => {
  const room = await call(0, "chats", { members: ["d"] });
  const before = await call(3, "sync");
  const ids = [];
  for (let i = 0; i < 103; i++) {
    const id = crypto.randomUUID();
    ids.push(id);
    await call(0, "messages", { id, chat: room.id, body: "entry " + i });
  }
  const page = await call(3, "sync?after=" + before.cursor);
  assert.equal(page.messages.length, 100);
  assert.ok(page.more);
  const end = await call(3, "sync?after=" + page.cursor);
  assert.equal(end.more, false);
  assert.deepEqual(
    [...page.messages, ...end.messages].map((m) => m.id),
    ids,
  );
});

test("first sign-in is private until confirmed and confirmation is idempotent", async () => {
  const fresh = await call(4, "sync");
  assert.deepEqual(fresh.people.map(p=>p.id),["g-first"]);
  assert.equal(fresh.people[0].confirmed,false);
  assert.equal((await call(3,"sync")).people.some(p=>p.id==="g-first"),false);
  await call(4,"chats",{members:["a"]},403);
  await call(4,"profile",{name:"  ",usePhoto:false},400);
  const confirmed = await call(4,"profile",{name:"  Ada  ",usePhoto:false,picture:"https://example.org"});
  assert.deepEqual(confirmed,{id:"g-first", name:"Ada", picture:null, confirmed:true});
  assert.deepEqual(await call(4,"profile",{name:"Rename",usePhoto:true}),confirmed);
  assert.equal((await call(3,"sync")).people.some(p=>p.name==="Ada"),true);
});
