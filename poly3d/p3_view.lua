-- Live 3D view: a normal Aseprite tab that shows the model as pixel art.
--
-- * The view is an ordinary sprite, so every Aseprite tool works on it
--   (pencil, brush, bucket, shading ink, selections, eyedropper ...).
--   Pixels painted on the model are projected back onto the texture.
-- * Hand tool / Space+drag / middle mouse / two-finger swipe rotates the
--   model, the mouse wheel / pinch zooms the 3D camera.
-- * Undo, Save and Close in the view tab act on the model file.
-- * Files named *.3d.aseprite open straight into this view.
local V, MS, U, R, D = P3.math, P3.mesh, P3.uv, P3.render, P3.doc
local W3 = {}
local floor, ceil, max, min, abs, sqrt = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt

local recs = {}          -- one record per open model with a 3D view
local panel              -- the side panel dialog
local panelRec
local pollTimer
local BG = R.pack(44, 42, 56)
local OUTLINE = R.pack(255, 170, 60)

local function isOpen(s)
  if not s then return false end
  for _, x in ipairs(app.sprites) do
    local ok, same = pcall(function() return x == s end)
    if ok and same then return true end
  end
  return false
end

local function recOfView(s)
  if not s then return nil end
  for _, r in ipairs(recs) do if r.view == s then return r end end
end
local function recOfModel(s)
  if not s then return nil end
  for _, r in ipairs(recs) do if r.model == s then return r end end
end
W3.recOfView, W3.recOfModel = recOfView, recOfModel

local seen = {} -- model sprites that already got their automatic 3D tab
local function wasSeen(s)
  for i = #seen, 1, -1 do
    if not isOpen(seen[i]) then table.remove(seen, i) elseif seen[i] == s then return true end
  end
  return false
end

function W3.isModelFile(s)
  local ok, fn = pcall(function() return s.filename end)
  return ok and type(fn) == "string" and fn:lower():match("%.3d%.aseprite$") ~= nil
end

-- run fn outside of the current event (Aseprite events must not re-enter)
local liveTimers = {} -- keep pending timers referenced (GC would drop them)
local function defer(fn, delay)
  local t
  t = Timer { interval = delay or 0.01, ontick = function()
    t:stop()
    liveTimers[t] = nil
    local ok, err = pcall(fn)
    if not ok then print("Poly 3D: " .. tostring(err)); if W3.debug then W3.debug("ERR " .. tostring(err)) end end
  end }
  liveTimers[t] = true
  t:start()
end

local function density(spr)
  local ok, d = pcall(function() return spr.properties.p3dDensity end)
  return (ok and tonumber(d)) or 16
end

local function baseTitle(spr)
  local fn = (spr.filename or "Model"):match("([^/\\]+)$") or "Model"
  return (fn:gsub("%.3d%.aseprite$", ""):gsub("%.aseprite$", ""):gsub("%.ase$", ""))
end

--------------------------------------------------------------------------------
-- Camera
--------------------------------------------------------------------------------

local function sceneBox(scene, list)
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  for _, o in ipairs(list or scene.objects) do
    if not o.hidden then
      local a, b = MS.bounds(o, MS.worldVerts(o))
      for k = 1, 3 do lo[k] = min(lo[k], a[k]); hi[k] = max(hi[k], b[k]) end
    end
  end
  if lo[1] == math.huge then return { -0.5, 0, -0.5 }, { 0.5, 1, 0.5 } end
  return lo, hi
end

local function frameAll(rec, list)
  local lo, hi = sceneBox(rec.scene, list)
  rec.cam.target = V.mul(V.add(lo, hi), 0.5)
  local size = max(0.5, V.len(V.sub(hi, lo)))
  rec.cam.dist = size * 1.7 + 0.5
  -- ortho: fit the bounding sphere into the shorter side of the canvas
  -- (orthoSize = half the visible height in world units)
  local aspect = rec.view and (rec.view.width / rec.view.height) or 1.5
  rec.cam.orthoSize = size * 0.56 / min(1, aspect)
  local ext = 1
  for k = 1, 3, 2 do ext = max(ext, abs(lo[k]), abs(hi[k])) end
  rec.groundSize = ceil(ext) + 1
end

local function zoomCam(rec, f)
  rec.cam.dist = max(0.3, min(200, rec.cam.dist / f))
  rec.cam.orthoSize = max(0.05, (rec.cam.orthoSize or rec.cam.dist * 0.8) / f)
end

-- 1 texel = 1 screen pixel (ortho)
local function pixelExact(rec)
  rec.cam.ortho = true
  rec.cam.orthoSize = rec.view.height / (2 * density(rec.model))
end

--------------------------------------------------------------------------------
-- Rendering into the view sprite
--------------------------------------------------------------------------------

local function viewLayer(rec)
  local layers = rec.view.layers
  return layers[1]
end

local function ensureData(rec)
  if not rec.scene then rec.scene = D.load(rec.model) end
  if not rec.tex then rec.tex = R.textureFromSprite(rec.model, 1) end
end

local function render(rec)
  if not (isOpen(rec.view) and isOpen(rec.model)) then return end
  ensureData(rec)
  local W, H = rec.view.width, rec.view.height
  local C = R.setupCamera(rec.cam, W, H)
  local buf = R.renderScene(rec.scene, C, W, H, {
    tex = rec.tex, pick = true, texels = true, unlit = not rec.shading, cull = false,
    ground = rec.ground, groundSize = rec.groundSize or 4, groundColors = { R.pack(62, 60, 78), R.pack(55, 53, 70) },
  })
  -- outline of the object chosen in the panel
  local selIdx
  for oi, o in ipairs(rec.scene.objects) do if o.name == rec.selName then selIdx = oi end end
  if selIdx and rec.showSel then
    local pick, color, add = buf.pick, buf.color, {}
    for i, id in pairs(pick) do
      if id // 65536 == selIdx then
        local x, y = i % W, i // W
        local function other(j) local p = pick[j]; return not p or p // 65536 ~= selIdx end
        if x == 0 or other(i - 1) or x == W - 1 or other(i + 1) or y == 0 or other(i - W) or y == H - 1 or other(i + W) then
          add[i] = OUTLINE
        end
      end
    end
    for i, c in pairs(add) do color[i] = c end
  end
  rec.buf, rec.C = buf, C
  local img = R.toImage(buf, BG)
  rec.last = img.bytes
  rec.writing = true
  local ok, err = pcall(function()
    local layer = viewLayer(rec)
    local cel = layer:cel(1)
    if cel and cel.position.x == 0 and cel.position.y == 0 and cel.image.width == W and cel.image.height == H then
      cel.image:drawImage(img, Point(0, 0), 255, BlendMode.SRC)
    else
      rec.view:newCel(layer, 1, img, Point(0, 0))
    end
  end)
  rec.writing = false
  if not ok then print("Poly 3D view: " .. tostring(err)) end
  if panel and panelRec == rec then pcall(function() panel:repaint() end) end
end
W3.render = render

local pendingRender = {}
local function scheduleRender(rec, reload)
  if reload then rec.scene, rec.tex = nil, nil end
  if pendingRender[rec] then return end
  pendingRender[rec] = true
  defer(function() pendingRender[rec] = nil; render(rec) end, 0.03)
end

--------------------------------------------------------------------------------
-- Painting: view pixels -> texture texels
--------------------------------------------------------------------------------

local function paletteInfo(spr)
  local set, list = {}, {}
  pcall(function()
    local pal = spr.palettes[1]
    for i = 0, #pal - 1 do
      local c = pal:getColor(i)
      if c.alpha > 0 then
        local v = R.pack(c.red, c.green, c.blue, 255)
        if not set[v] then set[v] = true; list[#list + 1] = v end
      end
    end
  end)
  return set, list
end

local function rgb(c) return c & 255, (c >> 8) & 255, (c >> 16) & 255 end

-- Colour to store in the texture for a pixel painted with `c` on a surface
-- shaded with factor `k`: palette colours are taken as they are, other
-- colours (e.g. picked with the eyedropper from the shaded view) are
-- un-shaded, so painting them back gives the original texel colour.
local function resolveColor(c, k, palSet, palList, shading)
  c = c | 0xff000000
  if not shading or k == 1 or palSet[c] then return c end
  local tr, tg, tb = rgb(c)
  local cr, cg, cb = tr, tg, tb
  for _ = 1, 8 do
    local sr, sg, sb = rgb(R.shadeColor(R.pack(floor(cr + 0.5), floor(cg + 0.5), floor(cb + 0.5), 255), k))
    cr = max(0, min(255, cr + (tr - sr)))
    cg = max(0, min(255, cg + (tg - sg)))
    cb = max(0, min(255, cb + (tb - sb)))
  end
  local best, bd = nil, 24 * 24 * 3
  for _, p in ipairs(palList) do
    local pr, pg, pb = rgb(p)
    local d = (pr - cr) ^ 2 + (pg - cg) ^ 2 + (pb - cb) ^ 2
    if d < bd then best, bd = p, d end
  end
  return best or R.pack(floor(cr + 0.5), floor(cg + 0.5), floor(cb + 0.5), 255)
end

local function applyPaint(rec)
  if not (isOpen(rec.view) and isOpen(rec.model)) or not rec.buf then return end
  local layer = viewLayer(rec)
  local cel = layer and layer:cel(1)
  local W, H = rec.view.width, rec.view.height
  local now
  if cel then
    local full = Image(W, H, ColorMode.RGB)
    full:drawImage(cel.image, cel.position, 255, BlendMode.SRC)
    now = full.bytes
  end
  local last = rec.last
  if not now or not last or #now ~= #last then return render(rec) end
  if now == last then return end
  ensureData(rec)
  local buf, tex = rec.buf, rec.tex
  local tw, th = tex.w, tex.h
  local pick, texel, shade = buf.pick, buf.texel, buf.shade
  local palSet, palList = paletteInfo(rec.model)
  local unpack = string.unpack
  local changes, n = {}, 0
  local cache = {}
  local function put(tx, ty, col)
    if tx >= 0 and ty >= 0 and tx < tw and ty < th then
      local t = ty * tw + tx
      if not changes[t] then n = n + 1 end
      changes[t] = col
    end
  end
  local rowBytes = W * 4
  for y = 0, H - 1 do
    local a = y * rowBytes + 1
    if now:sub(a, a + rowBytes - 1) ~= last:sub(a, a + rowBytes - 1) then
      for x = 0, W - 1 do
        local p = a + x * 4
        local c = unpack("<I4", now, p)
        if c ~= unpack("<I4", last, p) and ((c >> 24) & 255) >= 128 then
          local i = y * W + x
          local pid, tix = pick[i], texel[i]
          if pid and pid > 0 and tix then
            local k = shade[i] or 1
            local key = c .. ":" .. k
            local col = cache[key]
            if not col then col = resolveColor(c, k, palSet, palList, rec.shading); cache[key] = col end
            local tx, ty = tix % tw, tix // tw
            -- when one screen pixel covers several texels, fill the whole
            -- footprint up to the neighbouring pixels' texels
            local rT = (x < W - 1 and pick[i + 1] == pid) and texel[i + 1]
            local dT = (y < H - 1 and pick[i + W] == pid) and texel[i + W]
            local ax, ay = rT and (rT % tw - tx) or 0, rT and (rT // tw - ty) or 0
            local bx, by = dT and (dT % tw - tx) or 0, dT and (dT // tw - ty) or 0
            local sa = max(abs(ax), abs(ay))
            local sb = max(abs(bx), abs(by))
            if sa <= 1 and sb <= 1 then
              put(tx, ty, col)
            else
              sa, sb = max(1, sa), max(1, sb)
              for ia = 0, sa - 1 do
                for ib = 0, sb - 1 do
                  put(floor(tx + ax * ia / sa + bx * ib / sb + 0.5), floor(ty + ay * ia / sa + by * ib / sb + 0.5), col)
                end
              end
            end
          end
        end
      end
    end
  end
  if n > 0 then
    local mlayer = D.paintLayer(rec.model)
    if mlayer then
      local img = Image(rec.model.width, rec.model.height, ColorMode.RGB)
      local mcel = mlayer:cel(1)
      if mcel then img:drawImage(mcel.image, mcel.position, 255, BlendMode.SRC) end
      for t, col in pairs(changes) do
        img:drawPixel(t % tw, t // tw, col)
        tex.data[t] = col
      end
      rec.selfChange = true
      local ok, err = pcall(function() rec.model:newCel(mlayer, 1, img, Point(0, 0)) end)
      rec.selfChange = false
      if not ok then print("Poly 3D paint: " .. tostring(err)) end
    end
  end
  render(rec)
end
W3.applyPaint = applyPaint

--------------------------------------------------------------------------------
-- Model edits from the panel
--------------------------------------------------------------------------------

local function commitScene(rec, label, keepFields)
  local spr, scene = rec.model, rec.scene
  local missing = {}
  for _, o in ipairs(scene.objects) do
    for fi, f in ipairs(o.faces) do if not f.uv then missing[#missing + 1] = { o, fi } end end
  end
  local extra
  if #missing > 0 then
    local res = U.unwrap(scene, spr.width, spr.height, { onlyMissing = true, density = density(spr), fit = true })
    if res.ok then
      local polys = {}
      for _, m in ipairs(missing) do
        local f = m[1].faces[m[2]]
        if f and f.uv then
          local p = {}
          for k, t in ipairs(f.uv) do p[k] = { t[1], t[2] } end
          polys[#polys + 1] = p
        end
      end
      local col = rec.newColor or app.fgColor
      extra = function()
        local layer = D.paintLayer(spr)
        if not layer then return end
        local img = Image(spr.spec)
        local cel = layer:cel(1)
        if cel then img:drawImage(cel.image, cel.position) end
        U.fillPolys(img, polys, col)
        spr:newCel(layer, 1, img, Point(0, 0))
      end
    else
      W3.hint("Texture is full – enlarge the texture (Sprite > Canvas Size on the texture tab).")
    end
  end
  rec.selfChange = true
  local ok, err = pcall(D.commit, spr, scene, label, extra)
  rec.selfChange = false
  if not ok then print("Poly 3D: " .. tostring(err)) end
  rec.tex = nil
  render(rec)
  if not keepFields then W3.refreshPanel() end
end

local function selObj(rec)
  ensureData(rec)
  for _, o in ipairs(rec.scene.objects) do if o.name == rec.selName then return o end end
end

-- Faces covered (mostly) by the Aseprite selection in the view tab.
local function selectedFaces(rec)
  local sel = rec.view.selection
  if not sel or sel.isEmpty or not rec.buf then return nil end
  local b = sel.bounds
  local W = rec.view.width
  local inside, total = {}, {}
  for i, id in pairs(rec.buf.pick) do if id > 0 then total[id] = (total[id] or 0) + 1 end end
  for y = b.y, b.y + b.height - 1 do
    for x = b.x, b.x + b.width - 1 do
      local id = rec.buf.pick[y * W + x]
      if id and id > 0 and sel:contains(x, y) then inside[id] = (inside[id] or 0) + 1 end
    end
  end
  -- object with the most selected pixels
  local per = {}
  for id, c in pairs(inside) do local oi = id // 65536; per[oi] = (per[oi] or 0) + c end
  local bestO, bc = nil, 0
  for oi, c in pairs(per) do if c > bc then bestO, bc = oi, c end end
  if not bestO then return nil end
  local faces = {}
  local selTotal = 0
  for _, c in pairs(inside) do selTotal = selTotal + c end
  for id, c in pairs(inside) do
    -- a face counts when the selection covers most of it, or when the
    -- selection lies mostly on that face (a quick click/box inside it)
    if id // 65536 == bestO and (c / total[id] >= 0.4 or c / selTotal >= 0.5) then faces[id % 65536] = true end
  end
  if not next(faces) then return nil end
  return rec.scene.objects[bestO], faces
end

local function needSel(rec)
  local o, faces = selectedFaces(rec)
  if not o then
    W3.hint("First select faces in the 3D view (e.g. Magic Wand or Marquee), then click again.")
  end
  return o, faces
end

local OPS = {}
function OPS.extrude(rec, amount)
  local o, faces = needSel(rec)
  if not o then return end
  local n = MS.regionNormal(o, faces)
  local moved = MS.extrudeFaces(o, faces)
  -- amount is in world units; convert to local along the normal
  local s = (abs(o.scl[1]) + abs(o.scl[2]) + abs(o.scl[3])) / 3
  local d = V.mul(n, amount / max(1e-6, s))
  for vi in pairs(moved) do o.verts[vi] = V.add(o.verts[vi], d) end
  rec.selName = o.name
  commitScene(rec, "3D extrude")
end
function OPS.inset(rec, amount)
  local o, faces = needSel(rec)
  if not o then return end
  MS.insetFaces(o, faces, amount)
  rec.selName = o.name
  commitScene(rec, "3D inset")
end
function OPS.deleteFaces(rec)
  local o, faces = needSel(rec)
  if not o then return end
  MS.deleteFaces(o, faces)
  commitScene(rec, "3D delete faces")
end
function OPS.fillSel(rec)
  local o, faces = needSel(rec)
  if not o then return end
  OPS.fill(rec, o, faces)
end
function OPS.fill(rec, o, faces)
  local spr = rec.model
  local layer = D.paintLayer(spr)
  if not layer then return end
  local polys = U.facePolys(o, faces)
  local img = Image(spr.spec)
  local cel = layer:cel(1)
  if cel then img:drawImage(cel.image, cel.position) end
  U.fillPolys(img, polys, app.fgColor)
  rec.selfChange = true
  pcall(function() spr:newCel(layer, 1, img, Point(0, 0)) end)
  rec.selfChange = false
  rec.tex = nil
  render(rec)
end
W3.OPS = OPS

local function addObject(rec, kind)
  ensureData(rec)
  local o = MS.primitive(kind, { size = { 1, 1, 1 } })
  o.name = MS.uniqueName(rec.scene, kind:sub(1, 1):upper() .. kind:sub(2))
  local t = rec.cam.target or { 0, 0, 0 }
  o.pos = { floor(t[1] * 4 + 0.5) / 4, 0, floor(t[3] * 4 + 0.5) / 4 }
  rec.scene.objects[#rec.scene.objects + 1] = o
  rec.selName = o.name
  rec.newColor = app.fgColor
  commitScene(rec, "3D add " .. kind)
  rec.newColor = nil
end
W3.addObject = addObject

--------------------------------------------------------------------------------
-- Opening / closing views
--------------------------------------------------------------------------------

-- Rough size of the editor area (display units) from the active editor.
local function editorArea()
  local winW, winH = 900, 600
  pcall(function() winW, winH = app.window.width, app.window.height end)
  local cx, cy = winW * 0.55, winH * 0.45
  pcall(function()
    local e = app.editor
    if e and e.sprite then
      local mp, sp, z, sc = e.mousePos, e.spritePos, e.zoom, e.scroll
      local ox, oy = mp.x - sp.x * z, mp.y - sp.y * z
      cx, cy = ox + sc.x * z, oy + sc.y * z
    end
  end)
  cx = max(winW * 0.3, min(winW * 0.75, cx))
  cy = max(winH * 0.25, min(winH * 0.7, cy))
  local w = 2 * (winW - 26 - cx)
  local h = 2 * (cy - winH * 0.11)
  return max(200, w), max(140, h)
end

local function centerEditor(rec)
  pcall(function()
    local e = app.editor
    if e and e.sprite == rec.view then
      if abs(e.zoom - rec.pz) > 1e-3 then e.zoom = rec.pz end
      e.scroll = { x = rec.view.width / 2, y = rec.view.height / 2 }
    end
  end)
end

local function setViewName(rec)
  pcall(function() rec.view.filename = baseTitle(rec.model) .. " · 3D" end)
end

function W3.resizeView(rec, pz)
  rec.pz = max(1, min(12, pz or rec.pz))
  local aw, ah = rec.areaW or 640, rec.areaH or 400
  local w, h = max(64, floor(aw * 0.94 / rec.pz)), max(48, floor(ah * 0.92 / rec.pz))
  if rec.view.width ~= w or rec.view.height ~= h then
    rec.writing = true
    pcall(function() rec.view:resize(w, h) end)
    rec.writing = false
  end
  render(rec)
  centerEditor(rec)
end

local function attachListeners(rec)
  rec.viewListener = rec.view.events:on("change", function(ev)
    if rec.writing then return end
    if ev and ev.fromUndo then scheduleRender(rec); return end
    if rec.applyPending then return end
    rec.applyPending = true
    defer(function() rec.applyPending = false; applyPaint(rec) end, 0.01)
  end)
  rec.modelListener = rec.model.events:on("change", function()
    if rec.selfChange then return end
    scheduleRender(rec, true)
    if panel and panelRec == rec then defer(W3.refreshPanel, 0.05) end
  end)
end

function W3.open(model, opts)
  opts = opts or {}
  local rec = recOfModel(model)
  if rec and isOpen(rec.view) then
    app.sprite = rec.view
    W3.showPanel(rec)
    return rec
  end
  if rec then W3.forget(rec) end
  local aw, ah = editorArea()
  local pz = opts.pz or max(2, min(6, floor(aw / 300 + 0.5)))
  if not wasSeen(model) then seen[#seen + 1] = model end
  rec = {
    model = model, pz = pz, areaW = aw, areaH = ah, shading = true, ground = true, showSel = true,
    cam = { target = { 0, 0.5, 0 }, yaw = 40, pitch = 30, dist = 4, fov = 35, ortho = true },
  }
  -- camera stored with the model (not undoable, just a preference)
  pcall(function()
    local c = model.properties.p3dView
    if type(c) == "string" then
      local y, p, o, tx, ty, tz, os_ = c:match("([%-%d%.]+) ([%-%d%.]+) (%d) ([%-%d%.]+) ([%-%d%.]+) ([%-%d%.]+) ([%-%d%.]+)")
      if y then
        rec.cam.yaw, rec.cam.pitch, rec.cam.ortho = tonumber(y), tonumber(p), o == "1"
        rec.cam.target, rec.cam.orthoSize = { tonumber(tx), tonumber(ty), tonumber(tz) }, tonumber(os_)
        rec.cam.dist = rec.cam.orthoSize / 0.6
        rec.camLoaded = true
      end
    end
  end)
  local w, h = max(64, floor(aw * 0.94 / pz)), max(48, floor(ah * 0.92 / pz))
  local view = Sprite(w, h, ColorMode.RGB)
  rec.view = view
  view.layers[1].name = "3D"
  recs[#recs + 1] = rec
  setViewName(rec)
  ensureData(rec)
  if not rec.camLoaded then frameAll(rec) end
  render(rec)
  attachListeners(rec)
  app.sprite = view
  centerEditor(rec)
  defer(function() centerEditor(rec) end, 0.05)
  W3.startPolling()
  W3.showPanel(rec)
  return rec
end

function W3.forget(rec)
  pcall(function() rec.view.events:off(rec.viewListener) end)
  pcall(function() rec.model.events:off(rec.modelListener) end)
  for i, r in ipairs(recs) do if r == rec then table.remove(recs, i) break end end
  if panelRec == rec then W3.hidePanel() end
end

local function saveCam(rec)
  pcall(function()
    local c, t = rec.cam, rec.cam.target
    local s = string.format("%.2f %.2f %d %.3f %.3f %.3f %.3f", c.yaw, c.pitch, c.ortho and 1 or 0, t[1], t[2], t[3], c.orthoSize or c.dist * 0.6)
    if rec.model.properties.p3dView ~= s then rec.model.properties.p3dView = s end
  end)
end

function W3.closeView(rec)
  if W3.debug then W3.debug("closeView") end
  saveCam(rec)
  local v = rec.view
  W3.forget(rec)
  if isOpen(v) then pcall(function() v:close() end) end
end

function W3.closeAll()
  for i = #recs, 1, -1 do W3.closeView(recs[i]) end
end

--------------------------------------------------------------------------------
-- Navigation by polling the editor (hand tool / wheel act on the 3D camera)
--------------------------------------------------------------------------------

local function poll()
  local s = app.sprite
  local rec = recOfView(s)
  if not rec then return end
  local ok, e = pcall(function() return app.editor end)
  if not ok or not e then return end
  local ok2, same = pcall(function() return e.sprite == rec.view end)
  if not ok2 or not same then return end
  local z, sc = e.zoom, e.scroll
  local cx, cy = rec.view.width / 2, rec.view.height / 2
  if abs(z - rec.pz) > 1e-3 then
    zoomCam(rec, z / rec.pz)
    e.zoom = rec.pz
    e.scroll = { x = cx, y = cy }
    render(rec)
    return
  end
  local dx, dy = sc.x - cx, sc.y - cy
  if abs(dx) > 0.05 or abs(dy) > 0.05 then
    -- hand dragged right -> scroll decreases -> model turns like grabbed
    local mx, my = -dx * z, -dy * z
    rec.cam.yaw = (rec.cam.yaw - mx * 0.6) % 360
    rec.cam.pitch = max(-89.5, min(89.5, rec.cam.pitch + my * 0.5))
    e.scroll = { x = cx, y = cy }
    render(rec)
  end
end
W3._poll = poll

function W3.startPolling()
  if pollTimer then return end
  pollTimer = Timer { interval = 0.035, ontick = function()
    local ok, err = pcall(poll)
    if not ok then print("Poly 3D nav: " .. tostring(err)) end
  end }
  pollTimer:start()
end

function W3.stop()
  if pollTimer then pollTimer:stop(); pollTimer = nil end
  for _, rec in ipairs(recs) do saveCam(rec) end
  W3.hidePanel()
end

--------------------------------------------------------------------------------
-- Command redirection (Undo / Save / Close inside the view tab)
--------------------------------------------------------------------------------

local function withModel(rec, fn)
  local v = rec.view
  app.sprite = rec.model
  local ok, err = pcall(fn)
  if isOpen(v) then app.sprite = v end
  if not ok then print("Poly 3D: " .. tostring(err)) end
end

function W3.saveModel(rec, as)
  saveCam(rec)
  local m = rec.model
  local fn = m.filename or ""
  if as or not fn:find("[/\\]") then
    withModel(rec, function() app.command.SaveFileAs() end)
  else
    withModel(rec, function() app.command.SaveFile() end)
  end
  setViewName(rec)
end

function W3.onBeforeCommand(ev)
  local name = ev.name
  if W3.debug then W3.debug(name) end
  if name == "Exit" or name == "CloseAllFiles" then
    W3.closeAll()
    return
  end
  local rec = recOfView(app.sprite)
  if not rec then return end
  if name == "Undo" or name == "Redo" then
    ev:stopPropagation()
    defer(function()
      withModel(rec, function() if name == "Undo" then app.undo() else app.redo() end end)
      scheduleRender(rec, true)
    end)
  elseif name == "SaveFile" or name == "SaveFileAs" or name == "SaveFileCopyAs" then
    ev:stopPropagation()
    defer(function() W3.saveModel(rec, name ~= "SaveFile") end)
  elseif name == "CloseFile" then
    ev:stopPropagation()
    defer(function() W3.closeView(rec) end)
  elseif name == "SpriteSize" or name == "CanvasSize" or name == "ChangePixelFormat" or name == "NewFrame"
    or name == "NewLayer" or name == "Flip" or name == "Rotate" then
    ev:stopPropagation()
    W3.hint("The 3D tab is a live view – use the Poly 3D panel (pixel size) or the texture tab for that.")
  end
end

-- keep views in sync with their models; auto-open *.3d.aseprite files
local opening = false
function W3.onSiteChange()
  for i = #recs, 1, -1 do
    local r = recs[i]
    if not isOpen(r.model) then
      local v = r.view
      W3.forget(r)
      if isOpen(v) then defer(function() if isOpen(v) then v:close() end end) end
    elseif not isOpen(r.view) then
      W3.forget(r)
    end
  end
  local s = app.sprite
  local rec = recOfView(s)
  if rec then
    if panelRec ~= rec then defer(function() if app.sprite == rec.view then W3.showPanel(rec) end end, 0.05) end
  elseif s and not opening and not recOfModel(s) and W3.isModelFile(s) and not wasSeen(s) and D.hasModel(s) then
    opening = true
    seen[#seen + 1] = s
    defer(function()
      opening = false
      if app.sprite == s and not recOfModel(s) then W3.open(s) end
    end, 0.05)
  elseif panel and not recOfModel(s) then
    -- some other sprite: tuck the panel away
    defer(function() local cur = app.sprite; if not recOfView(cur) and not recOfModel(cur) then W3.hidePanel() end end, 0.05)
  end
end

--------------------------------------------------------------------------------
-- Side panel
--------------------------------------------------------------------------------

local hintText = ""
function W3.hint(msg)
  hintText = msg or ""
  if panel then pcall(function() panel:modify { id = "hint", text = hintText } end) end
end

local AXES = {
  { { 1, 0, 0 }, Color { r = 232, g = 76, b = 84 }, "X", 90, 0 },
  { { 0, 1, 0 }, Color { r = 120, g = 205, b = 80 }, "Y", nil, 89.5 },
  { { 0, 0, 1 }, Color { r = 80, g = 145, b = 240 }, "Z", 0, 0 },
  { { -1, 0, 0 }, Color { r = 232, g = 76, b = 84 }, "", 270, 0 },
  { { 0, -1, 0 }, Color { r = 120, g = 205, b = 80 }, "", nil, -89.5 },
  { { 0, 0, -1 }, Color { r = 80, g = 145, b = 240 }, "", 180, 0 },
}

local NAV = 104
local function navPoints(rec)
  local C = rec.C or R.setupCamera(rec.cam, 10, 10)
  local pts = {}
  local c, L = NAV / 2, NAV / 2 - 14
  for i, a in ipairs(AXES) do
    local x, y, z = V.dot(a[1], C.right), V.dot(a[1], C.up), V.dot(a[1], C.fwd)
    pts[i] = { x = c + x * L, y = c - y * L, z = z, a = a }
  end
  return pts
end

local function navPaint(ev)
  local gc = ev.context
  local rec = panelRec
  gc.color = Color { r = 36, g = 34, b = 46 }
  gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
  if not rec then return end
  gc.color = Color { r = 60, g = 58, b = 74 }
  gc:beginPath(); gc:oval(Rectangle(4, 4, NAV - 8, NAV - 8)); gc:fill()
  local pts = navPoints(rec)
  table.sort(pts, function(p, q) return p.z > q.z end) -- far first
  local c = NAV / 2
  gc.strokeWidth = 2
  for _, p in ipairs(pts) do
    local col = p.a[2]
    if p.a[3] ~= "" then
      gc.color = col
      gc:beginPath(); gc:moveTo(c, c); gc:lineTo(p.x, p.y); gc:stroke()
      gc:beginPath(); gc:oval(Rectangle(p.x - 8, p.y - 8, 16, 16)); gc:fill()
      gc.color = Color { r = 20, g = 20, b = 28 }
      local tw = gc:measureText(p.a[3]).width
      gc:fillText(p.a[3], p.x - tw / 2, p.y - 6)
    else
      gc.color = Color { r = col.red, g = col.green, b = col.blue, a = 110 }
      gc:beginPath(); gc:oval(Rectangle(p.x - 6, p.y - 6, 12, 12)); gc:fill()
    end
  end
end

local navDrag
local function navDown(ev)
  local rec = panelRec
  if not rec then return end
  navDrag = { x = ev.x, y = ev.y, moved = false }
end
local function navMove(ev)
  local rec = panelRec
  if not rec or not navDrag then return end
  local dx, dy = ev.x - navDrag.x, ev.y - navDrag.y
  if abs(dx) + abs(dy) > 0 then
    navDrag.moved = navDrag.moved or abs(dx) + abs(dy) > 2
    navDrag.x, navDrag.y = ev.x, ev.y
    rec.cam.yaw = (rec.cam.yaw - dx * 1.2) % 360
    rec.cam.pitch = max(-89.5, min(89.5, rec.cam.pitch + dy * 1.0))
    render(rec)
  end
end
local function navUp(ev)
  local rec = panelRec
  local d = navDrag
  navDrag = nil
  if not rec or not d or d.moved then return end
  -- click on an axis ball: look along it
  for _, p in ipairs(navPoints(rec)) do
    if (ev.x - p.x) ^ 2 + (ev.y - p.y) ^ 2 <= 81 then
      if p.a[4] then rec.cam.yaw = p.a[4] end
      rec.cam.pitch = p.a[5]
      render(rec)
      return
    end
  end
end

function W3.hidePanel()
  local d = panel
  panel, panelRec = nil, nil
  if d then pcall(function() d:close() end) end
end

local function objectNames(rec)
  ensureData(rec)
  local names = { "(none)" }
  for _, o in ipairs(rec.scene.objects) do names[#names + 1] = o.name end
  return names
end

local function fmt(v) return string.format("%.3g", v) end

local refreshing = false
local lastNamesKey
function W3.refreshPanel(skipList)
  local rec = panelRec
  if refreshing or not panel or not rec or not isOpen(rec.model) then return end
  refreshing = true
  ensureData(rec)
  local o = selObj(rec)
  pcall(function()
    local names = objectNames(rec)
    local key = table.concat(names, "\n") .. "|" .. (o and o.name or "")
    if not skipList and key ~= lastNamesKey then
      lastNamesKey = key
      panel:modify { id = "obj", options = names, option = o and o.name or "(none)" }
    end
    local p, r, s = o and o.pos or { 0, 0, 0 }, o and o.rot or { 0, 0, 0 }, o and o.scl or { 1, 1, 1 }
    panel:modify { id = "px", text = fmt(p[1]), enabled = o ~= nil }
    panel:modify { id = "py", text = fmt(p[2]), enabled = o ~= nil }
    panel:modify { id = "pz_", text = fmt(p[3]), enabled = o ~= nil }
    panel:modify { id = "ry", text = fmt(r[2]), enabled = o ~= nil }
    panel:modify { id = "sc", text = fmt(s[1]), enabled = o ~= nil }
    panel:modify { id = "sy", text = fmt(s[2]), enabled = o ~= nil }
    panel:modify { id = "sz", text = fmt(s[3]), enabled = o ~= nil }
    panel:modify { id = "pxsize", value = rec.pz }
    panel:modify { id = "light", selected = rec.shading }
    panel:modify { id = "floor", selected = rec.ground }
    panel:modify { id = "persp", selected = not rec.cam.ortho }
  end)
  refreshing = false
  pcall(function() panel:repaint() end)
end

function W3.showPanel(rec)
  if panel and panelRec == rec then return end
  if panel then W3.hidePanel() end
  panelRec = rec
  lastNamesKey = nil
  local d = Dialog { title = "Poly 3D", onclose = function() if panel then panel, panelRec = nil, nil end end }
  panel = d
  local function R_() return panelRec end
  local function rerender() local r = R_(); if r then render(r) end end
  local function view(yaw, pitch) local r = R_(); if r then if yaw then r.cam.yaw = yaw end; r.cam.pitch = pitch; render(r) end end

  d:separator { text = "View" }
  d:canvas { id = "nav", width = NAV, height = NAV, onpaint = navPaint, onmousedown = navDown,
    onmousemove = navMove, onmouseup = navUp,
    onwheel = function(ev) local r = R_(); if r then zoomCam(r, 1.15 ^ (-(ev.deltaY or 0))); render(r) end end }
  d:newrow()
  d:button { text = "Front", onclick = function() view(0, 0) end }
  d:button { text = "Side", onclick = function() view(90, 0) end }
  d:button { text = "Top", onclick = function() view(nil, 89.5) end }
  d:button { text = "3/4", onclick = function() view(40, 30) end }
  d:newrow()
  d:button { text = "Fit all", onclick = function() local r = R_(); if r then ensureData(r); frameAll(r); render(r) end end }
  d:button { text = "Fit object", onclick = function()
    local r = R_(); if not r then return end
    local o = selObj(r); if o then frameAll(r, { o }); render(r) end end }
  d:button { text = "Pixel 1:1", onclick = function() local r = R_(); if r then pixelExact(r); render(r) end end }
  d:newrow()
  d:check { id = "light", text = "Light", selected = rec.shading, onclick = function()
    local r = R_(); if r then r.shading = d.data.light; render(r) end end }
  d:check { id = "floor", text = "Floor", selected = rec.ground, onclick = function()
    local r = R_(); if r then r.ground = d.data.floor; render(r) end end }
  d:check { id = "persp", text = "Perspective", selected = not rec.cam.ortho, onclick = function()
    local r = R_(); if r then r.cam.ortho = not d.data.persp; render(r) end end }
  d:slider { id = "pxsize", label = "Pixel size", min = 1, max = 10, value = rec.pz,
    onrelease = function() local r = R_(); if r then W3.resizeView(r, d.data.pxsize) end end }

  d:separator { text = "Object" }
  d:combobox { id = "obj", options = objectNames(rec), option = "(none)", onchange = function()
    if refreshing then return end
    local r = R_(); if not r then return end
    r.selName = d.data.obj ~= "(none)" and d.data.obj or nil
    lastNamesKey = nil
    defer(function() W3.refreshPanel(true); render(r) end) end }
  local function applyXform()
    if refreshing then return end
    local r = R_(); if not r then return end
    local o = selObj(r); if not o then return end
    local data = d.data
    o.pos = { data.px or o.pos[1], data.py or o.pos[2], data.pz_ or o.pos[3] }
    o.rot = { o.rot[1], data.ry or o.rot[2], o.rot[3] }
    o.scl = { data.sc or o.scl[1], data.sy or o.scl[2], data.sz or o.scl[3] }
    commitScene(r, "3D move object", true)
  end
  d:number { id = "px", label = "Position", text = "0", decimals = 3, onchange = applyXform }
  d:number { id = "py", text = "0", decimals = 3, onchange = applyXform }
  d:number { id = "pz_", text = "0", decimals = 3, onchange = applyXform }
  d:number { id = "sc", label = "Size", text = "1", decimals = 3, onchange = applyXform }
  d:number { id = "sy", text = "1", decimals = 3, onchange = applyXform }
  d:number { id = "sz", text = "1", decimals = 3, onchange = applyXform }
  d:number { id = "ry", label = "Turn °", text = "0", decimals = 1, onchange = applyXform }
  d:newrow()
  d:combobox { id = "kind", label = "New", option = "cube", options = MS.PRIMITIVES }
  d:button { text = "Add", onclick = function() local r = R_(); if r then addObject(r, d.data.kind) end end }
  d:newrow()
  d:button { text = "Duplicate", onclick = function()
    local r = R_(); if not r then return end
    local o = selObj(r); if not o then return W3.hint("Pick an object first.") end
    local c = MS.copyObject(o)
    c.name = MS.uniqueName(r.scene, o.name)
    c.pos = { o.pos[1] + 0.5, o.pos[2], o.pos[3] + 0.5 }
    r.scene.objects[#r.scene.objects + 1] = c
    r.selName = c.name
    commitScene(r, "3D duplicate") end }
  d:button { text = "Delete", onclick = function()
    local r = R_(); if not r then return end
    local o = selObj(r); if not o then return W3.hint("Pick an object first.") end
    for i, x in ipairs(r.scene.objects) do if x == o then table.remove(r.scene.objects, i) break end end
    r.selName = nil
    commitScene(r, "3D delete object") end }
  d:button { text = "Fill colour", onclick = function()
    local r = R_(); if not r then return end
    local o = selObj(r); if not o then return W3.hint("Pick an object first.") end
    OPS.fill(r, o, nil) end }

  d:separator { text = "Shape (select faces in the 3D tab first)" }
  d:number { id = "amount", label = "Amount", text = "0.25", decimals = 3 }
  d:newrow()
  d:button { text = "Extrude", onclick = function() local r = R_(); if r then OPS.extrude(r, d.data.amount or 0.25) end end }
  d:button { text = "Inset", onclick = function() local r = R_(); if r then OPS.inset(r, d.data.amount or 0.25) end end }
  d:button { text = "Fill", onclick = function() local r = R_(); if r then OPS.fillSel(r) end end }
  d:button { text = "Delete", onclick = function() local r = R_(); if r then OPS.deleteFaces(r) end end }

  d:separator()
  d:button { text = "Texture", onclick = function() local r = R_(); if r then app.sprite = r.model end end }
  d:button { text = "Modeler…", onclick = function()
    local r = R_(); if r then P3.editor.open(r.model) end end }
  d:button { text = "Export…", onclick = function() local r = R_(); if r then P3.commands.exportDialog(r.model) end end }
  d:button { text = "?", onclick = function() W3.help() end }
  d:newrow()
  d:label { id = "hint", text = hintText ~= "" and hintText or "Paint with any tool · Space+drag: turn · Wheel: zoom" }

  d:show { wait = false }
  -- dock to the right edge of the window
  pcall(function()
    local b = d.bounds
    local ww, wh = app.window.width, app.window.height
    d.bounds = Rectangle(max(0, ww - b.width - 34), max(0, min(46, wh - b.height)), b.width, b.height)
  end)
  W3.refreshPanel()
end

function W3.help()
  app.alert { title = "Poly 3D – 3D view", text = {
    "The 3D tab is a normal Aseprite canvas showing your model:",
    "",
    "Paint: use any Aseprite tool (pencil, brush, bucket, shading ink, selections ...).",
    "       Everything you paint on the model lands on its texture.",
    "Turn:  hand tool, Space+drag, middle mouse or two-finger swipe.",
    "Zoom:  mouse wheel / pinch.   Views: click X/Y/Z in the panel.",
    "Undo / Save / Close in the 3D tab work on the model file (*.3d.aseprite).",
    "",
    "Shape: select faces in the 3D tab (Magic Wand, Marquee, Lasso),",
    "       then Extrude / Inset / Fill / Delete in the panel.",
    "Objects: pick one in the panel to move, size, turn, duplicate or delete it.",
    "Modeler… opens the full editor (vertices, edges, loop cuts, UVs).",
  } }
end

return W3
