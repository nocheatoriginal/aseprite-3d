// Build a Poly 3D model in the running Aseprite using only the Aseprite MCP.
//
//   node tools/poly-build.mjs examples/poly/models/cottage.mjs
//
// A model module exports:
//   name, texture: [w, h], geometry: [ "@p3d command", ... ],
//   paint(rects, P) -> MCP draw ops for the texture (rects come from `info`),
//   finish: [ "@p3d command", ... ]  (render / export; {out} = output dir)
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import path from "node:path";
import { pathToFileURL } from "node:url";
import * as P from "./paint.mjs";

import { createRequire } from "node:module";
const PKG = process.env.ASEPRITE_MCP_CLI || createRequire(import.meta.url).resolve("@pebbly/aseprite-ai-artist/dist/cli.js");
const file = path.resolve(process.argv[2]);
const mod = await import(pathToFileURL(file).href);
const outDir = path.resolve(path.dirname(file), "..");

const client = new Client({ name: "poly-build", version: "1.0.0" });
await client.connect(new StdioClientTransport({ command: "node", args: [PKG, "serve"], stderr: "ignore" }));
async function call(name, args) {
  const r = await client.callTool({ name, arguments: args }, undefined, { timeout: 120000 });
  const text = (r.content || []).filter(c => c.type === "text").map(c => c.text).join("\n");
  if (r.isError) throw new Error(`${name}: ${text}`);
  return { text, data: r.structuredContent };
}
const sleep = ms => new Promise(r => setTimeout(r, ms));

// Run @p3d commands through a command layer and wait for the answer.
let sprite;
async function p3d(cmds) {
  const script = cmds.map(c => c.replaceAll("{out}", outDir)).join("; ");
  await call("layer", { sprite, op: "create", name: "@p3d " + script });
  for (let i = 0; i < 1500; i++) {
    await sleep(200);
    const { data } = await call("layer", { sprite, op: "list" });
    const done = (data.layers || []).find(l => l.name.startsWith("@p3d-ok") || l.name.startsWith("@p3d-err"));
    if (done) {
      await call("layer", { sprite, op: "delete", name: done.name });
      if (done.name.startsWith("@p3d-err")) throw new Error(done.name);
      return done.name.slice(8);
    }
  }
  throw new Error("timeout waiting for @p3d result");
}

// "Walls[v8 f6 uv=1,1,2,3 top=..]" -> { Walls: { uv: {x,y,w,h}, top: {...} } }
function parseInfo(text) {
  const rects = {};
  const re = /(\S+)\[v\d+ f\d+([^\]]*)\]/g;
  let m;
  while ((m = re.exec(text))) {
    const r = {};
    for (const kv of m[2].trim().split(/\s+/)) {
      const [k, v] = kv.split("=");
      if (!v) continue;
      const [x, y, w, h] = v.split(",").map(Number);
      r[k] = { x, y, w, h };
    }
    rects[m[1]] = r;
  }
  return rects;
}

const [TW, TH] = mod.texture;
const created = await call("sprite_manage", { op: "new", width: TW, height: TH, colorMode: "rgb" });
sprite = "#" + created.text.match(/#(\d+)/)[1];
await call("layer", { sprite, op: "rename", name: "Layer 1", newName: "texture" });

const geo = await p3d([...mod.geometry, "info"]);
const infoText = geo.split(" | ").find(s => s.includes("[v")) || "";
const rects = parseInfo(infoText);
console.log(mod.name, "geometry:", geo.split(" | ").filter(s => !s.includes("[v")).join(", "));

const ops = mod.paint(rects, P);
for (let i = 0; i < ops.length; i += 400) {
  await call("draw", { sprite, layer: "texture", paletteLock: false, label: `paint ${mod.name}`, ops: ops.slice(i, i + 400) });
}
console.log(mod.name, "painted", ops.length, "ops");

await call("sprite_manage", { sprite, op: "save_as", path: path.join(outDir, mod.name + ".3d.aseprite") });
const fin = await p3d(mod.finish);
console.log(mod.name, "finish:", fin);
await call("sprite_manage", { sprite, op: "save" });
await client.close();
