import { copyFile, cp, mkdir } from "node:fs/promises";

const source = new URL("../node_modules/opencc-js/", import.meta.url);
const target = new URL("../vendor/", import.meta.url);
await mkdir(target, { recursive: true });
await copyFile(new URL("dist/esm/t2cn.js", source), new URL("opencc-t2cn.mjs", target));
await copyFile(new URL("LICENSE", source), new URL("OpenCC-LICENSE.txt", target));
await copyFile(new URL("THIRD_PARTY_LICENSES.md", source), new URL("OpenCC-THIRD-PARTY.txt", target));
await cp(new URL("LICENSES/", source), new URL("LICENSES/", target), { recursive: true });
console.log("Copied OpenCC traditional-to-simplified module and licenses to vendor/.");
