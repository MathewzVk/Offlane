import { booleanPointInPolygon, along, length, point } from "@turf/turf";
import { createHash } from "node:crypto";
import type { Region, Route } from "./types.js";

export interface RegionInfo {
  id: string;
  name: string;
  state?: string;
}

export interface DistrictCrossing extends RegionInfo {
  approxKm: number;
}

const SAMPLE_KM = 0.25;

export class RegionCatalog {
  private regions = new Map<string, Region & { properties: RegionInfo }>();

  constructor(features: Region[], readonly version = "1") {
    for (const f of features) {
      const p = f.properties as Partial<RegionInfo> | null;
      if (!p?.id || !p.name) throw new Error("every region needs properties.id and properties.name");
      if (this.regions.has(p.id)) throw new Error(`duplicate region id ${p.id}`);
      this.regions.set(p.id, f as Region & { properties: RegionInfo });
    }
  }

  list(): RegionInfo[] {
    return [...this.regions.values()].map(({ properties: { id, name, state } }) => ({ id, name, state }));
  }

  get(id: string) {
    return this.regions.get(id);
  }

  regionForPoint(lng: number, lat: number): RegionInfo | null {
    const p = point([lng, lat]);
    for (const r of this.regions.values()) if (booleanPointInPolygon(p, r)) return this.info(r.properties);
    return null;
  }

  /** Regions the route passes through, in travel order, with approximate distance in each. */
  regionsCrossed(route: Route): DistrictCrossing[] {
    const km = length(route, { units: "kilometers" });
    const out = new Map<string, DistrictCrossing>();
    const add = (r: RegionInfo | null, d: number) => {
      if (!r) return;
      const cur = out.get(r.id);
      if (cur) cur.approxKm += d;
      else out.set(r.id, { ...r, approxKm: d });
    };
    for (let d = 0; d < km; d += SAMPLE_KM) {
      const [lng, lat] = along(route, d, { units: "kilometers" }).geometry.coordinates;
      add(this.regionForPoint(lng, lat), Math.min(SAMPLE_KM, km - d));
    }
    const last = route.geometry.coordinates.at(-1)!;
    add(this.regionForPoint(last[0], last[1]), 0);
    return [...out.values()].map((c) => ({ ...c, approxKm: Math.round(c.approxKm * 10) / 10 }));
  }

  /** Cache key for a region pack; changes when the catalog version changes. */
  packHash(id: string): string {
    return createHash("sha256").update(`region:${id}:${this.version}`).digest("hex");
  }

  private info({ id, name, state }: RegionInfo): RegionInfo {
    return { id, name, state };
  }
}
