import Fastify from "fastify";
import { buildPack, buildRegionPack, estimateRouteAccurate, validateRoute, type PackDeps } from "./build.js";
import { EntitlementStore, type Product } from "./entitlements.js";
import { KeyRing, issueToken } from "./jwt.js";
import { RouteTooLongError, UnsupportedLocationError, type CellCatalog } from "./cells.js";
import { RoutingError, validateWaypoints, type RoutingClient } from "./routing.js";
import { registerPackRoutes } from "./serve.js";

const PRODUCTS: Product[] = ["day", "trip", "region"];

export function buildApi(store = new EntitlementStore(), ring = KeyRing.generate(), packs?: PackDeps, catalog?: CellCatalog, routing?: RoutingClient) {
  const app = Fastify({ bodyLimit: 5 * 1024 * 1024 });

  app.addHook("onRequest", async (req, reply) => {
    if (req.url.startsWith("/.well-known/") || (req.method === "GET" && req.url.startsWith("/packs/"))) return;
    if (!req.headers["x-user-id"]) return reply.code(401).send({ error: "missing user" });
  });

  const uid = (h: Record<string, unknown>) => String(h["x-user-id"]);

  /** The cells a route crosses, each marked with whether this rider has unlocked it. */
  const crossingsFor = (route: ReturnType<typeof validateRoute>, userId: string) => {
    const owned = new Set(store.regions(userId).map((r) => r.id));
    return catalog!.regionsCrossed(route).map((c) => ({ ...c, owned: owned.has(c.id) }));
  };

  const routeError = (e: unknown) => {
    if (e instanceof RouteTooLongError || e instanceof UnsupportedLocationError) return { status: 400, error: e.message };
    return null;
  };

  app.get("/.well-known/jwks", async () => ring.publicKeys());

  app.post<{ Body: { homeRegion?: string; lng?: number; lat?: number } }>("/signup", async (req, reply) => {
    const { homeRegion, lng, lat } = req.body ?? {};
    if (!catalog) {
      if (!homeRegion) return reply.code(400).send({ error: "homeRegion required" });
      return store.grantHome(uid(req.headers), homeRegion);
    }
    if (typeof lng !== "number" || typeof lat !== "number") return reply.code(400).send({ error: "lng and lat required" });
    try {
      const cell = catalog.regionForPoint(lng, lat);
      const grant = store.grantHome(uid(req.headers), cell.id);
      const home = catalog.info(grant.regionId);
      return { ...grant, regionId: home.id, name: home.name, lng: home.lng, lat: home.lat };
    } catch (e) {
      if (e instanceof UnsupportedLocationError) return reply.code(422).send({ error: e.message });
      throw e;
    }
  });

  app.post<{ Body: { regionId: string; product: Product } }>("/purchases", async (req, reply) => {
    const { regionId, product } = req.body ?? {};
    if (!regionId || !PRODUCTS.includes(product)) return reply.code(400).send({ error: "regionId and valid product required" });
    if (catalog && !catalog.valid(regionId)) return reply.code(400).send({ error: "unknown area" });
    return store.purchase(uid(req.headers), regionId, product);
  });

  app.get("/entitlements/token", async (req) => ({ token: issueToken(uid(req.headers), store, ring) }));

  app.get("/entitlements/restore", async (req) => ({ regions: store.regions(uid(req.headers)) }));

  if (routing) {
    app.post<{ Body: { waypoints?: unknown; costing?: string } }>("/routes/plan", async (req, reply) => {
      try {
        const planned = await routing.route(validateWaypoints(req.body?.waypoints), req.body?.costing);
        if (catalog) catalog.regionsCrossed(planned.route);
        return { route: planned.route, distanceKm: planned.distanceKm, durationMin: Math.round(planned.durationSec / 60) };
      } catch (e) {
        if (e instanceof RoutingError) return reply.code(e.status).send({ error: e.message });
        const r = routeError(e);
        if (r) return reply.code(r.status).send({ error: r.error });
        throw e;
      }
    });
  }

  if (packs) {
    registerPackRoutes(app, packs.store);

    app.post<{ Body: { route: unknown } }>("/packs/estimate", async (req, reply) => {
      try {
        return { bytes: await estimateRouteAccurate(validateRoute(req.body?.route), packs) };
      } catch (e) {
        return reply.code(400).send({ error: (e as Error).message });
      }
    });

    app.post<{ Body: { route: unknown } }>("/packs", async (req, reply) => {
      let route;
      try {
        route = validateRoute(req.body?.route);
      } catch (e) {
        return reply.code(400).send({ error: (e as Error).message });
      }
      if (catalog) {
        try {
          const locked = crossingsFor(route, uid(req.headers)).filter((c) => !c.owned);
          if (locked.length) return reply.code(403).send({ error: "Unlock these areas first", needsUnlock: locked });
        } catch (e) {
          const r = routeError(e);
          if (r) return reply.code(r.status).send({ error: r.error });
          throw e;
        }
      }
      const { routeHash, cached, manifest } = await buildPack(route, packs);
      return { routeHash, cached, manifest, urls: packs.store.urls(routeHash, manifest) };
    });
  }

  if (catalog) {
    app.post<{ Body: { route: unknown } }>("/routes/regions", async (req, reply) => {
      let route;
      try {
        route = validateRoute(req.body?.route);
      } catch (e) {
        return reply.code(400).send({ error: (e as Error).message });
      }
      try {
        const crossings = crossingsFor(route, uid(req.headers));
        return { crossings, needsUnlock: crossings.filter((c) => !c.owned).map((c) => c.id) };
      } catch (e) {
        const r = routeError(e);
        if (r) return reply.code(r.status).send({ error: r.error });
        throw e;
      }
    });

    if (packs)
      app.post<{ Params: { id: string } }>("/regions/:id/pack", async (req, reply) => {
        if (!catalog.valid(req.params.id)) return reply.code(404).send({ error: "unknown area" });
        if (!store.regions(uid(req.headers)).some((r) => r.id === req.params.id)) return reply.code(403).send({ error: "Unlock this area first" });
        const { routeHash, cached, manifest } = await buildRegionPack(req.params.id, catalog, packs);
        return { routeHash, cached, manifest, urls: packs.store.urls(routeHash, manifest) };
      });
  }

  return { app, store, ring };
}
