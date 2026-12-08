// Build a Voxel 3D model in the running Aseprite through the Aseprite MCP.
//
//   node vox-build.mjs examples/models/chest.mjs
//
// A model module exports { name, size: [w, d, h], settings, build(v) } where
// build() paints into the voxel helper `v` (box, sphere, cylinder, set, ...).
// The model is sent to Aseprite as z-slice layers using only MCP tools
// (sprite_manage, layer, draw kind:'grid'); the Voxel 3D extension renders it
// live and, via the @3d export= setting, writes the .obj for Unity.
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { Voxels } from "./voxels.mjs";

import { createRequire } from "node:module";
const PKG = process.env.ASEPRITE_MCP_CLI || createRequire(import.meta.url).resolve("@pebbly/aseprite-ai-artist/dist/cli.js");

const file = path.resolve(process.argv[2]);
const mod = await import(pathToFileURL(file).href);
const [W, D, H] = mod.size;
const v = new Voxels(W, D, H);
mod.build(v);

const client = new Client({ name: "vox-build", version: "1.0.0" });
await client.connect(new StdioClientTransport({ command: "node", args: [PKG, "serve"], stderr: "ignore" }));
async function call(name, args) {
  const r = await client.callTool({ name, arguments: args }, undefined, { timeout: 120000 });
  const text = (r.content || []).filter(c => c.type === "text").map(c => c.text).join("\n");
  if (r.isError) throw new Error(`${name}: ${text}`);
  return { text, data: r.structuredContent };
}

const outDir = path.resolve(path.dirname(file), "..");
const name = mod.name;
const settings = { view: "iso", scale: 3, ...mod.settings, export: path.join(outDir, name + ".obj") };
const cfgName = "@3d " + Object.entries(settings).map(([k, val]) => `${k}=${val}`).join(" ");

// 1. document
const created = await call("sprite_manage", { op: "new", width: W, height: D, colorMode: "rgb" });
const id = "#" + created.text.match(/#(\d+)/)[1];
console.log("sprite", id, created.text);

// 2. layer stack: voxels group with z0..zH-1, hidden @3d settings layer on top
const top = v.usedHeight();
const batch = [{ op: "rename", name: "Layer 1", newName: "z0" }];
for (let z = 1; z < top; z++) batch.push({ op: "create", name: "z" + z });
batch.push({ op: "group", names: Array.from({ length: top }, (_, z) => "z" + z), name: "voxels" });
await call("layer", { sprite: id, batch });
await call("layer", { sprite: id, op: "create", name: cfgName });
await call("layer", { sprite: id, op: "set", name: cfgName, visible: false });

// 3. one draw call per slice, written as a character grid
const glyphs = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789#$%&*+-=?@^~";
const legend = {}, glyphOf = new Map();
for (const c of v.colors()) {
  const g = glyphs[glyphOf.size];
  if (!g) throw new Error("too many colours");
  glyphOf.set(c, g); legend[g] = c;
}
let painted = 0;
for (let z = 0; z < top; z++) {
  const rows = [];
  let any = false;
  for (let y = 0; y < D; y++) {
    let row = "";
    for (let x = 0; x < W; x++) {
      const c = v.get(x, y, z);
      if (c) { row += glyphOf.get(c); any = true; painted++; } else row += ".";
    }
    rows.push(row);
  }
  if (!any) continue;
  const used = {};
  for (const r of rows) for (const ch of r) if (ch !== ".") used[ch] = legend[ch];
  await call("draw", {
    sprite: id, layer: "z" + z, paletteLock: false, label: `voxel slice z${z}`,
    ops: [{ kind: "grid", x: 0, y: 0, legend: used, rows }],
  });
}
console.log(`${name}: ${W}x${D}x${H}, ${painted} voxels in ${top} slices`);

// 4. save the source document
await call("sprite_manage", { sprite: id, op: "save_as", path: path.join(outDir, name + ".aseprite") });
await client.close();
