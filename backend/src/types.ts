import type { Feature, LineString, Polygon, MultiPolygon } from "geojson";

export type Route = Feature<LineString>;
export type Region = Feature<Polygon | MultiPolygon>;

export interface Tier {
  name: "core" | "mid" | "routing";
  bufferKm: number;
  minZoom?: number;
  maxZoom?: number;
}

export const TIERS: readonly Tier[] = [
  { name: "core", bufferKm: 1.5, minZoom: 11, maxZoom: 14 },
  { name: "mid", bufferKm: 5, minZoom: 6, maxZoom: 10 },
  { name: "routing", bufferKm: 10 },
];

export interface TileId {
  z: number;
  x: number;
  y: number;
}
