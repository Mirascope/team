import { sqliteTable, integer, text } from "drizzle-orm/sqlite-core";
export const people = sqliteTable("people", {
  id: text().primaryKey(),
  name: text().notNull(),
  picture: text(),
  confirmed: integer({ mode: "boolean" }).notNull().default(true),
});
export const sessions = sqliteTable("sessions", {
  digest: text().primaryKey(),
  person: text().notNull(),
  expires: integer().notNull(),
});
export const chats = sqliteTable("chats", {
  id: text().primaryKey(),
  title: text().notNull(),
  members: text({ mode: "json" }).$type<string[]>().notNull(),
  created: integer().notNull(),
});
export const messages = sqliteTable("messages", {
  seq: integer().primaryKey({ autoIncrement: true }),
  id: text().notNull().unique(),
  chat: text().notNull(),
  sender: text().notNull(),
  body: text().notNull(),
  sent: integer().notNull(),
  event: text().notNull().unique(),
});
