export type Product = "day" | "trip" | "region";

export interface Grant {
  userId: string;
  regionId: string;
  kind: Product | "home";
  expiresAt: number | null;
}

const DAY_MS = 864e5;
const DURATION: Record<Product, number | null> = { day: DAY_MS, trip: 7 * DAY_MS, region: null };

export class EntitlementStore {
  private grants: Grant[] = [];

  grantHome(userId: string, regionId: string): Grant {
    const existing = this.grants.find((g) => g.userId === userId && g.kind === "home");
    if (existing) return existing;
    const g: Grant = { userId, regionId, kind: "home", expiresAt: null };
    this.grants.push(g);
    return g;
  }

  purchase(userId: string, regionId: string, product: Product, now = Date.now()): Grant {
    const d = DURATION[product];
    const g: Grant = { userId, regionId, kind: product, expiresAt: d === null ? null : now + d };
    this.grants.push(g);
    return g;
  }

  active(userId: string, now = Date.now()): Grant[] {
    return this.grants.filter((g) => g.userId === userId && (g.expiresAt === null || g.expiresAt > now));
  }

  /** Per region, the longest-lived active grant (null expiry = permanent). */
  regions(userId: string, now = Date.now()): { id: string; exp: number | null }[] {
    const best = new Map<string, number | null>();
    for (const g of this.active(userId, now)) {
      const cur = best.get(g.regionId);
      if (cur === null) continue;
      best.set(g.regionId, g.expiresAt === null || cur === undefined ? g.expiresAt : Math.max(cur, g.expiresAt));
    }
    return [...best].map(([id, exp]) => ({ id, exp }));
  }
}
