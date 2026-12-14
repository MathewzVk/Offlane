import { join } from "node:path";
import { LocalStorage, type PackStorage } from "./storage.js";
import type { Manifest } from "./manifest.js";

export interface BuiltPack {
  manifest: Manifest;
  files: string[];
  cleanup?: () => Promise<void>;
}

export interface PublishInput {
  routeHash: string;
  build: () => Promise<BuiltPack>;
}

export interface PublishResult {
  manifest: Manifest;
  cached: boolean;
}

export class PackStore {
  readonly storage: PackStorage;

  constructor(storage: string | PackStorage, private now: () => number = Date.now) {
    this.storage = typeof storage === "string" ? new LocalStorage(storage) : storage;
  }

  /** Set only when the API itself serves pack files (local mode); a CDN-backed storage returns undefined. */
  get local(): LocalStorage | undefined {
    return this.storage instanceof LocalStorage ? this.storage : undefined;
  }

  get root(): string {
    return this.local?.root ?? "";
  }

  dir(routeHash: string): string {
    if (!this.local) throw new Error("dir() is only available for local storage");
    return this.local.dir(routeHash);
  }

  getManifest(routeHash: string): Promise<Manifest | null> {
    return this.storage.getManifest(routeHash);
  }

  async filePath(routeHash: string, name: string): Promise<{ path: string; size: number; sha256: string } | null> {
    const f = (await this.getManifest(routeHash))?.files.find((x) => x.name === name);
    return f && this.local ? { path: join(this.local.dir(routeHash), f.name), size: f.bytes, sha256: f.sha256 } : null;
  }

  urls(routeHash: string, m: Manifest): { manifest?: string; files: Record<string, string> } {
    const files: Record<string, string> = {};
    for (const f of m.files) files[f.name] = this.storage.fileUrl(routeHash, f) ?? `/packs/${routeHash}/${f.name}`;
    return { manifest: this.storage.manifestUrl(routeHash) ?? `/packs/${routeHash}/manifest.json`, files };
  }

  /** Identical route hash returns the stored pack with no rebuild; build() runs only on a miss or expiry. */
  async publish({ routeHash, build }: PublishInput): Promise<PublishResult> {
    const existing = await this.storage.getManifest(routeHash);
    if (existing && Date.parse(existing.expiresAt) > this.now() && (await this.storage.hasFiles(routeHash, existing)))
      return { manifest: existing, cached: true };
    const { manifest, files, cleanup } = await build();
    try {
      await this.storage.put(routeHash, manifest, files);
    } finally {
      await cleanup?.();
    }
    return { manifest, cached: false };
  }
}
