-- Menu commands, dialogs, live render and auto-export for Voxel 3D.
local C, VM, R, IO = VX.color, VX.model, VX.render, VX.io

local K = {}

local function activeVoxelSprite(quiet)
  local s = app.sprite
  if s and VM.isVoxelSprite(s) then return s end
  if not quiet then
    app.alert {
      title = "Voxel 3D",
      text = {
        "The active sprite is not a voxel model.",
        "Use File > New > New Voxel Model..., or add layers named z0, z1, z2 ...",
        "(each layer is one horizontal slice; canvas = top-down view, bottom row = front).",
      },
    }
  end
  return nil
end
K.activeVoxelSprite = activeVoxelSprite

local function baseName(path) return ((path or ""):match("([^/\\]+)$") or ""):gsub("%.[^.]*$", "") end
local function dirName(path) return (path or ""):match("^(.*)[/\\][^/\\]*$") end

--------------------------------------------------------------------------------
-- Render sprites (one per source, kept up to date while live=on)
--------------------------------------------------------------------------------

local renders = {}      -- source sprite id -> render sprite
local suppressed = {}   -- source ids whose render the user closed
local busy = false

local function isOpen(spr)
  for _, s in ipairs(app.sprites) do if s == spr then return true end end
  return false
end

local function renderTarget(src)
  local r = renders[src.id]
  if r and isOpen(r) then return r end
  renders[src.id] = nil
  return nil
end

function K.render(src, opts)
  opts = opts or {}
  if busy then return end
  busy = true
  local ok, err = pcall(function()
    local cfg = VM.readConfig(src)
    if opts.cfg then for k, v in pairs(opts.cfg) do cfg[k] = v end end
    local target = renderTarget(src)
    if not target and opts.noCreate then return end
    local prev, prevLayer, prevFrame = app.sprite, app.layer, app.frame
    local spr = R.renderSprite(src, cfg, target)
    if not target then
      local name = baseName(src.filename)
      if name == "" then name = "voxel" end
      local dir = dirName(src.filename)
      spr.filename = (dir and (dir .. "/") or "") .. name .. "-3d.aseprite"
      renders[src.id] = spr
      suppressed[src.id] = nil
      -- keep the user (and the MCP) on the source document
      if not opts.focus and prev then
        app.sprite = prev
        if prevLayer and prevLayer.sprite == prev then app.layer = prevLayer end
        if prevFrame then pcall(function() app.frame = prevFrame end) end
      end
    end
    app.refresh()
  end)
  busy = false
  if not ok then print("Voxel 3D render failed: " .. tostring(err)) end
end

function K.renderSpriteFor(src) return renderTarget(src) end

--------------------------------------------------------------------------------
-- Export
--------------------------------------------------------------------------------

local function exportTo(src, path, opts)
  opts = opts or {}
  local ext = (path:match("%.([%w]+)$") or ""):lower()
  local cfg = VM.readConfig(src)
  local size = opts.size or cfg.size or 0.0625
  local frames = opts.frames or { app.sprite == src and app.frame and app.frame.frameNumber or 1 }
  local results = {}
  local function framePath(i, f)
    if #frames == 1 then return path end
    return path:gsub("(%.[%w]+)$", string.format("_%03d%%1", f))
  end
  if ext == "vox" then
    local models = {}
    for _, f in ipairs(frames) do
      local m = VM.load(src, f)
      models[#models + 1] = VM.resize(m, m.w, m.d, math.max(1, m:usedHeight()))
    end
    IO.exportVox(path, models)
    results[1] = path
  else
    for i, f in ipairs(frames) do
      local m = VM.load(src, f)
      m = VM.resize(m, m.w, m.d, math.max(1, m:usedHeight()))
      local p = framePath(i, f)
      if ext == "obj" then IO.exportObj(p, m, { size = size })
      elseif ext == "gltf" then IO.exportGltf(p, m, { size = size })
      else error("Unknown export format ." .. ext .. " (use .obj, .gltf or .vox)") end
      results[#results + 1] = p
    end
  end
  return results
end
K.exportTo = exportTo

--------------------------------------------------------------------------------
-- Change tracking: live render + auto export
--------------------------------------------------------------------------------

local watched = {}   -- sprite id -> true
local pending = {}   -- sprite -> true
local timer

local function flush()
  if timer then timer:stop() end
  for src in pairs(pending) do
    pending[src] = nil
    if isOpen(src) and VM.isVoxelSprite(src) then
      local cfg = VM.readConfig(src)
      if cfg.live == "on" and not suppressed[src.id] then K.render(src) end
      if cfg.export and cfg.export ~= "" then
        local ok, err = pcall(exportTo, src, cfg.export, { frames = { 1 } })
        if not ok then print("Voxel 3D auto-export failed: " .. tostring(err)) end
      end
    end
  end
end

local function schedule(src)
  pending[src] = true
  if not timer then timer = Timer { interval = 0.25, ontick = flush } end
  timer:stop()
  timer:start()
end

function K.watch(spr)
  if not spr or watched[spr.id] then return end
  watched[spr.id] = true
  spr.events:on("change", function()
    if busy then return end
    if VM.isVoxelSprite(spr) then schedule(spr) end
  end)
  -- a render sprite that the user closes stays closed until "Render" is used
end

function K.onSiteChange()
  local s = app.sprite
  if s and not watched[s.id] then
    -- render outputs are not models
    local isRender = false
    for _, r in pairs(renders) do if r == s then isRender = true end end
    if not isRender then K.watch(s) end
  end
  -- detect closed renders so they don't get re-created behind the user's back
  for id, r in pairs(renders) do
    if not isOpen(r) then renders[id] = nil; suppressed[id] = true end
  end
end

function K.stop()
  if timer then timer:stop() end
end

--------------------------------------------------------------------------------
-- Dialogs
--------------------------------------------------------------------------------

function K.newModelDialog()
  local d = Dialog { title = "New Voxel Model" }
  d:number { id = "w", label = "Width (X)", text = "16", decimals = 0 }
  d:number { id = "d", label = "Depth (Y)", text = "16", decimals = 0 }
  d:number { id = "h", label = "Height (Z)", text = "16", decimals = 0 }
  d:combobox { id = "view", label = "Render view", option = "iso", options = R.VIEWS }
  d:number { id = "scale", label = "Render scale", text = "2", decimals = 0 }
  d:combobox { id = "outline", label = "Outline", option = "dark", options = { "dark", "black", "selective", "none" } }
  d:check { id = "edit", label = "", text = "Open 3D editor", selected = true }
  d:button { id = "ok", text = "Create", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  local w, dd, h = math.max(1, r.w), math.max(1, r.d), math.max(1, math.min(256, r.h))
  local spr = VM.newDocument(w, dd, h, { view = r.view, scale = math.max(1, r.scale), outline = r.outline })
  K.watch(spr)
  if r.edit then VX.editor.open(spr) end
  return spr
end

function K.editor()
  local s = activeVoxelSprite()
  if s then VX.editor.open(s) end
end

function K.renderDialog(src)
  src = src or activeVoxelSprite()
  if not src then return end
  local cfg = VM.readConfig(src)
  local d = Dialog { title = "Voxel 3D - Render" }
  local function apply(close)
    local r = d.data
    cfg.view, cfg.yaw, cfg.pitch = r.view, r.yaw, r.pitch
    cfg.scale = math.max(1, r.scale)
    cfg.outline = r.outline == "custom" and C.toHex(C.fromColor(r.outlineColor)) or r.outline
    cfg.edges = r.edges and "on" or "off"
    cfg.ao = r.ao and "on" or "off"
    cfg.hue = r.hue and "on" or "off"
    cfg.palette = r.palette and "on" or "off"
    cfg.light = r.light
    cfg.live = r.live and "on" or "off"
    cfg.turntable = r.anim == "turntable" and math.max(2, r.steps) or 0
    cfg.dirs = r.anim == "4 directions" and 4 or (r.anim == "8 directions" and 8 or 0)
    cfg.bg = r.bgOn and C.toHex(C.fromColor(r.bg)) or "none"
    VM.preserveSite(src, function()
      app.sprite = src
      app.transaction("Voxel render settings", function() VM.writeConfig(src, cfg) end)
    end)
    suppressed[src.id] = nil
    K.render(src, { focus = close })
    if close then d:close() end
  end
  d:combobox { id = "view", label = "View", option = cfg.view, options = R.VIEWS }
  d:number { id = "yaw", label = "Yaw / Pitch", text = tostring(cfg.yaw), decimals = 1 }
  d:number { id = "pitch", text = tostring(cfg.pitch), decimals = 1 }
  d:number { id = "scale", label = "Pixels per voxel", text = tostring(cfg.scale), decimals = 0 }
  d:combobox { id = "light", label = "Light", option = cfg.light, options = { "tl", "tr", "top", "front" } }
  local isCustom = cfg.outline:sub(1, 1) == "#"
  d:combobox { id = "outline", label = "Outline", option = isCustom and "custom" or cfg.outline,
    options = { "dark", "black", "selective", "custom", "none" } }
  d:color { id = "outlineColor", color = isCustom and C.toColor(C.fromHex(cfg.outline)) or Color { r = 27, g = 24, b = 40 } }
  d:check { id = "edges", label = "Shading", text = "Inner edges", selected = cfg.edges ~= "off" }
  d:check { id = "ao", text = "Ambient occlusion", selected = cfg.ao ~= "off" }
  d:check { id = "hue", text = "Hue shift", selected = cfg.hue ~= "off" }
  d:newrow()
  d:check { id = "palette", text = "Snap to sprite palette", selected = cfg.palette == "on" }
  d:check { id = "bgOn", label = "Background", text = "Fill", selected = cfg.bg ~= "none" }
  d:color { id = "bg", color = cfg.bg ~= "none" and C.toColor(C.fromHex(cfg.bg)) or Color { r = 40, g = 44, b = 60 } }
  local anim = cfg.dirs == 4 and "4 directions" or (cfg.dirs == 8 and "8 directions"
    or ((cfg.turntable or 0) > 0 and "turntable" or "model frames"))
  d:combobox { id = "anim", label = "Frames", option = anim,
    options = { "model frames", "turntable", "4 directions", "8 directions" } }
  d:number { id = "steps", label = "Turntable steps", text = tostring(cfg.turntable > 0 and cfg.turntable or 16), decimals = 0 }
  d:check { id = "live", label = "", text = "Live update while editing", selected = cfg.live ~= "off" }
  d:separator()
  d:button { text = "Preview", onclick = function() apply(false) end }
  d:button { text = "Render", focus = true, onclick = function() apply(true) end }
  d:button { text = "Cancel" }
  d:show { wait = false }
end

function K.exportDialog(src)
  src = src or activeVoxelSprite()
  if not src then return end
  local cfg = VM.readConfig(src)
  local base = baseName(src.filename)
  if base == "" then base = "voxel" end
  local dir = dirName(src.filename) or app.fs.userDocsPath
  local d = Dialog { title = "Voxel 3D - Export Model" }
  d:combobox { id = "fmt", label = "Format", option = "obj (Unity, Blender, Godot)",
    options = { "obj (Unity, Blender, Godot)", "gltf (vertex colours)", "vox (MagicaVoxel)" } }
  d:file { id = "path", label = "File", save = true, filename = dir .. "/" .. base .. ".obj",
    filetypes = { "obj", "gltf", "vox" } }
  d:number { id = "size", label = "Voxel size (m)", text = tostring(cfg.size), decimals = 4 }
  d:check { id = "all", label = "", text = "All frames (one mesh per frame)", selected = false }
  d:button { id = "ok", text = "Export", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok or not r.path or r.path == "" then return end
  local ext = r.fmt:match("^(%a+)")
  local path = r.path:gsub("%.[%w]+$", "") .. "." .. ext
  local frames
  if r.all then
    frames = {}
    for i = 1, #src.frames do frames[i] = i end
  end
  local ok, res = pcall(exportTo, src, path, { size = r.size, frames = frames })
  if ok then
    app.alert { title = "Voxel 3D", text = { "Exported:", table.unpack(res) } }
  else
    app.alert { title = "Voxel 3D", text = "Export failed: " .. tostring(res) }
  end
end

function K.importVox()
  local d = Dialog { title = "Import MagicaVoxel" }
  d:file { id = "path", label = ".vox file", open = true, filetypes = { "vox" } }
  d:button { id = "ok", text = "Import", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok or not r.path or r.path == "" then return end
  local ok, models = pcall(IO.importVox, r.path)
  if not ok then app.alert("Import failed: " .. tostring(models)); return end
  local w, dd, h = 1, 1, 1
  for _, m in ipairs(models) do w, dd, h = math.max(w, m.w), math.max(dd, m.d), math.max(h, m.h) end
  local spr = VM.newDocument(w, dd, h)
  for i = 2, #models do spr:newEmptyFrame() end
  for i, m in ipairs(models) do VM.writeModel(spr, i, VM.resize(m, w, dd, h), "Import .vox") end
  K.watch(spr)
  K.render(spr)
end

-- Turn the active layer (or the whole sprite) into a voxel model by
-- extruding it: the image becomes the front view.
function K.extrudeDialog()
  local src = app.sprite
  if not src then return app.alert("Open a sprite first.") end
  local d = Dialog { title = "Extrude Sprite to Voxels" }
  d:number { id = "depth", label = "Depth (voxels)", text = "2", decimals = 0 }
  d:check { id = "flat", label = "", text = "Use the flattened sprite (all visible layers)", selected = true }
  d:button { id = "ok", text = "Create model", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  local img = Image(src.spec)
  if r.flat then img:drawSprite(src, app.frame or 1)
  else
    local cel = app.layer and app.layer:cel(app.frame)
    if cel then img:drawImage(cel.image, cel.position) end
  end
  local m = VM.fromImage(img, math.max(1, r.depth), src)
  -- center depth in a square-ish footprint
  local D = math.max(m.d, 1)
  local spr = VM.newDocument(m.w, D, m.h)
  VM.writeModel(spr, 1, m, "Extrude sprite")
  K.watch(spr)
  K.render(spr)
end

function K.help()
  app.alert {
    title = "Voxel 3D - How it works",
    text = {
      "A voxel model is a normal sprite:",
      "  - canvas = top-down view (left = -X, top row = back, bottom row = front)",
      "  - layer 'z0', 'z1', ... = horizontal slice at that height (z0 = ground)",
      "  - frames = animation poses",
      "  - hidden layer '@3d ...' = render/export settings",
      "",
      "Edit it in the 3D editor (Sprite > Voxel 3D > 3D Editor) or paint the",
      "slices directly. A '-3d' render sprite updates live.",
      "",
      "Editor: Left = tool, Alt+Left = pick colour, Right drag = orbit,",
      "Middle / Shift+Right drag = pan, Wheel = zoom. Ctrl+Z works as usual.",
      "",
      "Export > .obj for Unity (drop obj + mtl + _palette.png into Assets).",
    },
  }
end

return K
