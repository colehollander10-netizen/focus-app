// Focus friends relay: one Durable Object per friend code holds each member's latest status.
//
// POST   /v1/rooms/:code/presence          body: { memberId, token, name, status, photo? }  → { members, serverTime, cheers }
//          photo: base64 JPEG (≤ 16 KB) to set, "" to remove, absent to keep.
//          cheers: cheers sent to this member since their last update (delivered once, then dropped).
// POST   /v1/rooms/:code/cheer             body: { memberId, token, to, emoji }              → 204
// GET    /v1/rooms/:code/members/:id/photo  headers: X-Member-Id + Authorization: Bearer (the viewer) → image/jpeg
// DELETE /v1/rooms/:code/members/:id        header: Authorization: Bearer <token>                  → 204
//
// The friend code is the only shared secret, so it must be long and random (the app generates it).
// Each member also holds a private token: the first write stores its hash, and later writes or
// deletes for that member must present the same token, so one friend can't overwrite another.
// Status is deliberately coarse: what the member is doing, today's focus time and focus score.

import { DurableObject } from "cloudflare:workers";

interface Env {
  ROOMS: DurableObjectNamespace<Room>;
}

type Activity = "focusing" | "distracted" | "onBreak" | "idle";
const ACTIVITIES: Activity[] = ["focusing", "distracted", "onBreak", "idle"];

interface Status {
  activity: Activity;
  todayFocusSeconds: number;
  /** 0-100, or null before any tracked focus time today. */
  focusPercent: number | null;
}

interface Member {
  id: string;
  name: string;
  /** Changes whenever the member's photo changes; null when they have none. */
  photoVersion: string | null;
  status: Status;
  updatedAt: number;
}

/** One of a fixed set, so a cheer can never carry a message. */
const CHEER_EMOJI = ["👏", "🔥", "💪", "🎉"];
interface Cheer {
  from: string;
  emoji: string;
  at: number;
}
/** Undelivered cheers wait at most this long; each member holds at most MAX_CHEERS. */
const CHEER_TTL_MS = 3600 * 1000;
const MAX_CHEERS = 10;
/** One cheer per sender to the same friend in this window. */
const CHEER_GAP_MS = 30 * 1000;

interface Stored extends Member {
  tokenHash: string;
}

const CODE = /^[a-z0-9]{4,12}(-[a-z0-9]{4,12}){1,5}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_PHOTO = 16 * 1024;
/** Room for a base64 photo plus the other fields. */
const MAX_BODY = 24 * 1024;
const MAX_MEMBERS = 16;
/** Members who haven't reported for a week are dropped. */
const EXPIRE_MS = 7 * 24 * 3600 * 1000;

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

async function sha256(data: string | Uint8Array): Promise<string> {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** Length counts UTF-16 code units, the same rule the app uses. */
function name(value: unknown): string {
  if (typeof value !== "string") throw new HttpError(400, "name must be a string");
  const trimmed = value.trim();
  if (!trimmed || trimmed.length > 32) throw new HttpError(400, "name must be 1-32 characters");
  return trimmed;
}

function int(value: unknown, field: string, min: number, max: number): number {
  if (typeof value !== "number" || !Number.isFinite(value) || value < min || value > max) {
    throw new HttpError(400, `${field} must be a number from ${min} to ${max}`);
  }
  return Math.round(value);
}

function token(value: unknown): string {
  if (typeof value !== "string" || value.length < 32 || value.length > 128) {
    throw new HttpError(400, "token must be 32-128 characters");
  }
  return value;
}

function memberId(value: unknown): string {
  if (typeof value !== "string" || !UUID.test(value)) throw new HttpError(400, "memberId must be a UUID");
  return value.toLowerCase();
}

/** undefined: keep the current photo. null: remove it. Bytes: a JPEG to store. */
function photo(value: unknown): Uint8Array | null | undefined {
  if (value === undefined) return undefined;
  if (value === "" || value === null) return null;
  if (typeof value !== "string") throw new HttpError(400, "photo must be base64");
  let bytes: Uint8Array;
  try {
    bytes = Uint8Array.from(atob(value), (c) => c.charCodeAt(0));
  } catch {
    throw new HttpError(400, "photo must be base64");
  }
  if (bytes.byteLength > MAX_PHOTO) throw new HttpError(413, "photo too large");
  // JPEG files start with FF D8 FF; anything else is refused, so viewers only ever decode a JPEG.
  if (bytes.byteLength < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) {
    throw new HttpError(400, "photo must be a JPEG");
  }
  return bytes;
}

/** Builds a Status from untrusted JSON, keeping only known fields. */
function parseStatus(raw: unknown): Status {
  if (!raw || typeof raw !== "object") throw new HttpError(400, "status is required");
  const s = raw as Record<string, unknown>;
  if (!ACTIVITIES.includes(s.activity as Activity)) throw new HttpError(400, "activity is invalid");
  return {
    activity: s.activity as Activity,
    todayFocusSeconds: int(s.todayFocusSeconds, "todayFocusSeconds", 0, 86_400),
    focusPercent: s.focusPercent == null ? null : int(s.focusPercent, "focusPercent", 0, 100),
  };
}

/** Reads at most MAX_BODY bytes; stops reading (and cancels the stream) as soon as a body is too big. */
async function readBody(request: Request): Promise<Record<string, unknown>> {
  const declared = Number(request.headers.get("content-length") ?? "0");
  if (declared > MAX_BODY) throw new HttpError(413, "body too large");
  if (!request.body) throw new HttpError(400, "body must be a JSON object");
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > MAX_BODY) {
      await reader.cancel();
      throw new HttpError(413, "body too large");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    const body = JSON.parse(new TextDecoder().decode(bytes));
    if (body && typeof body === "object" && !Array.isArray(body)) return body as Record<string, unknown>;
  } catch {}
  throw new HttpError(400, "body must be a JSON object");
}

const memberKey = (id: string) => `m:${id}`;
const photoKey = (id: string) => `p:${id}`;
const cheersKey = (id: string) => `c:${id}`;
/** When each sender last cheered this member, kept apart from the queue so delivery doesn't reset the limit. */
const cheerGapKey = (id: string) => `g:${id}`;

export class Room extends DurableObject<Env> {
  async presence(id: string, tok: string, memberName: string, newPhoto: Uint8Array | null | undefined,
                 status: Status): Promise<{ members: Member[]; cheers: Cheer[] }> {
    const live = await this.liveMembers();
    const tokenHash = await sha256(tok);
    const existing = live.get(id);
    if (existing && existing.tokenHash !== tokenHash) throw new HttpError(403, "token does not match");
    if (!existing && live.size >= MAX_MEMBERS) throw new HttpError(409, "room is full");

    let photoVersion = existing?.photoVersion ?? null;
    if (newPhoto === null) {
      await this.ctx.storage.delete(photoKey(id));
      photoVersion = null;
    } else if (newPhoto) {
      await this.ctx.storage.put(photoKey(id), newPhoto);
      photoVersion = (await sha256(newPhoto)).slice(0, 16);
    }
    const record: Stored = { id, name: memberName, photoVersion, status, updatedAt: Date.now(), tokenHash };
    await this.ctx.storage.put<Stored>(memberKey(id), record);
    live.set(id, record);
    const waiting = (await this.ctx.storage.get<Cheer[]>(cheersKey(id))) ?? [];
    if (waiting.length) await this.ctx.storage.delete(cheersKey(id));
    const now = Date.now();
    return {
      members: [...live.values()].map(({ tokenHash: _, ...member }) => member),
      cheers: waiting.filter((c) => now - c.at <= CHEER_TTL_MS && live.has(c.from)),
    };
  }

  /** Queues a cheer for another live member, delivered with their next presence update. */
  async cheer(from: string, tok: string, to: string, emoji: string): Promise<void> {
    await this.authorize(from, tok);
    if (from === to) throw new HttpError(400, "can't cheer yourself");
    if (!(await this.liveMembers()).has(to)) throw new HttpError(404, "no such member");
    const now = Date.now();
    const last = (await this.ctx.storage.get<Record<string, number>>(cheerGapKey(to))) ?? {};
    if (now - (last[from] ?? 0) < CHEER_GAP_MS) throw new HttpError(429, "too many cheers");
    const recent = Object.fromEntries(Object.entries(last).filter(([, at]) => now - at < CHEER_GAP_MS));
    recent[from] = now;
    const queue = ((await this.ctx.storage.get<Cheer[]>(cheersKey(to))) ?? []).filter((c) => now - c.at <= CHEER_TTL_MS);
    queue.push({ from, emoji, at: now });
    // One transaction (the object runs one request at a time; this keeps both writes together).
    await this.ctx.storage.put({ [cheerGapKey(to)]: recent, [cheersKey(to)]: queue.slice(-MAX_CHEERS) });
  }

  /** Drops everything a departed member left behind: their own inbox and limits, and cheers they sent. */
  private async forget(ids: string[]): Promise<void> {
    if (!ids.length) return;
    await this.ctx.storage.delete(ids.flatMap((id) => [memberKey(id), photoKey(id), cheersKey(id), cheerGapKey(id)]));
    const gone = new Set(ids);
    for (const [key, queue] of await this.ctx.storage.list<Cheer[]>({ prefix: "c:" })) {
      const kept = queue.filter((c) => !gone.has(c.from));
      if (kept.length !== queue.length) {
        if (kept.length) await this.ctx.storage.put(key, kept);
        else await this.ctx.storage.delete(key);
      }
    }
  }

  /** A member's photo, for another live member of the room. */
  async photo(viewerId: string, viewerToken: string, id: string): Promise<Uint8Array | null> {
    await this.authorize(viewerId, viewerToken);
    return (await this.ctx.storage.get<Uint8Array>(photoKey(id))) ?? null;
  }

  async leave(id: string, tok: string): Promise<void> {
    await this.authorize(id, tok);
    await this.forget([id]);
  }

  private async authorize(id: string, tok: string): Promise<void> {
    const existing = (await this.liveMembers()).get(id);
    if (!existing || existing.tokenHash !== (await sha256(tok))) throw new HttpError(403, "not a member");
  }

  /** Every member who reported within the expiry window. Expired members and their photos are
   *  deleted first, so they neither count toward the room limit nor keep their credentials. */
  private async liveMembers(): Promise<Map<string, Stored>> {
    const now = Date.now();
    const live = new Map<string, Stored>();
    const expired: string[] = [];
    for (const m of (await this.ctx.storage.list<Stored>({ prefix: "m:" })).values()) {
      if (now - m.updatedAt > EXPIRE_MS) expired.push(m.id);
      else live.set(m.id, m);
    }
    await this.forget(expired);
    return live;
  }
}

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);
  if (parts[0] !== "v1" || parts[1] !== "rooms" || !parts[2]) throw new HttpError(404, "not found");
  const code = parts[2].toLowerCase();
  if (!CODE.test(code)) throw new HttpError(400, "friend code is invalid");
  const room = env.ROOMS.get(env.ROOMS.idFromName(code));

  if (parts.length === 4 && parts[3] === "presence" && request.method === "POST") {
    const body = await readBody(request);
    const { members, cheers } = await room.presence(
      memberId(body.memberId), token(body.token), name(body.name), photo(body.photo), parseStatus(body.status));
    return json({ members, cheers, serverTime: Date.now() });
  }
  if (parts.length === 4 && parts[3] === "cheer" && request.method === "POST") {
    const body = await readBody(request);
    if (typeof body.emoji !== "string" || !CHEER_EMOJI.includes(body.emoji)) throw new HttpError(400, "emoji is invalid");
    await room.cheer(memberId(body.memberId), token(body.token), memberId(body.to), body.emoji);
    return new Response(null, { status: 204 });
  }
  if (parts.length === 6 && parts[3] === "members" && parts[5] === "photo" && request.method === "GET") {
    const auth = request.headers.get("authorization") ?? "";
    const bytes = await room.photo(
      memberId(request.headers.get("x-member-id")), token(auth.replace(/^Bearer /, "")), memberId(parts[4]));
    if (!bytes) throw new HttpError(404, "no photo");
    return new Response(bytes, { headers: { "content-type": "image/jpeg", "cache-control": "private, max-age=86400" } });
  }
  if (parts.length === 5 && parts[3] === "members" && request.method === "DELETE") {
    const auth = request.headers.get("authorization") ?? "";
    await room.leave(memberId(parts[4]), token(auth.replace(/^Bearer /, "")));
    return new Response(null, { status: 204 });
  }
  throw new HttpError(404, "not found");
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (error) {
      if (error instanceof HttpError) return json({ error: error.message }, error.status);
      // Errors thrown inside the Durable Object arrive as plain Errors with the message intact.
      const message = error instanceof Error ? error.message : "";
      const known: Record<string, number> = {
        "token does not match": 403, "not a member": 403, "room is full": 409,
        "can't cheer yourself": 400, "no such member": 404, "too many cheers": 429,
      };
      if (message in known) return json({ error: message }, known[message]);
      console.error(error);
      return json({ error: "internal error" }, 500);
    }
  },
} satisfies ExportedHandler<Env>;
