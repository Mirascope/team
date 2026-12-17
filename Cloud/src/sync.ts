import { and, asc, eq, gt, inArray, or, sql } from "drizzle-orm";
import { drizzle } from "drizzle-orm/d1";
import { EventJournal } from "effect/eventlog";
import * as Effect from "effect/Effect";
import { chats, messages, people } from "./database";

export class Failure extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}
export function requireValue(
  value: unknown,
  status = 400,
  message = "Invalid request",
): asserts value {
  if (!value) throw new Failure(status, message);
}
export const hash = async (s: string) => {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, "0")).join("");
};
export function action<A>(run: () => Promise<A>) {
  return Effect.tryPromise({
    try: run,
    catch: (e) => (e instanceof Failure ? e : new Failure(500, "Workspace unavailable")),
  });
}
export function sync(binding: D1Database, me: string, cursor: number) {
  return Effect.gen(function* () {
    requireValue(Number.isSafeInteger(cursor) && cursor >= 0);
    const db = drizzle(binding);
    const [directory, rooms, updates] = yield* action(() =>
      db.batch([
        db.select().from(people).where(or(eq(people.confirmed, true), eq(people.id, me))).orderBy(people.name),
        db
          .select()
          .from(chats)
          .where(sql`exists(select 1 from json_each(${chats.members}) where value=${me})`),
        db
          .select({ message: messages })
          .from(messages)
          .innerJoin(chats, eq(messages.chat, chats.id))
          .where(
            and(
              gt(messages.seq, cursor),
              sql`exists(select 1 from json_each(${chats.members}) where value=${me})`,
            ),
          )
          .orderBy(asc(messages.seq))
          .limit(101),
      ]),
    );
    const page = updates.slice(0, 100).map((row) => row.message);
    return {
      me,
      people: directory,
      chats: rooms,
      messages: page,
      cursor: page.at(-1)?.seq ?? cursor,
      more: updates.length > 100,
    };
  });
}

export async function openChat(binding: D1Database, me: string, input: Record<string, unknown>) {
  requireValue(
    Array.isArray(input.members) &&
      input.members.length <= 50 &&
      input.members.every((s) => typeof s === "string" && s.length <= 128),
  );
  const members = [...new Set<string>([me, ...input.members])].sort();
  requireValue(members.length >= 2 && members.length <= 50);
  const db = drizzle(binding);
  const found = await db.select({ id: people.id }).from(people).where(and(eq(people.confirmed,true), inArray(people.id, members)));
  requireValue(found.length === members.length);
  const title = members.length === 2 ? "" : String(input.title ?? "").trim();
  requireValue(title.length <= 100);
  const id = await hash(JSON.stringify([members, title]));
  await db.insert(chats).values({ id, title, members, created: Date.now() }).onConflictDoNothing();
  return { id, members };
}
export async function append(binding: D1Database, me: string, input: Record<string, unknown>) {
  const { id, chat, body } = input;
  requireValue(typeof chat === "string" && typeof id === "string" && /^[a-f0-9-]{36}$/i.test(id));
  requireValue(typeof body === "string" && body.trim().length > 0 && body.length <= 8000);
  const db = drizzle(binding);
  const room = await db.select().from(chats).where(eq(chats.id, chat)).get();
  requireValue(room?.members.includes(me), 403, "Chat unavailable");
  // An Effect journal entry owns the event identity and timestamp. D1 assigns
  // an independent, gap-tolerant resume cursor on the commit that publishes it.
  const entry = new EventJournal.Entry({
    id: EventJournal.makeEntryIdUnsafe(),
    event: "MessageSent",
    primaryKey: chat,
    payload: new TextEncoder().encode(body),
  });
  const saved =
    (await db
      .insert(messages)
      .values({ id, chat, sender: me, body, sent: entry.createdAtMillis, event: entry.idString })
      .onConflictDoNothing()
      .returning()
      .get()) ?? (await db.select().from(messages).where(eq(messages.id, id)).get());
  requireValue(
    saved?.chat === chat && saved.sender === me && saved.body === body,
    409,
    "Message ID already in use",
  );
  return { message: saved, members: room!.members };
}
