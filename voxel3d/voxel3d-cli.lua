-- Headless Voxel 3D: render / export voxel .aseprite files without a window.
--
--   aseprite -b --script-param in=model.aseprite \
--               --script-param render=out.png      (png / gif / aseprite / sheet: out.png with sheet=1)
--               --script-param export=model.obj    (.obj / .gltf / .vox)
--               [--script-param view=iso scale=3 turntable=16 dirs=8 ...]   (overrides @3d settings)
--               --script voxel3d-cli.lua
local here = app.fs.filePath(debug.getinfo(1, "S").source:gsub("^@", ""))
VX = {}
for _, n in ipairs({ "vx_color", "vx_model", "vx_render", "vx_io" }) do
  VX[n:sub(4)] = assert(loadfile(app.fs.joinPath(here, n .. ".lua")))()
end
local VM, R, IO = VX.model, VX.render, VX.io
local P = app.params

local src = app.open(assert(P["in"], "missing --script-param in=<file.aseprite>"))
assert(src, "cannot open " .. tostring(P["in"]))
local cfg = VM.readConfig(src)
for k, v in pairs(P) do
  if VM.DEFAULTS[k] ~= nil then
    cfg[k] = type(VM.DEFAULTS[k]) == "number" and (tonumber(v) or cfg[k]) or v
  end
end

if P.render and P.render ~= "" then
  local spr = R.renderSprite(src, cfg, nil)
  local out = P.render
  if P.sheet == "1" then
    app.command.ExportSpriteSheet {
      ui = false, askOverwrite = false, type = SpriteSheetType.HORIZONTAL,
      textureFilename = out, dataFilename = out:gsub("%.png$", ".json"),
      dataFormat = SpriteSheetDataFormat.JSON_ARRAY, listTags = true,
    }
  else
    spr:saveCopyAs(out)
  end
  print("rendered " .. out .. " (" .. spr.width .. "x" .. spr.height .. ", " .. #spr.frames .. " frames)")
end

if P.export and P.export ~= "" then
  local ext = (P.export:match("%.(%w+)$") or ""):lower()
  local size = tonumber(P.size) or cfg.size
  if ext == "vox" then
    local models = {}
    for f = 1, #src.frames do
      local m = VM.load(src, f)
      models[f] = VM.resize(m, m.w, m.d, math.max(1, m:usedHeight()))
    end
    IO.exportVox(P.export, models)
  else
    local m = VM.load(src, tonumber(P.frame) or 1)
    m = VM.resize(m, m.w, m.d, math.max(1, m:usedHeight()))
    local info = ext == "gltf" and IO.exportGltf(P.export, m, { size = size }) or IO.exportObj(P.export, m, { size = size })
    print(string.format("mesh: %d vertices", info.vertices))
  end
  print("exported " .. P.export)
end
