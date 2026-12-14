import { DeleteObjectsCommand, GetObjectCommand, HeadObjectCommand, ListObjectsV2Command, PutObjectCommand, type S3Client } from "@aws-sdk/client-s3";
import { createReadStream } from "node:fs";
import { copyFile, mkdir, readFile, readdir, rename, rm, stat, writeFile } from "node:fs/promises";
import { basename, join } from "node:path";
import type { Manifest, ManifestFile } from "./manifest.js";

export interface PackStorage {
  getManifest(routeHash: string): Promise<Manifest | null>;
  hasFiles(routeHash: string, manifest: Manifest): Promise<boolean>;
  put(routeHash: string, manifest: Manifest, files: string[]): Promise<void>;
  /** Public URL for a file, when the storage is served by a CDN; undefined when the API serves it. */
  fileUrl(routeHash: string, file: ManifestFile): string | undefined;
  manifestUrl(routeHash: string): string | undefined;
}

const HASH_RE = /^[0-9a-f]{64}$/;
const checkHash = (h: string) => {
  if (!HASH_RE.test(h)) throw new Error("Invalid route hash");
  return h;
};

export class LocalStorage implements PackStorage {
  constructor(readonly root: string) {}

  dir(routeHash: string): string {
    return join(this.root, checkHash(routeHash));
  }

  async getManifest(routeHash: string): Promise<Manifest | null> {
    try {
      return JSON.parse(await readFile(join(this.dir(routeHash), "manifest.json"), "utf8"));
    } catch (e) {
      if ((e as NodeJS.ErrnoException).code === "ENOENT") return null;
      throw e;
    }
  }

  async hasFiles(routeHash: string, m: Manifest): Promise<boolean> {
    const dir = this.dir(routeHash);
    const ok = await Promise.all(m.files.map((f) => stat(join(dir, f.name)).then((s) => s.size === f.bytes, () => false)));
    return ok.every(Boolean);
  }

  async put(routeHash: string, manifest: Manifest, files: string[]): Promise<void> {
    const dir = this.dir(routeHash);
    await mkdir(dir, { recursive: true });
    await Promise.all(files.map((f) => copyFile(f, join(dir, basename(f)))));
    const tmp = join(dir, `manifest.json.${process.pid}.tmp`);
    await writeFile(tmp, JSON.stringify(manifest));
    await rename(tmp, join(dir, "manifest.json"));
  }

  fileUrl(): undefined {
    return undefined;
  }

  manifestUrl(): undefined {
    return undefined;
  }

  async list(): Promise<string[]> {
    return readdir(this.root).catch(() => []);
  }

  async remove(routeHash: string): Promise<void> {
    await rm(this.dir(routeHash), { recursive: true, force: true });
  }
}

export interface S3StorageOptions {
  client: S3Client;
  bucket: string;
  prefix?: string;
  publicBaseUrl?: string;
}

const MANIFEST_CACHE = "public, max-age=60";
const FILE_CACHE = "public, max-age=31536000, immutable";

/** Works with Cloudflare R2 (S3 API) and any S3-compatible store. Files are content-addressed, so they are immutable. */
export class S3Storage implements PackStorage {
  private prefix: string;

  constructor(private o: S3StorageOptions) {
    this.prefix = (o.prefix ?? "packs").replace(/^\/+|\/+$/g, "");
  }

  private fileKey(routeHash: string, f: ManifestFile) {
    return `${this.prefix}/${checkHash(routeHash)}/${f.sha256}/${f.name}`;
  }

  private manifestKey(routeHash: string) {
    return `${this.prefix}/${checkHash(routeHash)}/manifest.json`;
  }

  async getManifest(routeHash: string): Promise<Manifest | null> {
    try {
      const r = await this.o.client.send(new GetObjectCommand({ Bucket: this.o.bucket, Key: this.manifestKey(routeHash) }));
      return JSON.parse((await r.Body!.transformToString()) as string);
    } catch (e) {
      const err = e as { name?: string; $metadata?: { httpStatusCode?: number } };
      if (err.name === "NoSuchKey" || err.$metadata?.httpStatusCode === 404) return null;
      throw e;
    }
  }

  async hasFiles(routeHash: string, m: Manifest): Promise<boolean> {
    const ok = await Promise.all(
      m.files.map((f) =>
        this.o.client.send(new HeadObjectCommand({ Bucket: this.o.bucket, Key: this.fileKey(routeHash, f) })).then(
          (r) => r.ContentLength === f.bytes,
          () => false,
        ),
      ),
    );
    return ok.every(Boolean);
  }

  async put(routeHash: string, manifest: Manifest, files: string[]): Promise<void> {
    const byName = new Map(files.map((p) => [basename(p), p]));
    await Promise.all(
      manifest.files.map(async (f) => {
        const path = byName.get(f.name);
        if (!path) throw new Error(`missing local file for ${f.name}`);
        await this.o.client.send(
          new PutObjectCommand({
            Bucket: this.o.bucket,
            Key: this.fileKey(routeHash, f),
            Body: createReadStream(path),
            ContentLength: (await stat(path)).size,
            ContentType: "application/octet-stream",
            CacheControl: FILE_CACHE,
          }),
        );
      }),
    );
    await this.o.client.send(
      new PutObjectCommand({
        Bucket: this.o.bucket,
        Key: this.manifestKey(routeHash),
        Body: JSON.stringify(manifest),
        ContentType: "application/json",
        CacheControl: MANIFEST_CACHE,
      }),
    );
  }

  private url(key: string) {
    return this.o.publicBaseUrl ? `${this.o.publicBaseUrl.replace(/\/+$/, "")}/${key}` : undefined;
  }

  fileUrl(routeHash: string, f: ManifestFile) {
    return this.url(this.fileKey(routeHash, f));
  }

  manifestUrl(routeHash: string) {
    return this.url(this.manifestKey(routeHash));
  }

  /** Deletes every object under a pack, e.g. when a pack has expired. */
  async remove(routeHash: string): Promise<void> {
    const Prefix = `${this.prefix}/${checkHash(routeHash)}/`;
    let token: string | undefined;
    do {
      const page = await this.o.client.send(new ListObjectsV2Command({ Bucket: this.o.bucket, Prefix, ContinuationToken: token }));
      const keys = (page.Contents ?? []).map((c) => ({ Key: c.Key! }));
      if (keys.length) await this.o.client.send(new DeleteObjectsCommand({ Bucket: this.o.bucket, Delete: { Objects: keys } }));
      token = page.NextContinuationToken;
    } while (token);
  }
}
