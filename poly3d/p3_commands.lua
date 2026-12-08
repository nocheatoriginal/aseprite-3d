-- Menu commands, rendering to sprites, OBJ import/export and the MCP
-- command channel ('@p3d …' layers) for Poly 3D.
local V, MS, U, R, D = P3.math, P3.mesh, P3.uv, P3.render, P3.doc
local K = {}
local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs

local function baseName(path) return ((path or ""):match("([^/\\]+)$") or ""):gsub("%.[^.]*$", "") end
local function dirName(path) return (path or ""):match("^(.*)[/\\][^/\\]*$") end

local function density(spr)
  local ok, d = pcall(function() return spr.properties.p3dDensity end)
  return (ok and tonumber(d)) or 16
end

--------------------------------------------------------------------------------
-- New / convert
--------------------------------------------------------------------------------

-- Turn `spr` into a model with one primitive, unwrapped and base-filled.
function K.initModel(spr, kind, opts)
  opts = opts or {}
  local scene = MS.newScene()
  if kind and kind ~= "none" then
    local o = MS.primitive(kind, { size = opts.size or { 1, 1, 1 }, seg = opts.seg })
    o.name = kind:sub(1, 1):upper() .. kind:sub(2)
    scene.objects[1] = o
  end
  local dens = opts.density or 16
  local res = U.unwrap(scene, spr.width, spr.height, { density = dens, fit = true })
  D.commit(spr, scene, "New 3D model", function()
    spr.properties.p3dDensity = dens
    if opts.fill ~= false and #scene.objects > 0 then
      local layer = D.paintLayer(spr)
      if layer then
        local img = Image(spr.spec)
        local cel = layer:cel(1)
        if cel then img:drawImage(cel.image, cel.position) end
        U.fillPolys(img, U.facePolys(scene.objects[1]), opts.color or Color { r = 200, g = 200, b = 210 })
        spr:newCel(layer, 1, img, Point(0, 0))
      end
    end
  end)
  return scene, res
end

function K.newModelDialog()
  local d = Dialog { title = "New 3D Model" }
  d:number { id = "w", label = "Texture size", text = "64", decimals = 0 }
  d:number { id = "h", text = "64", decimals = 0 }
  d:combobox { id = "kind", label = "Start with", option = "cube", options = { "cube", "cylinder", "sphere", "cone", "plane", "wedge", "torus", "none" } }
  d:number { id = "density", label = "Pixels per unit", text = "16", decimals = 0 }
  d:button { id = "ok", text = "Create", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  local spr = Sprite(max(8, r.w), max(8, r.h), ColorMode.RGB)
  spr.layers[1].name = "texture"
  pcall(function() spr.filename = "Model.3d.aseprite" end)
  K.initModel(spr, r.kind, { density = max(1, r.density) })
  P3.view.open(spr)
end

-- Show the active model (or the model behind the active 3D tab) in a 3D tab.
function K.openView()
  local W3 = P3.view
  local spr = app.sprite
  if not spr then return K.newModelDialog() end
  local rec = W3.recOfView(spr)
  if rec then return W3.showPanel(rec) end
  if not D.hasModel(spr) then
    local res = app.alert { title = "Poly 3D", text = {
      "This sprite has no 3D model yet.",
      "Turn it into one? The sprite becomes the model's texture." },
      buttons = { "Add a cube", "Empty model", "Cancel" } }
    if res == 3 or res == 0 then return end
    K.initModel(spr, res == 1 and "cube" or "none", { density = density(spr), fill = res == 1 })
  end
  W3.open(spr)
end

function K.openEditor()
  local spr = app.sprite
  local rec = spr and P3.view.recOfView(spr)
  if rec then spr = rec.model end
  if not spr then return K.newModelDialog() end
  if not D.hasModel(spr) then
    local res = app.alert { title = "Poly 3D", text = {
      "This sprite has no 3D model yet.",
      "Turn it into one? The sprite becomes the model's texture." },
      buttons = { "Add a cube", "Empty model", "Cancel" } }
    if res == 3 or res == 0 then return end
    K.initModel(spr, res == 1 and "cube" or "none", { density = density(spr), fill = res == 1 })
  end
  P3.editor.open(spr)
end

--------------------------------------------------------------------------------
-- Rendering the model as pixel art into a sprite
--------------------------------------------------------------------------------

local function sceneBounds(scene)
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  local pts = {}
  for _, o in ipairs(scene.objects) do
    if not o.hidden then
      for _, p in ipairs(MS.worldVerts(o)) do
        pts[#pts + 1] = p
        for k = 1, 3 do lo[k] = min(lo[k], p[k]); hi[k] = max(hi[k], p[k]) end
      end
    end
  end
  if #pts == 0 then return { -0.5, 0, -0.5 }, { 0.5, 1, 0.5 }, { { 0, 0, 0 } } end
  return lo, hi, pts
end

-- opts: yaw, pitch, ortho (default true), ppu (px per unit, pixel-perfect),
-- w/h (fixed size, overrides ppu), views = list of yaws, outline (#hex|none),
-- shading (bool), margin, bg
function K.renderImages(spr, scene, opts)
  opts = opts or {}
  local lo, hi, pts = sceneBounds(scene)
  local center = V.mul(V.add(lo, hi), 0.5)
  local views = opts.views or { opts.yaw or 35 }
  local pitch = opts.pitch or 30
  local margin = opts.margin or 2
  local ortho = opts.ortho ~= false
  -- measure extents for every view with a reference camera
  local ex, ey = 0, 0
  for _, yaw in ipairs(views) do
    local C = R.setupCamera({ target = center, yaw = yaw, pitch = pitch, dist = 50, ortho = true, orthoSize = 2 }, 2, 2)
    for _, p in ipairs(pts) do
      local x, y = C.view(p)
      ex, ey = max(ex, abs(x)), max(ey, abs(y))
    end
  end
  local W, H, ppu
  if opts.w and opts.h then
    W, H = opts.w, opts.h
    ppu = min((W / 2 - margin) / max(ex, 1e-3), (H / 2 - margin) / max(ey, 1e-3))
  else
    ppu = opts.ppu or density(spr)
    W = 2 * ceil(ex * ppu) + 2 * margin
    H = 2 * ceil(ey * ppu) + 2 * margin
  end
  local outline = opts.outline
  if outline == nil then outline = "#1f1a2b" end
  local olColor
  if outline and outline ~= "none" then
    local s = outline:gsub("#", "")
    olColor = R.pack(tonumber(s:sub(1, 2), 16), tonumber(s:sub(3, 4), 16), tonumber(s:sub(5, 6), 16), 255)
  end
  local images = {}
  local nf = opts.textureFrames and #spr.frames or 1
  for vi, yaw in ipairs(views) do
    local frameNo = opts.textureFrames and (((vi - 1) % nf) + 1) or (opts.frame or 1)
    local tex = R.textureFromSprite(spr, frameNo)
    local cam = { target = center, yaw = yaw, pitch = pitch, ortho = ortho, orthoSize = H / ppu,
      dist = max(1, (ey * 2.6)), fov = 35 }
    if not ortho then cam.dist = max(ex, ey) * 3.2 end
    local C = R.setupCamera(cam, W, H)
    local buf = R.renderScene(scene, C, W, H, { tex = tex, ground = false, unlit = opts.shading == false, pick = true, cull = true })
    if opts.lines ~= false then R.innerLines(buf, 0.5, ortho) end
    if olColor then R.outline(buf, olColor) end
    images[vi] = R.toImage(buf)
  end
  return images, W, H
end

local DIR8 = { "front", "front-right", "right", "back-right", "back", "back-left", "left", "front-left" }
local DIR4 = { "front", "right", "back", "left" }

-- Render into a sprite (created or reused). Returns the sprite.
function K.renderToSprite(spr, scene, opts, target)
  opts = opts or {}
  local views, names = { opts.yaw or 35 }, nil
  local baseYaw = opts.yaw or 0
  if opts.dirs == 4 or opts.dirs == 8 then
    views, names = {}, opts.dirs == 4 and DIR4 or DIR8
    for i = 1, opts.dirs do views[i] = baseYaw + (i - 1) * 360 / opts.dirs end
  elseif (opts.turntable or 0) > 1 then
    views = {}
    for i = 1, opts.turntable do views[i] = baseYaw + (i - 1) * 360 / opts.turntable end
  elseif opts.textureFrames and #spr.frames > 1 then
    views = {}
    for i = 1, #spr.frames do views[i] = opts.yaw or 35 end
  end
  opts.views = views
  local images, W, H = K.renderImages(spr, scene, opts)
  local prev, prevLayer, prevFrame = app.sprite, app.layer, app.frame
  local out = target
  if not out then
    out = Sprite(W, H, ColorMode.RGB)
    local name = baseName(spr.filename)
    if name == "" then name = "model" end
    local dir = dirName(spr.filename)
    out.filename = (dir and (dir .. "/") or "") .. name .. "-render.aseprite"
  else
    app.sprite = out
    if out.width ~= W or out.height ~= H then out:crop(0, 0, W, H) end
  end
  app.transaction("3D render", function()
    local layer = out.layers[1]
    layer.name = "render"
    while #out.frames < #images do out:newEmptyFrame() end
    while #out.frames > #images do out:deleteFrame(out.frames[#out.frames]) end
    for i, img in ipairs(images) do
      out:newCel(layer, i, img, Point(0, 0))
      out.frames[i].duration = (opts.duration or 100) / 1000
    end
    for i = #out.tags, 1, -1 do out:deleteTag(out.tags[i]) end
    if names then
      for i, n in ipairs(names) do local t = out:newTag(i, i); t.name = n end
    end
  end)
  if opts.keepFocus and prev then
    pcall(function()
      app.sprite = prev
      if prevLayer and prevLayer.sprite == prev then app.layer = prevLayer end
      if prevFrame then app.frame = prevFrame end
    end)
  end
  return out
end

-- Save a render sprite without any UI prompt. Multi-frame + .png becomes a
-- horizontal strip; .gif keeps the animation.
function K.saveRender(out, path)
  if #out.frames > 1 and path:lower():match("%.png$") then
    local W, H = out.width, out.height
    local sheet = Image(W * #out.frames, H, ColorMode.RGB)
    for i = 1, #out.frames do
      local fr = Image(W, H, ColorMode.RGB)
      fr:drawSprite(out, i)
      sheet:drawImage(fr, Point((i - 1) * W, 0))
    end
    sheet:saveAs(path)
    return
  end
  D.preserveSite(out, function()
    if path:lower():match("%.gif$") then
      -- GIF needs indexed colours; Aseprite would ask how to quantise and
      -- wait forever. Convert a throwaway copy first so nothing is asked.
      -- ...and it warns once per session that GIF can't hold everything; that
      -- alert can only be silenced through the preference (restored below).
      local restore
      pcall(function() restore = app.preferences.gif.show_alert; app.preferences.gif.show_alert = false end)
      -- palette = the 255 most used colours of all frames (+ transparent)
      local freq = {}
      for i = 1, #out.frames do
        local fr = Image(out.width, out.height, ColorMode.RGB)
        fr:drawSprite(out, i)
        for it in fr:pixels() do
          local c = it()
          if ((c >> 24) & 255) >= 128 then c = c | 0xff000000; freq[c] = (freq[c] or 0) + 1 end
        end
      end
      local list = {}
      for c in pairs(freq) do list[#list + 1] = c end
      table.sort(list, function(a, b) return freq[a] > freq[b] end)
      local pal = Palette(math.min(255, #list) + 1)
      -- index 0 is the transparent index; an alpha entry would trigger a
      -- "palette with alpha" prompt, so keep it opaque
      pal:setColor(0, Color { r = 255, g = 0, b = 255, a = 255 })
      for i = 1, math.min(255, #list) do
        local c = list[i]
        pal:setColor(i, Color { r = c & 255, g = (c >> 8) & 255, b = (c >> 16) & 255, a = 255 })
      end
      local copy = Sprite(out)
      local ok, err = pcall(function()
        app.sprite = copy
        for i = #copy.tags, 1, -1 do copy:deleteTag(copy.tags[i]) end -- GIF has no tags (another prompt)
        copy:setPalette(pal)
        app.command.ChangePixelFormat { ui = false, format = "indexed" }
        copy:saveCopyAs(path)
      end)
      pcall(function() copy:close() end)
      if restore ~= nil then pcall(function() app.preferences.gif.show_alert = restore end) end
      if not ok then error(err, 0) end
    else
      app.sprite = out
      out:saveCopyAs(path)
    end
  end)
end

local renderTargets = {}
-- A closed Sprite throws on any access (even ==), so compare inside pcall.
local function isOpen(s)
  local ok, res = pcall(function()
    for _, x in ipairs(app.sprites) do if x == s then return true end end
    return false
  end)
  return ok and res
end

function K.renderDialog(spr)
  spr = spr or app.sprite
  if not spr or not D.hasModel(spr) then return app.alert("The active sprite has no 3D model.") end
  local d = Dialog { title = "Poly 3D – Render" }
  d:combobox { id = "size", label = "Size", option = "pixel-perfect", options = { "pixel-perfect", "fixed" } }
  d:number { id = "ppu", label = "Pixels per unit", text = tostring(density(spr)), decimals = 1 }
  d:number { id = "w", label = "Fixed W / H", text = "64", decimals = 0 }
  d:number { id = "h", text = "64", decimals = 0 }
  d:number { id = "yaw", label = "Yaw / Pitch", text = "35", decimals = 1 }
  d:number { id = "pitch", text = "30", decimals = 1 }
  d:check { id = "ortho", label = "Camera", text = "Orthographic", selected = true }
  d:combobox { id = "anim", label = "Frames", option = "single",
    options = { "single", "turntable", "4 directions", "8 directions", "texture frames" } }
  d:number { id = "steps", label = "Turntable steps", text = "16", decimals = 0 }
  d:check { id = "shading", label = "Look", text = "Shading", selected = true }
  d:check { id = "outline", text = "Outline", selected = true }
  d:color { id = "olc", color = Color { r = 31, g = 26, b = 43 } }
  d:button { id = "ok", text = "Render", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  local opts = {
    yaw = r.yaw, pitch = r.pitch, ortho = r.ortho, shading = r.shading,
    outline = r.outline and string.format("#%02x%02x%02x", r.olc.red, r.olc.green, r.olc.blue) or "none",
  }
  if r.size == "fixed" then opts.w, opts.h = max(4, r.w), max(4, r.h) else opts.ppu = r.ppu end
  if r.anim == "turntable" then opts.turntable = max(2, r.steps)
  elseif r.anim == "4 directions" then opts.dirs = 4; opts.yaw = 0
  elseif r.anim == "8 directions" then opts.dirs = 8; opts.yaw = 0
  elseif r.anim == "texture frames" then opts.textureFrames = true end
  local target = renderTargets[spr.id]
  if target and not isOpen(target) then target = nil end
  renderTargets[spr.id] = K.renderToSprite(spr, D.load(spr), opts, target)
end

--------------------------------------------------------------------------------
-- OBJ export / import
--------------------------------------------------------------------------------

function K.exportObj(spr, path, opts)
  opts = opts or {}
  local scene = D.load(spr)
  local name = baseName(path)
  local dir = dirName(path) or "."
  local scale = opts.scale or 1
  if scale ~= 1 then
    for _, o in ipairs(scene.objects) do
      o.pos = V.mul(o.pos, scale)
      o.scl = V.mul(o.scl, scale)
    end
  end
  local tex = R.textureFromSprite(spr, opts.frame or 1)
  local texName = name .. ".png"
  R.dataToImage(tex):saveAs(dir .. "/" .. texName) -- edge-bled so Unity shows no seams
  local f = assert(io.open(dir .. "/" .. name .. ".mtl", "w"))
  f:write(table.concat({ "# Poly 3D for Aseprite", "newmtl " .. name, "Ka 1 1 1", "Kd 1 1 1", "Ks 0 0 0",
    "d 1", "illum 1", "map_Kd " .. texName, "" }, "\n"))
  f:close()
  local text = MS.exportObj(scene, spr.width, spr.height, name .. ".mtl", name)
  f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
  local faces = 0
  for _, o in ipairs(scene.objects) do faces = faces + #o.faces end
  return { path = path, texture = dir .. "/" .. texName, objects = #scene.objects, faces = faces }
end

-- .glb with embedded (edge-bled) texture. opts.split: write one .glb per
-- object into the folder of `path` (named after the objects), like a web
-- scene that loads and animates every prop on its own.
function K.exportGlb(spr, path, opts)
  opts = opts or {}
  local scene = D.load(spr)
  local tex = R.textureFromSprite(spr, opts.frame or 1)
  local tmp = app.fs.joinPath(app.fs.tempPath, "poly3d_tex_" .. tostring(os.time()) .. ".png")
  R.dataToImage(tex):saveAs(tmp)
  local f = assert(io.open(tmp, "rb"))
  local png = f:read("a")
  f:close()
  os.remove(tmp)
  local written = {}
  local function write(p, objs, name)
    local data = P3.gltf.build(objs, png, spr.width, spr.height, { name = name })
    local out = assert(io.open(p, "wb"))
    out:write(data)
    out:close()
    written[#written + 1] = p
  end
  local outDir = dirName(path)
  if outDir and not app.fs.isDirectory(outDir) then app.fs.makeAllDirectories(outDir) end
  if opts.split then
    local dir = dirName(path) or "."
    for _, o in ipairs(scene.objects) do
      if not o.hidden then
        local fn = o.name:gsub("[^%w%-_]", "_"):lower()
        write(dir .. "/" .. fn .. ".glb", { o }, o.name)
      end
    end
  else
    write(path, scene.objects, baseName(path))
  end
  return { files = written, objects = #scene.objects }
end

function K.exportDialog(spr)
  spr = spr or app.sprite
  if not spr or not D.hasModel(spr) then return app.alert("The active sprite has no 3D model.") end
  local name = baseName(spr.filename)
  if name == "" then name = "model" end
  local dir = dirName(spr.filename) or app.fs.userDocsPath
  local d = Dialog { title = "Poly 3D – Export OBJ" }
  d:combobox { id = "fmt", label = "Format", option = "obj (Unity, Blender)", options = { "obj (Unity, Blender)", "glb (web / three.js, Godot)" } }
  d:file { id = "path", label = "File", save = true, filename = dir .. "/" .. name .. ".obj", filetypes = { "obj", "glb" } }
  d:number { id = "scale", label = "Scale (obj)", text = "1", decimals = 3 }
  d:check { id = "split", label = "glb", text = "One .glb per object (for clickable web scenes)" }
  d:label { text = "obj: writes .obj + .mtl + .png.  glb: texture embedded, one node per object." }
  d:button { id = "ok", text = "Export", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok or not r.path or r.path == "" then return end
  local isGlb = r.fmt:sub(1, 3) == "glb"
  local path = r.path:gsub("%.[%w]+$", "") .. (isGlb and ".glb" or ".obj")
  local ok, res
  if isGlb then ok, res = pcall(K.exportGlb, spr, path, { split = r.split })
  else ok, res = pcall(K.exportObj, spr, path, { scale = r.scale }) end
  if not ok then return app.alert { title = "Poly 3D", text = "Export failed: " .. tostring(res) } end
  if isGlb then app.alert { title = "Poly 3D", text = { "Wrote " .. #res.files .. " .glb file(s):", res.files[1], #res.files > 1 and "…" or "" } }
  else app.alert { title = "Poly 3D", text = { "Exported " .. res.objects .. " objects, " .. res.faces .. " faces:", res.path, res.texture } } end
end

function K.importObj(spr, path, opts)
  opts = opts or {}
  local f = assert(io.open(path, "r"))
  local text = f:read("a")
  f:close()
  local imported = MS.importObj(text, spr.width, spr.height)
  local scene = D.load(spr)
  local needUnwrap = false
  for _, o in ipairs(imported.objects) do
    o.name = MS.uniqueName(scene, o.name)
    scene.objects[#scene.objects + 1] = o
    for _, fc in ipairs(o.faces) do
      if not fc.uv or opts.unwrap then fc.uv = nil; needUnwrap = true end
    end
  end
  if needUnwrap then U.unwrap(scene, spr.width, spr.height, { onlyMissing = true, density = density(spr), fit = true }) end
  D.commit(spr, scene, "Import OBJ")
  return #imported.objects
end

function K.importDialog()
  local spr = app.sprite
  if not spr then return app.alert("Open or create a sprite first (it becomes the texture).") end
  local d = Dialog { title = "Poly 3D – Import OBJ" }
  d:file { id = "path", label = ".obj", open = true, filetypes = { "obj" } }
  d:check { id = "unwrap", label = "", text = "Ignore file UVs (auto unwrap)", selected = false }
  d:button { id = "ok", text = "Import", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok or not r.path or r.path == "" then return end
  local ok, res = pcall(K.importObj, spr, r.path, { unwrap = r.unwrap })
  if not ok then return app.alert("Import failed: " .. tostring(res)) end
  P3.editor.open(spr)
end

--------------------------------------------------------------------------------
-- MCP command channel
--
-- Create a layer named "@p3d <commands>" (commands separated by ';'). The
-- extension runs them and renames the layer to "@p3d-ok <result>" or
-- "@p3d-err <message>". See README.md for the command list.
--------------------------------------------------------------------------------

local function parseVec(s, n)
  local out = {}
  for x in (s or ""):gmatch("[^,]+") do out[#out + 1] = tonumber(x) end
  if n and #out == 1 then for i = 2, n do out[i] = out[1] end end
  return out
end

local function parseArgs(tokens, from)
  local kv, pos = {}, {}
  for i = from, #tokens do
    local k, v = tokens[i]:match("^([%w_]+)=(.+)$")
    if k then kv[k:lower()] = v else pos[#pos + 1] = tokens[i] end
  end
  return kv, pos
end

local function hexColor(s)
  s = (s or ""):gsub("#", "")
  local r, g, b = tonumber(s:sub(1, 2), 16), tonumber(s:sub(3, 4), 16), tonumber(s:sub(5, 6), 16)
  if not (r and g and b) then error("bad colour '" .. tostring(s) .. "'") end
  return Color { r = r, g = g, b = b, a = 255 }
end

-- "Body:top" -> object, faceSet ; "Body" -> object, all faces
local function target(scene, spec)
  local name, sel = (spec or ""):match("^([^:]+):?(.*)$")
  local o = MS.findObject(scene, name or "")
  if not o then error("no object '" .. tostring(name) .. "'") end
  local fs = {}
  if sel == "" or sel == "all" then fs = MS.facesByDir(o, "all")
  else
    for part in sel:gmatch("[^+]+") do
      local idx = tonumber(part)
      if idx then fs[idx] = true
      else for k in pairs(MS.facesByDir(o, part)) do fs[k] = true end end
    end
  end
  return o, fs
end

local function hash2(x, y, seed)
  local h = (x * 374761393 + y * 668265263 + seed * 144665) & 0xffffffff
  h = ((h ~ (h >> 13)) * 1274126177) & 0xffffffff
  return ((h ~ (h >> 16)) & 0xffffffff) / 4294967295
end

-- Paint jobs restricted to the UV polygons of faces. job.kind:
--   fill (color) | noise (colors, amount, seed) | hstripes/vstripes (color, step, offset)
--   edges (color): the border texels of every face polygon
local function paintJobs(spr, jobs)
  local layer = D.paintLayer(spr)
  if not layer then error("no image layer to paint on") end
  local img = Image(spr.spec)
  local cel = layer:cel(1)
  if cel then img:drawImage(cel.image, cel.position) end
  local W, H = img.width, img.height
  for _, job in ipairs(jobs) do
    for _, item in ipairs(job.list) do
      for _, poly in ipairs(U.facePolys(item[1], item[2])) do
        local cells = U.polyCells(poly)
        local x0, y0 = math.huge, math.huge
        for _, p in ipairs(poly) do x0, y0 = min(x0, p[1]), min(y0, p[2]) end
        x0, y0 = floor(x0), floor(y0)
        local edgeSet
        if job.kind == "edges" then
          edgeSet = {}
          local inner = {}
          U.rasterCells(poly, inner, false)
          for key in pairs(cells) do
            local x, y = key:match("(-?%d+),(-?%d+)")
            x, y = tonumber(x), tonumber(y)
            if not (inner[(x - 1) .. "," .. y] and inner[(x + 1) .. "," .. y] and inner[x .. "," .. (y - 1)] and inner[x .. "," .. (y + 1)]) then
              edgeSet[key] = true
            end
          end
        end
        for key in pairs(cells) do
          local x, y = key:match("(-?%d+),(-?%d+)")
          x, y = tonumber(x), tonumber(y)
          if x >= 0 and y >= 0 and x < W and y < H then
            local c
            if job.kind == "fill" then c = job.color
            elseif job.kind == "noise" then
              if hash2(x, y, job.seed) < job.amount then
                c = job.colors[floor(hash2(y, x, job.seed + 7) * #job.colors) + 1]
              end
            elseif job.kind == "hstripes" then
              if (y - y0 - job.offset) % job.step == 0 then c = job.color end
            elseif job.kind == "vstripes" then
              if (x - x0 - job.offset) % job.step == 0 then c = job.color end
            elseif job.kind == "edges" then
              if edgeSet[key] then c = job.color end
            end
            if c then img:drawPixel(x, y, c) end
          end
        end
      end
    end
  end
  spr:newCel(layer, 1, img, Point(0, 0))
end

local function rectsInfo(scene)
  local parts = {}
  for _, o in ipairs(scene.objects) do
    local dirs = {}
    for _, dname in ipairs({ "top", "bottom", "front", "back", "left", "right" }) do
      local fs = MS.facesByDir(o, dname)
      local rc = next(fs) and U.faceRect(o, fs)
      if rc then dirs[#dirs + 1] = string.format("%s=%d,%d,%d,%d", dname, rc.x, rc.y, rc.w, rc.h) end
    end
    if #o.faces <= 16 then
      for fi in ipairs(o.faces) do
        local rc = U.faceRect(o, { [fi] = true })
        if rc then dirs[#dirs + 1] = string.format("f%d=%d,%d,%d,%d", fi, rc.x, rc.y, rc.w, rc.h) end
      end
    end
    local all = U.faceRect(o, MS.facesByDir(o, "all"))
    parts[#parts + 1] = string.format("%s[v%d f%d%s %s]", o.name, #o.verts, #o.faces,
      all and string.format(" uv=%d,%d,%d,%d", all.x, all.y, all.w, all.h) or "", table.concat(dirs, " "))
  end
  return table.concat(parts, " ")
end

-- Run a command script against a sprite. Returns a result string.
function K.runScript(spr, script)
  local scene = D.load(spr)
  local results = {}
  local paints = {}
  local renderReqs, exportReqs, guide = {}, {}, false
  local dens = density(spr)
  local touched = false

  for cmd in script:gmatch("[^;]+") do
    local tokens = {}
    for t in cmd:gmatch("%S+") do tokens[#tokens + 1] = t end
    local op = (tokens[1] or ""):lower()
    if op == "" then
    elseif op == "clear" then
      scene = MS.newScene(); touched = true
    elseif op == "add" then
      local kind = (tokens[2] or "cube"):lower()
      local kv = parseArgs(tokens, 3)
      local size = kv.size and parseVec(kv.size, 3) or { 1, 1, 1 }
      local o = MS.primitive(kind, { size = size, seg = tonumber(kv.seg), rings = tonumber(kv.rings),
        top = tonumber(kv.top), tube = tonumber(kv.tube), sides = tonumber(kv.sides) })
      o.name = MS.uniqueName(scene, kv.name or (kind:sub(1, 1):upper() .. kind:sub(2)))
      if kv.pos then o.pos = parseVec(kv.pos, 3) end
      if kv.rot then o.rot = parseVec(kv.rot, 3) end
      if kv.scl then o.scl = parseVec(kv.scl, 3) end
      if kv.unlit == "1" then o.unlit = true end
      if kv.texel then o.td = tonumber(kv.texel) end
      scene.objects[#scene.objects + 1] = o
      results[#results + 1] = "added " .. o.name
      touched = true
    elseif op == "set" then
      local o = target(scene, tokens[2])
      local kv = parseArgs(tokens, 3)
      if kv.pos then o.pos = parseVec(kv.pos, 3) end
      if kv.rot then o.rot = parseVec(kv.rot, 3) end
      if kv.scl then o.scl = parseVec(kv.scl, 3) end
      if kv.name then o.name = kv.name end
      if kv.hidden then o.hidden = kv.hidden == "1" or kv.hidden == "true" or nil end
      if kv.unlit then o.unlit = kv.unlit == "1" or kv.unlit == "true" or nil end
      if kv.texel then o.td = tonumber(kv.texel) end
      touched = true
    elseif op == "extrude" then
      local o, fs = target(scene, tokens[2])
      local dist = tonumber(tokens[3]) or 0.25
      local n = MS.regionNormal(o, fs)
      local moved = MS.extrudeFaces(o, fs)
      MS.transformVerts(o, moved, function(p) return V.add(p, V.mul(n, dist)) end)
      touched = true
    elseif op == "inset" then
      local o, fs = target(scene, tokens[2])
      MS.insetFaces(o, fs, tonumber(tokens[3]) or 0.1)
      touched = true
    elseif op == "move" or op == "vmove" then
      local o, fs = target(scene, tokens[2])
      local d = parseVec(tokens[3], 3)
      MS.transformVerts(o, MS.vertsOfFaces(o, fs), function(p) return V.add(p, d) end)
      touched = true
    elseif op == "fscale" then
      local o, fs = target(scene, tokens[2])
      local s = parseVec(tokens[3], 3)
      local vs = MS.vertsOfFaces(o, fs)
      local pts = {}
      for vi in pairs(vs) do pts[#pts + 1] = o.verts[vi] end
      local c = V.centroid(pts)
      MS.transformVerts(o, vs, function(p) return { c[1] + (p[1] - c[1]) * s[1], c[2] + (p[2] - c[2]) * s[2], c[3] + (p[3] - c[3]) * s[3] } end)
      touched = true
    elseif op == "loopcut" then
      local o = target(scene, tokens[2])
      local axis = ({ x = 1, y = 2, z = 3 })[(tokens[3] or "y"):lower()] or 2
      local cuts = tonumber(tokens[4]) or 1
      -- pick the longest edge parallel to the axis
      local best, bl
      for _, e in pairs(MS.edges(o)) do
        local d = V.sub(o.verts[e.b], o.verts[e.a])
        local l = V.len(d)
        if l > 1e-6 and abs(d[axis]) / l > 0.95 and (not bl or l > bl) then best, bl = e, l end
      end
      if not best then error("no edge along " .. (tokens[3] or "y") .. " in " .. o.name) end
      MS.loopCut(o, best.a, best.b, cuts)
      touched = true
    elseif op == "subdivide" then
      local o, fs = target(scene, tokens[2]); MS.subdivide(o, fs); touched = true
    elseif op == "delete" then
      local spec = tokens[2] or ""
      if spec:find(":") then
        local o, fs = target(scene, spec); MS.deleteFaces(o, fs)
      else
        local o, idx = MS.findObject(scene, spec)
        if not o then error("no object '" .. spec .. "'") end
        table.remove(scene.objects, idx)
      end
      touched = true
    elseif op == "mirror" then
      local o = target(scene, tokens[2]); MS.mirrorX(o); touched = true
    elseif op == "flip" then
      local o, fs = target(scene, tokens[2]); MS.flipFaces(o, fs); touched = true
    elseif op == "duplicate" then
      local o = target(scene, tokens[2])
      local kv = parseArgs(tokens, 3)
      local c = MS.copyObject(o)
      c.name = MS.uniqueName(scene, kv.name or o.name)
      if kv.pos then c.pos = parseVec(kv.pos, 3) end
      if kv.rot then c.rot = parseVec(kv.rot, 3) end
      if kv.scl then c.scl = parseVec(kv.scl, 3) end
      scene.objects[#scene.objects + 1] = c
      results[#results + 1] = "added " .. c.name
      touched = true
    elseif op == "join" then
      local a = target(scene, tokens[2])
      for i = 3, #tokens do
        local b, idx = MS.findObject(scene, tokens[i])
        if b then MS.join(a, b); table.remove(scene.objects, idx) end
      end
      touched = true
    elseif op == "density" then
      dens = tonumber(tokens[2]) or dens
    elseif op == "unwrap" then
      local kv = parseArgs(tokens, 2)
      dens = tonumber(kv.density) or dens
      if kv.canvas then
        local sz = parseVec(kv.canvas, 2)
        spr:crop(0, 0, sz[1], sz[2])
      end
      local res = U.unwrap(scene, spr.width, spr.height, { density = dens, fit = true, onlyMissing = kv.new == "1" })
      if not res.ok then error("UVs do not fit; use unwrap canvas=W,H") end
      results[#results + 1] = string.format("unwrap %d islands @%.1fpx", res.islands, res.density)
      dens = res.density
      if kv.fill then
        local list = {}
        for _, o in ipairs(scene.objects) do list[#list + 1] = { o, MS.facesByDir(o, "all") } end
        paints[#paints + 1] = { kind = "fill", list = list, color = hexColor(kv.fill) }
      end
      touched = true
    elseif op == "fill" then
      local o, fs = target(scene, tokens[2])
      paints[#paints + 1] = { kind = "fill", list = { { o, fs } }, color = hexColor(tokens[3]) }
    elseif op == "noise" then
      local o, fs = target(scene, tokens[2])
      local cols = {}
      for c in (tokens[3] or ""):gmatch("[^,]+") do cols[#cols + 1] = hexColor(c) end
      paints[#paints + 1] = { kind = "noise", list = { { o, fs } }, colors = cols,
        amount = tonumber(tokens[4]) or 0.2, seed = tonumber(tokens[5]) or 1 }
    elseif op == "hstripes" or op == "vstripes" then
      local o, fs = target(scene, tokens[2])
      paints[#paints + 1] = { kind = op, list = { { o, fs } }, color = hexColor(tokens[3]),
        step = max(1, tonumber(tokens[4]) or 3), offset = tonumber(tokens[5]) or 0 }
    elseif op == "edges" then
      local o, fs = target(scene, tokens[2])
      paints[#paints + 1] = { kind = "edges", list = { { o, fs } }, color = hexColor(tokens[3]) }
    elseif op == "guide" then
      guide = true
    elseif op == "info" then
      results[#results + 1] = rectsInfo(scene)
    elseif op == "render" then
      local kv = parseArgs(tokens, 2)
      renderReqs[#renderReqs + 1] = kv
    elseif op == "export" then
      local kv = parseArgs(tokens, 3)
      exportReqs[#exportReqs + 1] = { path = tokens[2], split = kv.split == "1" }
    else
      error("unknown command '" .. op .. "'")
    end
  end

  -- faces without UVs get a place automatically
  local missing = false
  for _, o in ipairs(scene.objects) do for _, f in ipairs(o.faces) do if not f.uv then missing = true end end end
  if missing then U.unwrap(scene, spr.width, spr.height, { onlyMissing = true, density = dens, fit = true }) end

  if touched or #paints > 0 then
    D.commit(spr, scene, "3D (MCP)", function()
      spr.properties.p3dDensity = dens
      if #paints > 0 then paintJobs(spr, paints) end
    end)
  end
  if guide then P3.editor.updateGuide(spr, scene, true) end
  for _, req in ipairs(exportReqs) do
    if req.path:lower():match("%.glb$") then
      local r = K.exportGlb(spr, req.path, { split = req.split })
      results[#results + 1] = "exported " .. #r.files .. " glb"
    else
      local r = K.exportObj(spr, req.path)
      results[#results + 1] = "exported " .. r.path
    end
  end
  for _, kv in ipairs(renderReqs) do
    local opts = {
      yaw = tonumber(kv.yaw), pitch = tonumber(kv.pitch), ppu = tonumber(kv.ppu),
      w = tonumber(kv.w), h = tonumber(kv.h), turntable = tonumber(kv.turntable), dirs = tonumber(kv.dirs),
      outline = kv.outline, ortho = kv.ortho ~= "0", shading = kv.shading ~= "0", keepFocus = true,
      lines = kv.lines ~= "0",
    }
    local tgt = renderTargets[spr.id]
    if tgt and not isOpen(tgt) then tgt = nil end
    local out = K.renderToSprite(spr, scene, opts, tgt)
    renderTargets[spr.id] = out
    if kv.path then K.saveRender(out, kv.path); results[#results + 1] = "saved " .. kv.path end
    results[#results + 1] = string.format("render #%d %dx%d %df", out.id, out.width, out.height, #out.frames)
  end
  if P3.editor.isOpen() and P3.editor.sprite() == spr then P3.editor.reload() end
  return table.concat(results, " | ")
end

local pending = {}
local timer
local busy = false

local function processSprite(spr)
  local cmds = {}
  local function walk(layers)
    for _, l in ipairs(layers) do
      if l.name:sub(1, 5) == "@p3d " then cmds[#cmds + 1] = l end
      if l.isGroup then walk(l.layers) end
    end
  end
  walk(spr.layers)
  for _, layer in ipairs(cmds) do
    local script = layer.name:sub(6)
    local ok, res = pcall(K.runScript, spr, script)
    local label = ok and ("@p3d-ok " .. (res ~= "" and res or "done")) or ("@p3d-err " .. tostring(res):gsub("\n", " "))
    D.preserveSite(spr, function()
      app.sprite = spr
      app.transaction("3D command result", function()
        layer.name = label:sub(1, 60000)
        layer.isVisible = false
      end)
    end)
  end
end

local function flush()
  if busy then
    -- re-entered from a nested event loop (e.g. while saving): try again later
    if timer then timer:start() end
    return
  end
  if timer then timer:stop() end
  busy = true
  local list = {}
  for spr in pairs(pending) do list[#list + 1] = spr end
  pending = {}
  for _, spr in ipairs(list) do
    local ok, err = pcall(function()
      if isOpen(spr) then processSprite(spr) end
    end)
    if not ok then print("Poly 3D command error: " .. tostring(err)) end
  end
  busy = false
end

local watched = {}
local function schedule(spr)
  pending[spr] = true
  if not timer then timer = Timer { interval = 0.15, ontick = flush } end
  timer:stop(); timer:start()
end

function K.watch(spr)
  if not spr then return end
  local ok, id = pcall(function() return spr.id end)
  if not ok or watched[id] then return end
  watched[id] = true
  spr.events:on("change", function() schedule(spr) end)
  -- a sprite may already contain commands (e.g. created then opened)
  schedule(spr)
end

function K.onSiteChange()
  if app.sprite then K.watch(app.sprite) end
end

function K.stop() if timer then timer:stop() end end

function K.help()
  app.alert { title = "Poly 3D – Shortcuts", text = {
    "Tab  Object / Edit mode      P  Paint mode      1/2/3  Vert / Edge / Face",
    "G / R / S  move, rotate, scale  (then X/Y/Z = axis, Ctrl = snap, click/Enter = ok, Esc = cancel)",
    "E extrude · I inset · Ctrl+R loop cut (hovered edge) · M merge · F make face",
    "Shift+D duplicate · X/Delete delete · A select all · L select linked · H hide, Alt+H unhide",
    "Shift+A add mesh · U unwrap · Ctrl+J join · Ctrl/Cmd+Z undo",
    "Right/Middle drag or Alt+Left orbit · Shift+drag pan · Wheel zoom · Numpad 1/3/7 views, 5 ortho",
    "",
    "Paint: uses Aseprite's current tool (pencil, eraser, spray) and brush.",
    "Paint bucket fills the clicked face (Shift: whole object). Alt+click picks a colour.",
    "The sprite is the texture: you can also paint it directly in Aseprite (UV Guide shows the layout).",
  } }
end

return K
