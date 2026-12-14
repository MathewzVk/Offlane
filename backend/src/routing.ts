import type { Route } from "./types.js";

export type LngLat = [number, number];

export class RoutingError extends Error {
  constructor(message: string, readonly status = 422) {
    super(message);
  }
}

export interface PlannedRoute {
  route: Route;
  distanceKm: number;
  durationSec: number;
}

export interface RoutingClient {
  route(waypoints: LngLat[], costing?: string): Promise<PlannedRoute>;
}

/** Decodes a Valhalla polyline (precision 6) into [lng, lat] pairs. */
export function decodePolyline6(encoded: string): LngLat[] {
  const out: LngLat[] = [];
  let i = 0;
  let lat = 0;
  let lng = 0;
  const next = () => {
    let result = 0;
    let shift = 0;
    let b: number;
    do {
      b = encoded.charCodeAt(i++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    return result & 1 ? ~(result >> 1) : result >> 1;
  };
  while (i < encoded.length) {
    lat += next();
    lng += next();
    out.push([lng / 1e6, lat / 1e6]);
  }
  return out;
}

export const COSTINGS = ["motorcycle", "auto", "bicycle", "pedestrian"] as const;

export function validateWaypoints(input: unknown): LngLat[] {
  const w = input as unknown[];
  const ok =
    Array.isArray(w) &&
    w.length >= 2 &&
    w.length <= 25 &&
    w.every((p) => Array.isArray(p) && p.length === 2 && p.every((n) => typeof n === "number" && Number.isFinite(n)) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 85);
  if (!ok) throw new RoutingError("waypoints must be 2 to 25 [lng, lat] pairs", 400);
  return w as LngLat[];
}

/**
 * Motorcycle routes favour scenic roads over fast ones. Valhalla's motorcycle costing already rewards curvy edges;
 * `use_highways: 0` stops motorways from winning on speed alone. Measured on three routes around Munich, it took
 * the main-road share (motorway, trunk, primary) from 71-97% down to 13-50%, and nearly doubled the turning per
 * kilometre. `use_trails`, `use_distance` and `top_speed` made little or no difference, so they are left alone.
 */
export const SCENIC_COSTING_OPTIONS: Record<string, Record<string, number>> = {
  motorcycle: { use_highways: 0 },
};

/** Road-following routes from a Valhalla server. */
export class ValhallaClient implements RoutingClient {
  constructor(
    private baseUrl: string,
    private fetchFn: typeof fetch = fetch,
    private costingOptions: Record<string, Record<string, number>> = SCENIC_COSTING_OPTIONS,
  ) {}

  async route(waypoints: LngLat[], costing = "motorcycle"): Promise<PlannedRoute> {
    if (!(COSTINGS as readonly string[]).includes(costing)) throw new RoutingError("unknown costing", 400);
    let res: Response;
    try {
      res = await this.fetchFn(new URL("route", this.baseUrl.endsWith("/") ? this.baseUrl : `${this.baseUrl}/`), {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({
          locations: waypoints.map(([lon, lat], i) => ({ lat, lon, type: i === 0 || i === waypoints.length - 1 ? "break" : "through" })),
          costing,
          ...(this.costingOptions[costing] ? { costing_options: { [costing]: this.costingOptions[costing] } } : {}),
          directions_options: { units: "kilometers" },
        }),
        signal: AbortSignal.timeout(30_000),
      });
    } catch {
      throw new RoutingError("The routing service is not reachable", 503);
    }
    const body = (await res.json().catch(() => ({}))) as { error?: string; trip?: { legs: { shape: string }[]; summary: { length: number; time: number } } };
    if (!res.ok || !body.trip) throw new RoutingError(body.error ? `No route found: ${body.error}` : "No route found", res.status >= 500 ? 502 : 422);
    const coordinates: LngLat[] = [];
    for (const leg of body.trip.legs) {
      const pts = decodePolyline6(leg.shape);
      coordinates.push(...(coordinates.length ? pts.slice(1) : pts));
    }
    return {
      route: { type: "Feature", properties: { source: "valhalla", costing }, geometry: { type: "LineString", coordinates } },
      distanceKm: body.trip.summary.length,
      durationSec: body.trip.summary.time,
    };
  }
}
