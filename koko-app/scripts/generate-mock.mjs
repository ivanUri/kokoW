import { createHash } from "node:crypto";
import { mkdirSync, createWriteStream } from "node:fs";
import { dirname, resolve } from "node:path";

function option(name, fallback) {
  const index = process.argv.indexOf(`--${name}`);
  return index >= 0 && process.argv[index + 1] ? process.argv[index + 1] : fallback;
}

const shops = Number(option("shops", "100"));
const days = Number(option("days", "90"));
const output = resolve(option("output", "mock/kokowatch-100-shops-90d.ndjson"));
if (!Number.isInteger(shops) || shops < 1 || shops > 10000) throw new Error("--shops must be between 1 and 10000");
if (!Number.isInteger(days) || days < 1 || days > 3650) throw new Error("--days must be between 1 and 3650");

function shopId(url) {
  const digest = createHash("sha256").update(url).digest();
  return BigInt(`0x${digest.subarray(0, 8).toString("hex")}`).toString(10);
}

function write(stream, value) {
  if (!stream.write(`${JSON.stringify(value)}\n`)) return new Promise((resolveWrite) => stream.once("drain", resolveWrite));
  return undefined;
}

mkdirSync(dirname(output), { recursive: true });
const stream = createWriteStream(output, { encoding: "utf8" });
const now = new Date();
let operations = 0;
for (let shopIndex = 1; shopIndex <= shops; shopIndex++) {
  const shopUrl = `https://shopee.vn/mock-shop-${shopIndex}`;
  const productId = String(700000 + shopIndex);
  const variantId = String(800000 + shopIndex);
  const productUrl = `https://shopee.vn/mock-shop-${shopIndex}/i.${productId}.${variantId}`;
  const shopOperation = { method: "POST", path: "/api/v1/shops", body: { url: shopUrl } };
  const productOperation = { method: "POST", path: "/api/v1/products", body: { shop_id: shopId(shopUrl), name: `Mock product ${shopIndex}`, url: productUrl } };
  await write(stream, shopOperation);
  await write(stream, productOperation);
  operations += 2;
  const listed = 100000 + ((shopIndex * 137) % 50000);
  for (let day = days - 1; day >= 0; day--) {
    const observed = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - day)).toISOString().slice(0, 10);
    const current = listed - ((day * 313 + shopIndex * 17) % Math.max(1000, Math.floor(listed / 3)));
    const priceOperation = {
      method: "POST",
      path: "/api/v1/prices",
      body: { product_id: productId, variant_id: variantId, currency: "VND", listed_minor: listed, current_minor: current, availability: "in_stock", observed_at: observed },
    };
    await write(stream, priceOperation);
    operations++;
  }
}
await new Promise((resolveClose, rejectClose) => { stream.once("finish", resolveClose); stream.once("error", rejectClose); stream.end(); });
console.log(`Generated ${operations} operations for ${shops} shops x ${days} days: ${output}`);
