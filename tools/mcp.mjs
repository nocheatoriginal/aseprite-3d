// Tiny MCP client for the aseprite-ai-artist server.
// usage: node mcp.mjs list | node mcp.mjs call <tool> '<json args>' | node mcp.mjs batch file.json
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import fs from "node:fs";
import { createRequire } from "node:module";
const PKG = process.env.ASEPRITE_MCP_CLI || createRequire(import.meta.url).resolve("@pebbly/aseprite-ai-artist/dist/cli.js");
const extra = (process.env.MCP_ARGS || "").split(" ").filter(Boolean);
const transport = new StdioClientTransport({ command: "node", args: [PKG, "serve", ...extra], stderr: "ignore" });
const client = new Client({ name: "voxel-cli", version: "1.0.0" });
await client.connect(transport);
const [mode, a, b] = process.argv.slice(2);
function show(res) {
  for (const c of res.content || []) {
    if (c.type === "text") console.log(c.text);
    else if (c.type === "image") {
      const f = process.env.IMG_OUT || "/tmp/mcp-image.png";
      fs.writeFileSync(f, Buffer.from(c.data, "base64")); console.log("[image saved to " + f + "]");
    } else console.log(JSON.stringify(c).slice(0, 500));
  }
  if (res.structuredContent && process.env.SC) console.log(JSON.stringify(res.structuredContent, null, 1));
  if (res.isError) process.exitCode = 1;
}
if (mode === "list") {
  const r = await client.listTools();
  for (const t of r.tools) console.log(process.env.FULL ? JSON.stringify(t, null, 1) : `${t.name}: ${t.description?.split("\n")[0]}`);
} else if (mode === "call") {
  show(await client.callTool({ name: a, arguments: JSON.parse(b || "{}") }, undefined, { timeout: 120000 }));
} else if (mode === "batch") {
  const calls = JSON.parse(fs.readFileSync(a, "utf8"));
  for (const c of calls) { console.log("== " + c.name); show(await client.callTool({ name: c.name, arguments: c.arguments }, undefined, { timeout: 120000 })); }
}
await client.close();
