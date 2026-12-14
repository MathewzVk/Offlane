import { createPublicKey, generateKeyPairSync, sign, verify, type KeyObject } from "node:crypto";
import type { EntitlementStore } from "./entitlements.js";

const b64 = (b: Buffer | string) => Buffer.from(b).toString("base64url");
const MIN_TTL_DAYS = 30;
const MAX_TTL_DAYS = 90;

export interface Claims {
  sub: string;
  iat: number;
  exp: number;
  regions: { id: string; exp: number | null }[];
}

export class KeyRing {
  private keys = new Map<string, { priv?: KeyObject; pub: KeyObject }>();
  private currentKid = "";

  static generate(kid = "k1"): KeyRing {
    const r = new KeyRing();
    r.rotate(kid);
    return r;
  }

  /** Adds a new signing key; previous public keys stay verifiable until retired. */
  rotate(kid: string): void {
    const { privateKey, publicKey } = generateKeyPairSync("ed25519");
    this.keys.set(kid, { priv: privateKey, pub: publicKey });
    this.currentKid = kid;
  }

  retire(kid: string): void {
    if (kid === this.currentKid) throw new Error("Cannot retire the current key");
    this.keys.delete(kid);
  }

  get current() {
    return { kid: this.currentKid, priv: this.keys.get(this.currentKid)!.priv! };
  }

  publicKeys(): Record<string, string> {
    return Object.fromEntries([...this.keys].map(([k, v]) => [k, v.pub.export({ type: "spki", format: "pem" }) as string]));
  }
}

export function signToken(claims: Claims, ring: KeyRing): string {
  const { kid, priv } = ring.current;
  const head = b64(JSON.stringify({ alg: "EdDSA", typ: "JWT", kid }));
  const body = b64(JSON.stringify(claims));
  return `${head}.${body}.${b64(sign(null, Buffer.from(`${head}.${body}`), priv))}`;
}

export function issueToken(userId: string, store: EntitlementStore, ring: KeyRing, ttlDays = 60, nowMs = Date.now()): string {
  const days = Math.min(MAX_TTL_DAYS, Math.max(MIN_TTL_DAYS, ttlDays));
  const iat = Math.floor(nowMs / 1000);
  return signToken({ sub: userId, iat, exp: iat + days * 86400, regions: store.regions(userId, nowMs) }, ring);
}

export type VerifyResult = { ok: true; claims: Claims } | { ok: false; reason: "malformed" | "unknown_key" | "bad_signature" | "expired" };

/** Mirrors the client-side check: pure and offline given the public keys. */
export function verifyToken(token: string, publicKeysPem: Record<string, string>, nowMs = Date.now()): VerifyResult {
  const parts = token.split(".");
  if (parts.length !== 3) return { ok: false, reason: "malformed" };
  try {
    const head = JSON.parse(Buffer.from(parts[0], "base64url").toString());
    const pem = publicKeysPem[head.kid];
    if (head.alg !== "EdDSA" || !pem) return { ok: false, reason: "unknown_key" };
    if (!verify(null, Buffer.from(`${parts[0]}.${parts[1]}`), createPublicKey(pem), Buffer.from(parts[2], "base64url")))
      return { ok: false, reason: "bad_signature" };
    const claims = JSON.parse(Buffer.from(parts[1], "base64url").toString()) as Claims;
    if (claims.exp * 1000 <= nowMs) return { ok: false, reason: "expired" };
    return { ok: true, claims };
  } catch {
    return { ok: false, reason: "malformed" };
  }
}

export function hasRegion(claims: Claims, regionId: string, nowMs = Date.now()): boolean {
  return claims.regions.some((r) => r.id === regionId && (r.exp === null || r.exp > nowMs));
}
