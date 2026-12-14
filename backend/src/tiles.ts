import { along, length, bbox, booleanIntersects, bboxPolygon } from "@turf/turf";
import type { Region, Route, TileId } from "./types.js";

export function lngLatToTile(lng: number, lat: number, z: number): TileId {
  const n = 2 ** z;
  const latR = (lat * Math.PI) / 180;
  const x = Math.floor(((lng + 180) / 360) * n);
  const y = Math.floor(((1 - Math.log(Math.tan(latR) + 1 / Math.cos(latR)) / Math.PI) / 2) * n);
  return { z, x: Math.min(n - 1, Math.max(0, x)), y: Math.min(n - 1, Math.max(0, y)) };
}

export function tileBounds({ z, x, y }: TileId): [number, number, number, number] {
  const n = 2 ** z;
  const lng = (i: number) => (i / n) * 360 - 180;
  const lat = (j: number) => (Math.atan(Math.sinh(Math.PI * (1 - (2 * j) / n))) * 180) / Math.PI;
  return [lng(x), lat(y + 1), lng(x + 1), lat(y)];
}

const key = (t: TileId) => `${t.z}/${t.x}/${t.y}`;

export function tilesAlongRoute(route: Route, z: number): TileId[] {
  const km = length(route, { units: "kilometers" });
  const tileKm = (40075 * Math.cos((route.geometry.coordinates[0][1] * Math.PI) / 180)) / 2 ** z;
  const step = Math.max(tileKm / 8, 0.005);
  const seen = new Map<string, TileId>();
  const add = (lng: number, lat: number) => {
    const t = lngLatToTile(lng, lat, z);
    seen.set(key(t), t);
  };
  for (let d = 0; d < km; d += step) add(...(along(route, d, { units: "kilometers" }).geometry.coordinates as [number, number]));
  const last = route.geometry.coordinates.at(-1)!;
  add(last[0], last[1]);
  return [...seen.values()];
}

export function tilesInRegion(region: Region, z: number): TileId[] {
  const [w, s, e, n] = bbox(region);
  const a = lngLatToTile(w, n, z);
  const b = lngLatToTile(e, s, z);
  const out: TileId[] = [];
  for (let x = a.x; x <= b.x; x++)
    for (let y = a.y; y <= b.y; y++) {
      const t = { z, x, y };
      if (booleanIntersects(bboxPolygon(tileBounds(t)), region)) out.push(t);
    }
  return out;
}

export function countTiles(region: Region, minZ: number, maxZ: number): number {
  let n = 0;
  for (let z = minZ; z <= maxZ; z++) n += tilesInRegion(region, z).length;
  return n;
}
