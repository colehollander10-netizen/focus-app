// End-to-end check against a running relay: `npm run dev` in one shell, then `npm run e2e`.
// RELAY_URL overrides the default local address.
import assert from "node:assert/strict";
import { randomUUID, randomBytes } from "node:crypto";

const base = process.env.RELAY_URL ?? "http://127.0.0.1:8787";
const newCode = () => `test-${randomBytes(4).toString("hex")}-${randomBytes(4).toString("hex")}`;
const code = newCode();
const member = (name) => ({ memberId: randomUUID(), token: randomBytes(24).toString("hex"), name });
// A tiny valid-looking JPEG: the relay checks the FF D8 FF header and the size.
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), randomBytes(2000)]).toString("base64");
const a = member("Cole");
const b = member("Yambo");
const status = (over = {}) => ({ activity: "focusing", todayFocusSeconds: 3000, focusPercent: 91, ...over });
const post = (who, s, room = code) => fetch(`${base}/v1/rooms/${room}/presence`, {
  method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ ...who, status: s }),
});

let r = await post({ ...a, photo: jpeg }, status());
assert.equal(r.status, 200);
assert.equal((await r.json()).members.length, 1);

r = await post(b, status({ activity: "onBreak", focusPercent: null }));
assert.equal(r.status, 200);
const { members, serverTime } = await r.json();
assert.equal(typeof serverTime, "number");
assert.equal(members.length, 2);
const cole = members.find((m) => m.name === "Cole");
assert.match(cole.photoVersion, /^[0-9a-f]{16}$/);
assert.equal(members.find((m) => m.name === "Yambo").photoVersion, null);

// Members can fetch each other's photo; outsiders can't. Later updates without a photo keep it.
const photoURL = `${base}/v1/rooms/${code}/members/${a.memberId}/photo`;
r = await fetch(photoURL, { headers: { "x-member-id": b.memberId, authorization: `Bearer ${b.token}` } });
assert.equal(r.status, 200);
assert.equal(r.headers.get("content-type"), "image/jpeg");
assert.equal(Buffer.from(await r.arrayBuffer()).toString("base64"), jpeg);
r = await fetch(photoURL, { headers: { "x-member-id": randomUUID(), authorization: `Bearer ${randomBytes(24).toString("hex")}` } });
assert.equal(r.status, 403);
r = await post(a, status());
assert.equal((await r.json()).members.find((m) => m.name === "Cole").photoVersion, cole.photoVersion);
assert.deepEqual(Object.keys(cole.status).sort(), ["activity", "focusPercent", "todayFocusSeconds"]);
assert.ok(!("tokenHash" in cole), "token hash must never leave the server");

// Unknown fields are dropped, not stored.
r = await post(a, { ...status(), task: "secret", apps: ["x.com"] });
assert.equal(r.status, 200);
assert.ok(!("task" in (await r.json()).members.find((m) => m.name === "Cole").status));

// Someone with the code but the wrong token can't overwrite a member.
r = await post({ ...a, token: randomBytes(24).toString("hex"), name: "Impostor" }, status());
assert.equal(r.status, 403);

// Validation.
assert.equal((await post(a, status({ activity: "nap" }))).status, 400);
assert.equal((await post(a, status({ focusPercent: 140 }))).status, 400);
assert.equal((await post({ ...a, name: "x".repeat(40) }, status())).status, 400);
assert.equal((await post({ ...a, photo: Buffer.from("<svg/>").toString("base64") }, status())).status, 400);
assert.equal((await post({ ...a, photo: "not base64!!" }, status())).status, 400);
assert.equal((await post({ ...a, photo: Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), randomBytes(17000)]).toString("base64") }, status())).status, 413);
assert.equal((await fetch(`${base}/v1/rooms/short/presence`, { method: "POST", body: "{}" })).status, 400);
assert.equal((await post({ ...a, name: "y".repeat(30000) }, status())).status, 413);

// An empty photo removes it.
r = await post({ ...a, photo: "" }, status());
assert.equal((await r.json()).members.find((m) => m.name === "Cole").photoVersion, null);
assert.equal((await fetch(`${base}/v1/rooms/${code}`)).status, 404, "there is no read endpoint");

// Cheers: only members can send them, only from the fixed emoji set, only to a live member, once per
// 30 s per pair. The recipient gets each cheer once, in their next presence reply; nobody else sees it.
const cheer = (who, to, emoji, room = code) => fetch(`${base}/v1/rooms/${room}/cheer`, {
  method: "POST", headers: { "content-type": "application/json" },
  body: JSON.stringify({ memberId: who.memberId, token: who.token, to: to.memberId, emoji }),
});
assert.equal((await cheer(b, a, "🔥")).status, 204);
assert.equal((await cheer(b, a, "👏")).status, 429, "one cheer per 30 s per pair");
assert.equal((await cheer(a, b, "hello")).status, 400, "free text is refused");
assert.equal((await cheer(a, a, "🎉")).status, 400, "no cheering yourself");
assert.equal((await cheer({ ...a, token: randomBytes(24).toString("hex") }, b, "🎉")).status, 403);
assert.equal((await cheer(member("Outsider"), a, "🎉")).status, 403);
assert.equal((await cheer(a, member("Ghost"), "🎉")).status, 404);
r = await post(b, status());
assert.deepEqual((await r.json()).cheers, [], "cheers go only to their recipient");
r = await post(a, status());
const got = (await r.json()).cheers;
assert.equal(got.length, 1);
assert.equal(got[0].from, b.memberId);
assert.equal(got[0].emoji, "🔥");
r = await post(a, status());
assert.deepEqual((await r.json()).cheers, [], "each cheer is delivered once");
assert.equal((await cheer(b, a, "👏")).status, 429, "delivery doesn't reset the 30 s limit");

// A room holds 16 members.
const full = newCode();
for (let i = 0; i < 16; i++) assert.equal((await post(member(`M${i}`), status(), full)).status, 200);
assert.equal((await post(member("Seventeen"), status(), full)).status, 409);

// Leaving removes the member, and only with the member's own token.
r = await fetch(`${base}/v1/rooms/${code}/members/${b.memberId}`, { method: "DELETE", headers: { authorization: `Bearer ${a.token}` } });
assert.equal(r.status, 403);
assert.equal((await cheer(a, b, "🎉")).status, 204);
const c = member("Casey");
assert.equal((await post(c, status())).status, 200);
assert.equal((await cheer(b, c, "💪")).status, 204);
r = await fetch(`${base}/v1/rooms/${code}/members/${b.memberId}`, { method: "DELETE", headers: { authorization: `Bearer ${b.token}` } });
assert.equal(r.status, 204);
r = await post(c, status());
assert.deepEqual((await r.json()).cheers, [], "leaving takes back cheers the member sent");
await fetch(`${base}/v1/rooms/${code}/members/${c.memberId}`, { method: "DELETE", headers: { authorization: `Bearer ${c.token}` } });
r = await post(a, status());
assert.deepEqual((await r.json()).members.map((m) => m.name), ["Cole"]);

console.log(`relay e2e passed against ${base}`);
