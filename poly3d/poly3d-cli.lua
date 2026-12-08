-- Headless Poly 3D: render / export / script a model without a window.
--
--   aseprite -b --script-param in=model.aseprite
--               [--script-param run="add cube; unwrap fill=#cccccc"]   (@p3d commands, saved back)
--               [--script-param render=out.png  yaw=35 pitch=30 ppu=16 turntable=16 dirs=8 outline=none]
--               [--script-param export=model.obj]
--               --script poly3d-cli.lua
local here = app.fs.filePath(debug.getinfo(1, "S").source:gsub("^@", ""))
P3 = {}
for _, n in ipairs({ "p3_math", "p3_mesh", "p3_uv", "p3_render", "p3_gltf", "p3_doc", "p3_editor", "p3_commands" }) do
  P3[n:sub(4)] = assert(loadfile(app.fs.joinPath(here, n .. ".lua")))()
end
local K, D = P3.commands, P3.doc
local P = app.params

local spr = app.open(assert(P["in"], "missing --script-param in=<file.aseprite>"))
assert(spr, "cannot open " .. tostring(P["in"]))

if P.run and P.run ~= "" then
  print(K.runScript(spr, P.run))
  spr:saveAs(spr.filename)
end

if P.render and P.render ~= "" then
  local opts = {
    yaw = tonumber(P.yaw), pitch = tonumber(P.pitch), ppu = tonumber(P.ppu), w = tonumber(P.w), h = tonumber(P.h),
    turntable = tonumber(P.turntable), dirs = tonumber(P.dirs), outline = P.outline,
    ortho = P.ortho ~= "0", shading = P.shading ~= "0", textureFrames = P.frames == "1",
  }
  local out = K.renderToSprite(spr, D.load(spr), opts)
  K.saveRender(out, P.render)
  print(string.format("rendered %s (%dx%d, %d frames)", P.render, out.width, out.height, #out.frames))
end

if P.export and P.export:lower():match("%.glb$") then
  local r = K.exportGlb(spr, P.export, { split = P.split == "1" })
  print("exported " .. #r.files .. " glb file(s): " .. r.files[1])
elseif P.export and P.export ~= "" then
  local r = K.exportObj(spr, P.export, { scale = tonumber(P.scale) })
  print(string.format("exported %s (%d objects, %d faces) + %s", r.path, r.objects, r.faces, r.texture))
end
