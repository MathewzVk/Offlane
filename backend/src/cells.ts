import { along, length } from "@turf/turf";
import { cellArea, cellToBoundary, cellToLatLng, getResolution, isPentagon, isValidCell, latLngToCell } from "h3-js";
import { createHash } from "node:crypto";
import type { Region, Route } from "./types.js";

/** H3 resolution 4: hexagons of about 1,700 km2, roughly 45 km across. A pack for one cell is a few MB. */
export const CELL_RESOLUTION = 4;
const SAMPLE_KM = 2;

export interface CellInfo {
  id: string;
  name: string;
  lng: number;
  lat: number;
}

export interface Crossing extends CellInfo {
  approxKm: number;
}

export class RouteTooLongError extends Error {
  constructor(readonly cells: number, readonly max: number) {
    super(`This route crosses ${cells} areas; the limit is ${max}.`);
  }
}

export class UnsupportedLocationError extends Error {}

export interface CellCatalogOptions {
  /** Optional human name for a place, such as a district; used to label cells. */
  label?: (lng: number, lat: number) => string | undefined;
  /** Changing this invalidates cached cell packs. */
  version?: string;
  maxRouteCells?: number;
}

/**
 * The world is cut into equal hexagons. A rider's GPS fix picks their free home cell, and a route needs every
 * cell it crosses. No per-country boundary data is needed.
 */
export class CellCatalog {
  readonly version: string;
  readonly maxRouteCells: number;

  constructor(private o: CellCatalogOptions = {}) {
    this.version = o.version ?? "1";
    this.maxRouteCells = o.maxRouteCells ?? 40;
  }

  valid(id: string): boolean {
    try {
      return isValidCell(id) && getResolution(id) === CELL_RESOLUTION && !this.crossesAntimeridian(id);
    } catch {
      return false;
    }
  }

  private crossesAntimeridian(id: string): boolean {
    const lngs = cellToBoundary(id, true).map((p) => p[0]);
    return Math.max(...lngs) - Math.min(...lngs) > 180;
  }

  info(id: string): CellInfo {
    const [lat, lng] = cellToLatLng(id);
    const label = this.o.label?.(lng, lat);
    return { id, lng, lat, name: label ? `${label} area` : `Area near ${Math.abs(lat).toFixed(1)}°${lat >= 0 ? "N" : "S"} ${Math.abs(lng).toFixed(1)}°${lng >= 0 ? "E" : "W"}` };
  }

  /** The cell containing a GPS fix. */
  regionForPoint(lng: number, lat: number): CellInfo {
    if (!Number.isFinite(lng) || !Number.isFinite(lat) || Math.abs(lat) > 85 || Math.abs(lng) > 180) throw new UnsupportedLocationError("Location is not supported");
    const id = latLngToCell(lat, lng, CELL_RESOLUTION);
    if (!this.valid(id)) throw new UnsupportedLocationError("Locations on the 180th meridian are not supported yet");
    return this.info(id);
  }

  /** The cell as a polygon, ready to be used as an extract region. */
  get(id: string): (Region & { properties: CellInfo }) | undefined {
    if (!this.valid(id)) return undefined;
    const ring = cellToBoundary(id, true);
    const [a, b] = [ring[0], ring[ring.length - 1]];
    if (a[0] !== b[0] || a[1] !== b[1]) ring.push(ring[0]);
    return { type: "Feature", properties: this.info(id), geometry: { type: "Polygon", coordinates: [ring] } };
  }

  areaKm2(id: string): number {
    return cellArea(id, "km2");
  }

  isPentagon(id: string): boolean {
    return isPentagon(id);
  }

  /** Cells the route passes through, in travel order, with the approximate distance in each. */
  regionsCrossed(route: Route): Crossing[] {
    const km = length(route, { units: "kilometers" });
    const out = new Map<string, Crossing>();
    const add = (lng: number, lat: number, d: number) => {
      const id = latLngToCell(lat, lng, CELL_RESOLUTION);
      const cur = out.get(id);
      if (cur) cur.approxKm += d;
      else {
        out.set(id, { ...this.info(id), approxKm: d });
        if (out.size > this.maxRouteCells) throw new RouteTooLongError(out.size, this.maxRouteCells);
      }
    };
    for (let d = 0; d < km; d += SAMPLE_KM) {
      const [lng, lat] = along(route, d, { units: "kilometers" }).geometry.coordinates;
      add(lng, lat, Math.min(SAMPLE_KM, km - d));
    }
    const last = route.geometry.coordinates.at(-1)!;
    add(last[0], last[1], 0);
    for (const c of out.values()) {
      if (!this.valid(c.id)) throw new UnsupportedLocationError("Routes across the 180th meridian are not supported yet");
      c.approxKm = Math.round(c.approxKm * 10) / 10;
    }
    return [...out.values()];
  }

  /** Cache key for a cell pack; changes with the catalog version. */
  packHash(id: string): string {
    return createHash("sha256").update(`cell:${id}:${this.version}`).digest("hex");
  }
}
