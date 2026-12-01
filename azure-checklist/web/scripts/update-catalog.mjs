import { execFileSync } from "node:child_process";
import { writeFile } from "node:fs/promises";
import { CATALOG_URL, discoverServices } from "../catalog.mjs";

const catalog = JSON.parse(execFileSync("gh", [
  "api", "repos/Azure/review-checklists/git/trees/main:checklists",
], { encoding: "utf8", maxBuffer: 4 * 1024 * 1024 }));
const services = discoverServices(catalog);
const snapshot = {
  source: CATALOG_URL,
  generatedAt: new Date().toISOString(),
  tree: catalog.tree.filter(({ type }) => type === "blob").map(({ path, type }) => ({ path, type })),
};
await writeFile(new URL("../catalog-snapshot.json", import.meta.url), JSON.stringify(snapshot, null, 2) + "\n");
console.log(`Updated the bundled directory snapshot: ${services.length} services.`);
