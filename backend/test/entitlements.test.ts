import { describe, expect, it } from "vitest";
import { EntitlementStore, KeyRing, hasRegion, issueToken, signToken, verifyToken, buildApi } from "../src/index.js";

const DAY = 864e5;

describe("entitlements (BE-8)", () => {
  it("grants the home region once and keeps it permanently", () => {
    const s = new EntitlementStore();
    s.grantHome("u1", "kerala");
    s.grantHome("u1", "tamil-nadu");
    expect(s.regions("u1", Date.now() + 400 * DAY)).toEqual([{ id: "kerala", exp: null }]);
  });
  it("day pass expires after 24h, trip after 7d, region never", () => {
    const s = new EntitlementStore();
    const t0 = 1_000_000;
    s.purchase("u", "a", "day", t0);
    s.purchase("u", "b", "trip", t0);
    s.purchase("u", "c", "region", t0);
    const ids = (t: number) => s.regions("u", t).map((r) => r.id).sort();
    expect(ids(t0 + DAY - 1)).toEqual(["a", "b", "c"]);
    expect(ids(t0 + DAY + 1)).toEqual(["b", "c"]);
    expect(ids(t0 + 7 * DAY + 1)).toEqual(["c"]);
  });
  it("a permanent grant is not downgraded by a later pass", () => {
    const s = new EntitlementStore();
    s.purchase("u", "a", "region");
    s.purchase("u", "a", "day");
    expect(s.regions("u")[0].exp).toBeNull();
  });
});

describe("JWT (BE-9)", () => {
  const store = new EntitlementStore();
  store.grantHome("u1", "kerala");
  const ring = KeyRing.generate("k1");

  it("round-trips and verifies offline with public keys only", () => {
    const tok = issueToken("u1", store, ring);
    const r = verifyToken(tok, ring.publicKeys());
    expect(r.ok && r.claims.sub).toBe("u1");
    expect(r.ok && hasRegion(r.claims, "kerala")).toBe(true);
    expect(r.ok && hasRegion(r.claims, "goa")).toBe(false);
  });
  it("clamps TTL to 30-90 days", () => {
    const now = 1_700_000_000_000;
    const exp = (days: number) => {
      const r = verifyToken(issueToken("u1", store, ring, days, now), ring.publicKeys(), now);
      return r.ok ? (r.claims.exp - r.claims.iat) / 86400 : -1;
    };
    expect(exp(1)).toBe(30);
    expect(exp(365)).toBe(90);
  });
  it("rejects tampered, expired and unknown-key tokens", () => {
    const tok = issueToken("u1", store, ring, 60, 0);
    const [h, , s] = tok.split(".");
    const forged = `${h}.${Buffer.from(JSON.stringify({ sub: "u1", iat: 0, exp: 9e9, regions: [{ id: "goa", exp: null }] })).toString("base64url")}.${s}`;
    expect(verifyToken(forged, ring.publicKeys(), 0)).toEqual({ ok: false, reason: "bad_signature" });
    expect(verifyToken(tok, ring.publicKeys(), 61 * DAY)).toEqual({ ok: false, reason: "expired" });
    expect(verifyToken(tok, KeyRing.generate("other").publicKeys())).toEqual({ ok: false, reason: "unknown_key" });
    expect(verifyToken("garbage", ring.publicKeys())).toEqual({ ok: false, reason: "malformed" });
  });
  it("survives key rotation until the old key is retired", () => {
    const r = KeyRing.generate("k1");
    const old = issueToken("u1", store, r);
    r.rotate("k2");
    expect(verifyToken(old, r.publicKeys()).ok).toBe(true);
    expect(verifyToken(issueToken("u1", store, r), r.publicKeys()).ok).toBe(true);
    r.retire("k1");
    expect(verifyToken(old, r.publicKeys())).toEqual({ ok: false, reason: "unknown_key" });
  });
  it("signToken output is accepted only with matching kid", () => {
    const tok = signToken({ sub: "x", iat: 0, exp: 9e9, regions: [] }, ring);
    expect(verifyToken(tok, { k1: ring.publicKeys().k1 }).ok).toBe(true);
  });
});

describe("API", () => {
  it("signup -> purchase -> token carries both regions; auth required", async () => {
    const { app, ring } = buildApi();
    const h = { "x-user-id": "u9" };
    expect((await app.inject({ method: "GET", url: "/entitlements/token" })).statusCode).toBe(401);
    await app.inject({ method: "POST", url: "/signup", headers: h, payload: { homeRegion: "kerala" } });
    const bad = await app.inject({ method: "POST", url: "/purchases", headers: h, payload: { regionId: "nilgiris", product: "nope" } });
    expect(bad.statusCode).toBe(400);
    await app.inject({ method: "POST", url: "/purchases", headers: h, payload: { regionId: "nilgiris", product: "trip" } });
    const { token } = (await app.inject({ method: "GET", url: "/entitlements/token", headers: h })).json();
    const jwks = (await app.inject({ method: "GET", url: "/.well-known/jwks" })).json();
    const r = verifyToken(token, jwks);
    expect(r.ok && r.claims.regions.map((x) => x.id).sort()).toEqual(["kerala", "nilgiris"]);
    expect(jwks).toEqual(ring.publicKeys());
  });
});
