import type { JWTPayload } from "jose";

// Called only after the Worker verifies the Google signature, issuer, audience and expiry.
export function workspaceIdentity(payload: JWTPayload) {
  if (
    payload.email_verified !== true ||
    typeof payload.email !== "string" ||
    !/^[^@\s]+@mirascope\.com$/i.test(payload.email) ||
    payload.hd !== "mirascope.com" ||
    !payload.sub
  ) return null;
  return {
    id: "g-" + payload.sub,
    name: (typeof payload.name === "string" && payload.name.trim() || payload.email.split("@")[0]).slice(0,100),
    picture: typeof payload.picture === "string" && /^https:\/\/[a-z0-9.-]+\.googleusercontent\.com\//.test(payload.picture)
      ? payload.picture : null,
    confirmed: false,
  };
}
