// Second half of scripts/move-from-vercel.sh, runs in the app container after the database was copied:
// checks TOKEN_ENCRYPTION_KEY against the stored Google tokens and copies the photos from Vercel Blob to PHOTO_DIR
// (the layout of the local store in src/server/photos/store.ts). Files that are already there are skipped.
import { createDecipheriv } from "node:crypto";
import { mkdir, rename, stat, writeFile } from "node:fs/promises";
import path from "node:path";
import { get } from "@vercel/blob";
import pg from "pg";

const { DATABASE_URL, PHOTO_DIR, TOKEN_ENCRYPTION_KEY, BLOB_READ_WRITE_TOKEN: token } = process.env;
let failed = false;

/** Same format as src/lib/crypto.ts: v1.<iv>.<tag>.<ciphertext>. */
function readable(payload) {
  try {
    const [, iv, tag, text] = payload.split(".").map((part) => Buffer.from(part, "base64url"));
    const decipher = createDecipheriv("aes-256-gcm", Buffer.from(TOKEN_ENCRYPTION_KEY ?? "", "base64"), iv);
    decipher.setAuthTag(tag);
    decipher.update(text);
    decipher.final();
    return true;
  } catch {
    return false;
  }
}

async function copy(pathname) {
  const file = path.join(PHOTO_DIR, pathname);
  // The .type file is written last: with it, the photo is complete.
  if (await stat(`${file}.type`).catch(() => null)) return;
  const result = await get(pathname, { access: "private", token });
  if (!result || result.statusCode !== 200) throw new Error("nicht gefunden");
  const bytes = Buffer.from(await new Response(result.stream).arrayBuffer());
  if (result.blob.size && bytes.length !== result.blob.size) throw new Error("unvollständig");
  await mkdir(path.dirname(file), { recursive: true });
  await writeFile(`${file}.part`, bytes);
  await rename(`${file}.part`, file);
  await writeFile(`${file}.type`, result.blob.contentType);
}

const db = new pg.Client({ connectionString: DATABASE_URL });
await db.connect();
const { rows: tokens } = await db.query("SELECT refresh_token_enc AS enc FROM google_connections WHERE refresh_token_enc <> ''");
const { rows: photos } = await db.query("SELECT full_path, thumb_path FROM date_photos WHERE full_path NOT LIKE 'demo/%'");
await db.end();

if (!tokens.every((t) => readable(t.enc))) {
  console.error("  ✗ TOKEN_ENCRYPTION_KEY in .env ist nicht der von Vercel – die Google-Kalender sind damit nicht lesbar.");
  failed = true;
} else if (tokens.length) {
  console.log("  Schlüssel passt.");
}

const files = photos.flatMap((p) => [p.full_path, p.thumb_path]);
let done = 0;
for (const file of files) {
  try {
    await copy(file);
    done++;
  } catch (error) {
    console.error(`  ✗ ${file}: ${error instanceof Error ? [error.message, error.cause?.code].filter(Boolean).join(" – ") : error}`);
    failed = true;
  }
}
console.log(`  ${done} von ${files.length} Fotodateien da (je Foto zwei).`);
process.exit(failed ? 1 : 0);
