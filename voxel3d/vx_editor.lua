-- The interactive 3D voxel editor window of Voxel 3D.
--
--   Left mouse   use the current tool          Alt+Left   pick colour
--   Right drag   orbit                         Middle / Shift+Right drag   pan
--   Wheel        zoom
--
-- Every edit is written back into the z-slice layers of the sprite as one
-- Aseprite transaction, so Ctrl+Z / Ctrl+Y in Aseprite undo/redo it and the
-- MCP, the timeline and this window always show the same model.
local C, VM, R = VX.color, VX.model, VX.render

local E = {}
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local TOOLS = {
  { id = "attach",  label = "Attach",  tip = "Add voxels onto the clicked face (drag to keep building in that plane)" },
  { id = "erase",   label = "Erase",   tip = "Remove voxels (drag)" },
  { id = "paint",   label = "Paint",   tip = "Recolour voxels (drag)" },
  { id = "fill",    label = "Fill",    tip = "Recolour every connected voxel of the same colour" },
  { id = "face",    label = "Face",    tip = "Recolour the connected same-colour region of the clicked face" },
  { id = "extrude", label = "Extrude", tip = "Push the clicked face region out by one voxel (Shift: push in)" },
  { id = "box",     label = "Box",     tip = "Drag a rectangle on a face or the ground; Shift: carve" },
  { id = "line",    label = "Line",    tip = "Drag a straight line of voxels in the clicked plane" },
  { id = "pick",    label = "Pick",    tip = "Pick a voxel's colour as foreground colour" },
}

local st = nil   -- editor state (one editor at a time)

local function fg() return C.fromColor(app.fgColor) | 0xff000000 end

--------------------------------------------------------------------------------
-- Model / view
--------------------------------------------------------------------------------

local function currentFrame()
  if app.sprite == st.sprite and app.frame then return app.frame.frameNumber end
  return min(st.frame or 1, #st.sprite.frames)
end

local function reload()
  if not st or not st.sprite then return end
  local cfg = VM.readConfig(st.sprite)
  st.cfg = cfg
  st.frame = currentFrame()
  local minH = max(cfg.height or 0, 1)
  st.model = VM.load(st.sprite, st.frame, minH)
  st.dirty = true
end

local function viewCfg(scale)
  return {
    view = "free", yaw = st.yaw, pitch = st.pitch, scale = scale,
    light = st.cfg and st.cfg.light or "tl", ao = "on", hue = st.cfg and st.cfg.hue or "on",
    edges = "on", outline = "none", faceGrid = st.showGrid, pick = true,
  }
end

local function renderView(w, h)
  local m = st.work or st.model
  local scale = st.zoom
  local f = 1
  if st.orbiting and scale > 6 then f = 2 end
  local rw, rh = math.ceil(w / f), math.ceil(h / f)
  local cfg = viewCfg(scale / f)
  local P = R.projection(cfg)
  local lay = { w = rw, h = rh, cx = rw / 2 + st.panX / f, cy = rh / 2 + st.panY / f }
  local buf = R.rasterize(m, P, lay, cfg)
  R.postprocess(buf, { outline = "none", edges = "on", hue = cfg.hue })
  if st.preview then
    for idx, c in pairs(st.preview) do buf.color[idx] = c end
  end
  st.buf, st.P, st.f = buf, P, f
  st.img = R.toImage(buf)
  st.dirty = false
end

-- Screen (canvas pixel) -> buffer coordinates
local function toBuf(x, y) return floor(x / st.f), floor(y / st.f) end

local function projectPt(x, y, z)
  local sx, sy = R.project(st.P, x, y, z)
  return (sx + st.buf.ox) * st.f, (sy + st.buf.oy) * st.f
end

-- Hit test: { x, y, z, n = normal, voxel = bool }
local function hitAt(mx, my)
  local buf = st.buf
  if not buf then return nil end
  local bx, by = toBuf(mx, my)
  if bx >= 0 and by >= 0 and bx < buf.w and by < buf.h then
    local id = buf.pick[by * buf.w + bx]
    if id then
      local k, fi = id // 8, id % 8
      local x, y, z = (st.work or st.model):decode(k)
      return { x = x, y = y, z = z, n = R.FACES[fi].n, voxel = true }
    end
  end
  -- ground plane z = 0 (only when looking down)
  local P = st.P
  if P.view[3] <= 0.05 then return nil end
  local sx, sy = (bx + 0.5) - buf.ox, (by + 0.5) - buf.oy
  local a, b, c, d = P.rowX[1], P.rowX[2], P.rowY[1], P.rowY[2]
  local det = a * d - b * c
  if abs(det) < 1e-9 then return nil end
  local gx = (sx * d - b * sy) / det
  local gy = (a * sy - c * sx) / det
  local m = st.model
  local x, y = floor(gx), floor(gy)
  if x < 0 or y < 0 or x >= m.w or y >= m.d then return nil end
  return { x = x, y = y, z = -1, n = { 0, 0, 1 }, voxel = false }
end

-- Intersect the mouse ray with the plane p[axis] = value; returns the
-- continuous point (x, y, z).
local function planeAt(mx, my, axis, value)
  local buf, P = st.buf, st.P
  local bx, by = toBuf(mx, my)
  local sx, sy = (bx + 0.5) - buf.ox - P.rowX[axis] * value, (by + 0.5) - buf.oy - P.rowY[axis] * value
  local u = axis % 3 + 1
  local v = (axis + 1) % 3 + 1
  local a, b, c, d = P.rowX[u], P.rowX[v], P.rowY[u], P.rowY[v]
  local det = a * d - b * c
  if abs(det) < 1e-6 then return nil end
  local p = { 0, 0, 0 }
  p[axis] = value
  p[u] = (sx * d - b * sy) / det
  p[v] = (a * sy - c * sx) / det
  return p
end

-- Cell a tool acts on: attach-like tools use the empty cell in front of the
-- face, everything else the voxel itself.
local function targetCell(hit, outward)
  if not hit then return nil end
  if outward then return hit.x + hit.n[1], hit.y + hit.n[2], hit.z + hit.n[3] end
  if not hit.voxel then return nil end
  return hit.x, hit.y, hit.z
end

local function symmetric(x, y, z, fn)
  local m = st.model
  local xs, ys = { x }, { y }
  if st.mirrorX and m.w - 1 - x ~= x then xs[2] = m.w - 1 - x end
  if st.mirrorY and m.d - 1 - y ~= y then ys[2] = m.d - 1 - y end
  for _, xx in ipairs(xs) do for _, yy in ipairs(ys) do fn(xx, yy, z) end end
end

local function brush(x, y, z, fn)
  local s = st.brush
  local lo = -floor((s - 1) / 2)
  for dz = lo, lo + s - 1 do for dy = lo, lo + s - 1 do for dx = lo, lo + s - 1 do
    symmetric(x + dx, y + dy, z + dz, fn)
  end end end
end

-- Grow the working model upward if the user builds past the top.
local function ensureHeight(z)
  local m = st.work
  if z >= m.h and z < 256 then
    local grown = VM.resize(m, m.w, m.d, z + 1)
    st.work = grown
  end
end

local function commit(label)
  if not st.work then return end
  local changes = VM.diff(st.model, st.work)
  st.work = nil
  st.preview = nil
  if #changes > 0 then
    VM.applyChanges(st.sprite, st.frame, changes, label)
  end
  reload()
end

--------------------------------------------------------------------------------
-- Tool actions
--------------------------------------------------------------------------------

local function stroke(hit)
  local tool = st.tool
  local w = st.work
  if tool == "attach" then
    local x, y, z = targetCell(hit, true)
    if not x then return end
    local s0 = st.strokeStart
    if s0 then
      -- keep building in the plane of the first click
      local a = s0.n[1] ~= 0 and 1 or (s0.n[2] ~= 0 and 2 or 3)
      local p = { x, y, z }
      if hit.n[a] ~= s0.n[a] or p[a] ~= s0.plane then return end
    end
    local col = fg()
    brush(x, y, z, function(px, py, pz)
      if pz >= 0 then
        ensureHeight(pz)
        st.work:set(px, py, pz, col)
      end
    end)
  elseif tool == "erase" then
    local x, y, z = targetCell(hit, false)
    if not x then return end
    brush(x, y, z, function(px, py, pz) w:set(px, py, pz, nil) end)
  elseif tool == "paint" then
    local x, y, z = targetCell(hit, false)
    if not x then return end
    local col = fg()
    brush(x, y, z, function(px, py, pz) if w:get(px, py, pz) then w:set(px, py, pz, col) end end)
  end
end

local function lineCells(a, b)
  local cells = {}
  local dx, dy, dz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
  local n = max(abs(dx), abs(dy), abs(dz))
  for i = 0, n do
    local t = n == 0 and 0 or i / n
    cells[#cells + 1] = { floor(a[1] + dx * t + 0.5), floor(a[2] + dy * t + 0.5), floor(a[3] + dz * t + 0.5) }
  end
  return cells
end

-- Cells of the current box/line drag (in the plane of the first hit).
local function dragShapeCells(hit2)
  local s0 = st.dragStart
  if not s0 then return {} end
  local carve = st.dragCarve
  local p0 = s0.cell
  local p1
  if hit2 and hit2.mx then
    local q = planeAt(hit2.mx, hit2.my, s0.axis, s0.plane)
    if q then
      p1 = { floor(q[1]), floor(q[2]), floor(q[3]) }
    end
  end
  if not p1 then p1 = st.dragLast or p0 end
  st.dragLast = p1
  -- project the end point onto the start plane
  local a = s0.axis
  p1 = { p1[1], p1[2], p1[3] }
  p1[a] = p0[a]
  local cells = {}
  if st.tool == "line" then
    cells = lineCells(p0, p1)
  else
    for z = min(p0[3], p1[3]), max(p0[3], p1[3]) do
      for y = min(p0[2], p1[2]), max(p0[2], p1[2]) do
        for x = min(p0[1], p1[1]), max(p0[1], p1[1]) do cells[#cells + 1] = { x, y, z } end
      end
    end
  end
  return cells
end

local function applyDragShape(hit2)
  st.work = st.model:clone()
  local carve = st.dragCarve
  local col = fg()
  for _, c in ipairs(dragShapeCells(hit2)) do
    symmetric(c[1], c[2], c[3], function(x, y, z)
      if z >= 0 then
        if carve then st.work:set(x, y, z, nil)
        else ensureHeight(z); st.work:set(x, y, z, col) end
      end
    end)
  end
end

local function clickTool(hit, ev)
  local tool = st.tool
  if tool == "pick" or ev.altKey then
    if hit and hit.voxel then
      local c = st.model:get(hit.x, hit.y, hit.z)
      if c then app.fgColor = C.toColor(c) end
    end
    return
  end
  if not hit then return end
  st.work = st.model:clone()
  if tool == "fill" then
    if not hit.voxel then st.work = nil; return end
    local col = fg()
    for _, p in ipairs(VM.connectedSameColor(st.model, hit.x, hit.y, hit.z)) do
      symmetric(p[1], p[2], p[3], function(x, y, z) if st.work:get(x, y, z) then st.work:set(x, y, z, col) end end)
    end
    commit("Voxel fill")
  elseif tool == "face" then
    if not hit.voxel then st.work = nil; return end
    local col = fg()
    for _, p in ipairs(VM.connectedFaces(st.model, hit.x, hit.y, hit.z, hit.n, true)) do
      symmetric(p[1], p[2], p[3], function(x, y, z) if st.work:get(x, y, z) then st.work:set(x, y, z, col) end end)
    end
    commit("Voxel face paint")
  elseif tool == "extrude" then
    if not hit.voxel then st.work = nil; return end
    local n = hit.n
    local region = VM.connectedFaces(st.model, hit.x, hit.y, hit.z, n, false)
    for _, p in ipairs(region) do
      symmetric(p[1], p[2], p[3], function(x, y, z)
        local c = st.model:get(x, y, z)
        if ev.shiftKey then st.work:set(x, y, z, nil)
        elseif c then
          local tz = z + n[3]
          if tz >= 0 then ensureHeight(tz); st.work:set(x + n[1], y + n[2], tz, c) end
        end
      end)
    end
    commit(ev.shiftKey and "Voxel push" or "Voxel extrude")
  elseif tool == "box" or tool == "line" then
    st.dragCarve = ev.shiftKey and hit.voxel
    local x, y, z = targetCell(hit, not st.dragCarve)
    if not x then st.work = nil; return end
    local axis = hit.n[1] ~= 0 and 1 or (hit.n[2] ~= 0 and 2 or 3)
    local hp = ({ hit.x, hit.y, hit.z })[axis] + (hit.n[axis] > 0 and 1 or 0)
    st.dragStart = { cell = { x, y, z }, axis = axis, plane = hp }
    st.dragLast = nil
    applyDragShape(hit)
  else
    local x, y, z = targetCell(hit, tool == "attach")
    if x then
      local a = hit.n[1] ~= 0 and 1 or (hit.n[2] ~= 0 and 2 or 3)
      st.strokeStart = { n = hit.n, plane = ({ x, y, z })[a] }
    end
    stroke(hit)
  end
end

--------------------------------------------------------------------------------
-- Painting the canvas
--------------------------------------------------------------------------------

local function strokePoly(gc, pts)
  gc:beginPath()
  gc:moveTo(pts[1][1], pts[1][2])
  for i = 2, #pts do gc:lineTo(pts[i][1], pts[i][2]) end
  gc:closePath()
  gc:stroke()
end

local function drawGround(gc)
  local m = st.model
  if st.P.view[3] <= 0.05 then return end
  gc.strokeWidth = 1
  gc.color = Color { r = 120, g = 130, b = 160, a = 70 }
  local step = m.w * m.d > 4096 and 4 or 1
  gc:beginPath()
  for x = 0, m.w, step do
    local ax, ay = projectPt(x, 0, 0)
    local bx, by = projectPt(x, m.d, 0)
    gc:moveTo(ax, ay); gc:lineTo(bx, by)
  end
  for y = 0, m.d, step do
    local ax, ay = projectPt(0, y, 0)
    local bx, by = projectPt(m.w, y, 0)
    gc:moveTo(ax, ay); gc:lineTo(bx, by)
  end
  gc:stroke()
  -- front edge marker (the bottom row of the slice layers)
  gc.color = Color { r = 255, g = 120, b = 90, a = 200 }
  gc.strokeWidth = 2
  gc:beginPath()
  local ax, ay = projectPt(0, m.d, 0)
  local bx, by = projectPt(m.w, m.d, 0)
  gc:moveTo(ax, ay); gc:lineTo(bx, by)
  gc:stroke()
end

local function drawBounds(gc)
  local m = st.work or st.model
  gc.strokeWidth = 1
  gc.color = Color { r = 120, g = 130, b = 160, a = 50 }
  local H = m.h
  local corners = { { 0, 0 }, { m.w, 0 }, { m.w, m.d }, { 0, m.d } }
  gc:beginPath()
  for _, c in ipairs(corners) do
    local ax, ay = projectPt(c[1], c[2], 0)
    local bx, by = projectPt(c[1], c[2], H)
    gc:moveTo(ax, ay); gc:lineTo(bx, by)
  end
  gc:stroke()
  local top = {}
  for i, c in ipairs(corners) do top[i] = { projectPt(c[1], c[2], H) } end
  strokePoly(gc, top)
end

local function faceCorners(x, y, z, n)
  local f
  for _, ff in ipairs(R.FACES) do
    if ff.n[1] == n[1] and ff.n[2] == n[2] and ff.n[3] == n[3] then f = ff end
  end
  local o = { x + f.o[1], y + f.o[2], z + f.o[3] }
  local e1, e2 = f.e1, f.e2
  local pts = {}
  for i, uv in ipairs({ { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 } }) do
    pts[i] = { projectPt(o[1] + e1[1] * uv[1] + e2[1] * uv[2],
      o[2] + e1[2] * uv[1] + e2[2] * uv[2], o[3] + e1[3] * uv[1] + e2[3] * uv[2]) }
  end
  return pts
end

local function onpaint(ev)
  local gc = ev.context
  local w, h = gc.width, gc.height
  gc.color = Color { r = 38, g = 40, b = 52 }
  gc:fillRect(Rectangle(0, 0, w, h))
  if not st or not st.model then return end
  if st.dirty or not st.img or st.lastW ~= w or st.lastH ~= h then
    st.lastW, st.lastH = w, h
    renderView(w, h)
  end
  drawGround(gc)
  if st.f == 1 then
    gc:drawImage(st.img, 0, 0)
  else
    gc:drawImage(st.img, Rectangle(0, 0, st.img.width, st.img.height),
      Rectangle(0, 0, st.img.width * st.f, st.img.height * st.f))
  end
  if st.showBounds then drawBounds(gc) end
  local hv = st.hover
  if hv and not st.orbiting then
    gc.strokeWidth = 2
    gc.color = Color { r = 255, g = 255, b = 255, a = 220 }
    if hv.voxel then
      strokePoly(gc, faceCorners(hv.x, hv.y, hv.z, hv.n))
    else
      strokePoly(gc, faceCorners(hv.x, hv.y, -1, { 0, 0, 1 }))
    end
  end
  -- HUD
  gc.color = Color { r = 200, g = 205, b = 220 }
  local m = st.work or st.model
  local info = string.format("%dx%dx%d  %d voxels  frame %d", m.w, m.d, m.h, m:count(), st.frame)
  if hv then
    local x, y, z = hv.x, hv.y, hv.z
    info = info .. string.format("   x%d y%d z%d", x, y, z)
  end
  gc:fillText(info, 6, h - 16)
end

--------------------------------------------------------------------------------
-- Mouse
--------------------------------------------------------------------------------

local function repaint() if st and st.dlg then st.dlg:repaint() end end

local function onmousedown(ev)
  if not st then return end
  st.mx, st.my = ev.x, ev.y
  if ev.button == MouseButton.RIGHT and not ev.shiftKey then
    st.orbiting = true
  elseif ev.button == MouseButton.MIDDLE or (ev.button == MouseButton.RIGHT and ev.shiftKey) then
    st.panning = true
  elseif ev.button == MouseButton.LEFT then
    st.painting = true
    clickTool(hitAt(ev.x, ev.y), ev)
    st.dirty = true
  end
  repaint()
end

local function onmousemove(ev)
  if not st then return end
  local dx, dy = ev.x - (st.mx or ev.x), ev.y - (st.my or ev.y)
  st.mx, st.my = ev.x, ev.y
  if st.orbiting then
    st.yaw = (st.yaw - dx * 0.6) % 360
    st.pitch = max(-89, min(89.9, st.pitch + dy * 0.5))
    st.dirty = true
  elseif st.panning then
    st.panX, st.panY = st.panX + dx, st.panY + dy
    st.dirty = true
  elseif st.painting and st.work then
    if st.dragStart then
      applyDragShape({ mx = ev.x, my = ev.y })
      st.dirty = true
    elseif st.tool == "attach" or st.tool == "erase" or st.tool == "paint" then
      -- hit test against the working model so strokes stay continuous
      if st.dirty then renderView(st.lastW or 400, st.lastH or 300) end
      local hit = hitAt(ev.x, ev.y)
      if hit then stroke(hit); st.dirty = true end
    end
  end
  if not st.orbiting and not st.panning then
    if st.dirty and st.lastW then renderView(st.lastW, st.lastH) end
    st.hover = hitAt(ev.x, ev.y)
  end
  repaint()
end

local function onmouseup(ev)
  if not st then return end
  if st.painting and st.work then
    local label = ({ attach = "Voxel attach", erase = "Voxel erase", paint = "Voxel paint",
      box = st.dragCarve and "Voxel box carve" or "Voxel box", line = "Voxel line" })[st.tool] or "Voxel edit"
    commit(label)
  end
  st.painting, st.orbiting, st.panning = false, false, false
  st.dragStart, st.strokeStart, st.dragLast = nil, nil, nil
  st.dirty = true
  repaint()
end

local function onwheel(ev)
  if not st then return end
  local d = ev.deltaY or 0
  if d > 0 then st.zoom = max(1, st.zoom - max(1, floor(st.zoom / 6)))
  elseif d < 0 then st.zoom = min(48, st.zoom + max(1, floor(st.zoom / 6))) end
  st.dirty = true
  repaint()
end

--------------------------------------------------------------------------------
-- Whole-model operations
--------------------------------------------------------------------------------

local function modelOp(label, fn)
  local m = VM.load(st.sprite, st.frame, max(st.cfg.height or 0, 1))
  local out = fn(m)
  if not out then return end
  if out.w ~= m.w or out.d ~= m.d then
    VM.writeModel(st.sprite, st.frame, out, label)
  else
    if out.h > m.h then
      VM.preserveSite(st.sprite, function()
        app.sprite = st.sprite
        app.transaction(label, function() VM.ensureSlices(st.sprite, out.h) end)
      end)
    end
    VM.applyChanges(st.sprite, st.frame, VM.diff(m, out), label)
  end
  if out.h ~= m.h and out.h > (st.cfg.height or 0) then
    local cfg = st.cfg
    cfg.height = out.h
    VM.preserveSite(st.sprite, function()
      app.sprite = st.sprite
      app.transaction("Voxel height", function() VM.writeConfig(st.sprite, cfg) end)
    end)
  end
  reload()
  repaint()
end

function E.modelOp(label, fn) if st then modelOp(label, fn) end end

local function shapeDialog()
  local m = st.model
  local d = Dialog { title = "Voxel 3D - Shape", parent = st.dlg }
  d:combobox { id = "kind", label = "Shape", option = "sphere",
    options = { "box", "sphere", "dome", "cylinder", "cone", "pyramid", "torus" } }
  d:combobox { id = "mode", label = "Mode", option = "add", options = { "add", "carve" } }
  d:check { id = "hollow", label = "", text = "Hollow shell" }
  d:separator { text = "Bounds (inclusive voxel coordinates)" }
  d:number { id = "x0", label = "From x/y/z", text = "0", decimals = 0 }
  d:number { id = "y0", text = "0", decimals = 0 }
  d:number { id = "z0", text = "0", decimals = 0 }
  d:number { id = "x1", label = "To x/y/z", text = tostring(m.w - 1), decimals = 0 }
  d:number { id = "y1", text = tostring(m.d - 1), decimals = 0 }
  d:number { id = "z1", text = tostring(max(0, m.h - 1)), decimals = 0 }
  d:separator()
  d:button { id = "ok", text = "Apply", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  local col = fg()
  modelOp("Voxel shape", function(model)
    local need = max(r.z0, r.z1) + 1
    if need > model.h then model = VM.resize(model, model.w, model.d, min(256, need)) end
    return VM.shape(model, r.kind, r.x0, r.y0, r.z0, r.x1, r.y1, r.z1, col,
      r.mode == "carve" and "sub" or "add", r.hollow)
  end)
end

local function transformDialog()
  local d = Dialog { title = "Voxel 3D - Transform", parent = st.dlg }
  d:label { text = "Applies to the current frame." }
  d:separator { text = "Mirror" }
  d:button { text = "X", onclick = function() modelOp("Voxel mirror X", function(m) return VM.mirror(m, "x") end) end }
  d:button { text = "Y", onclick = function() modelOp("Voxel mirror Y", function(m) return VM.mirror(m, "y") end) end }
  d:button { text = "Z", onclick = function() modelOp("Voxel mirror Z", function(m) return VM.mirror(m, "z") end) end }
  d:separator { text = "Rotate 90" }
  d:button { text = "Z+", onclick = function() modelOp("Voxel rotate", function(m) return VM.rotate(m, "z", 1) end) end }
  d:button { text = "Z-", onclick = function() modelOp("Voxel rotate", function(m) return VM.rotate(m, "z", -1) end) end }
  d:button { text = "X+", onclick = function() modelOp("Voxel rotate", function(m) return VM.rotate(m, "x", 1) end) end }
  d:button { text = "Y+", onclick = function() modelOp("Voxel rotate", function(m) return VM.rotate(m, "y", 1) end) end }
  d:separator { text = "Shift by one" }
  local function sh(dx, dy, dz)
    return function() modelOp("Voxel shift", function(m) return VM.shift(m, dx, dy, dz, false) end) end
  end
  d:button { text = "X-", onclick = sh(-1, 0, 0) }
  d:button { text = "X+", onclick = sh(1, 0, 0) }
  d:button { text = "Back", onclick = sh(0, -1, 0) }
  d:button { text = "Front", onclick = sh(0, 1, 0) }
  d:button { text = "Down", onclick = sh(0, 0, -1) }
  d:button { text = "Up", onclick = sh(0, 0, 1) }
  d:separator { text = "Clean up" }
  d:button { text = "Hollow", onclick = function() modelOp("Voxel hollow", VM.hollow) end }
  d:button { text = "Fill inside", onclick = function()
    local col = fg()
    modelOp("Voxel fill inside", function(m) return VM.fillInterior(m, col) end)
  end }
  d:button { text = "Clear all", onclick = function()
    modelOp("Voxel clear", function(m) return VM.new(m.w, m.d, m.h) end)
  end }
  d:separator { text = "Size (W x D x H)" }
  local m = st.model
  d:number { id = "w", text = tostring(m.w), decimals = 0 }
  d:number { id = "d", text = tostring(m.d), decimals = 0 }
  d:number { id = "h", text = tostring(m.h), decimals = 0 }
  d:combobox { id = "anchor", option = "center", options = { "center", "corner" } }
  d:button { text = "Resize", onclick = function()
    local r = d.data
    local W, D, H = max(1, r.w), max(1, r.d), max(1, min(256, r.h))
    modelOp("Voxel resize", function(mm)
      local ox, oy = 0, 0
      if r.anchor == "center" then ox, oy = (W - mm.w) // 2, (D - mm.d) // 2 end
      local out = VM.resize(mm, W, D, H, ox, oy, 0)
      st.cfg.height = H
      return out
    end)
  end }
  d:show { wait = false }
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------

local function setCamera(yaw, pitch)
  st.yaw, st.pitch, st.panX, st.panY = yaw, pitch, 0, 0
  st.dirty = true
  repaint()
end

local function fitZoom()
  local m = st.model
  local size = max(m.w, m.d, m.h)
  st.zoom = max(2, min(24, floor(300 / (size * 1.6))))
end

local function attachSprite(spr)
  if st.sprite == spr then return end
  if st.listener and st.sprite then pcall(function() st.sprite.events:off(st.listener) end) end
  st.sprite = spr
  st.listener = spr.events:on("change", function()
    if st and st.sprite == spr and not st.painting then reload(); repaint() end
  end)
  reload()
  fitZoom()
end

function E.close()
  if not st then return end
  if st.listener and st.sprite then pcall(function() st.sprite.events:off(st.listener) end) end
  if st.siteListener then pcall(function() app.events:off(st.siteListener) end) end
  local d = st.dlg
  st = nil
  if d then pcall(function() d:close() end) end
end

function E.isOpen() return st ~= nil end

function E.open(sprite)
  if st then
    attachSprite(sprite)
    st.dlg:repaint()
    return
  end
  st = {
    tool = "attach", brush = 1, yaw = 30, pitch = 30, zoom = 8, panX = 0, panY = 0,
    mirrorX = false, mirrorY = false, showGrid = true, showBounds = true, dirty = true,
  }
  attachSprite(sprite)

  st.siteListener = app.events:on("sitechange", function()
    if not st then return end
    local s = app.sprite
    if s and s ~= st.sprite and VM.isVoxelSprite(s) then attachSprite(s); repaint()
    elseif s == st.sprite and app.frame and app.frame.frameNumber ~= st.frame then reload(); repaint() end
  end)

  local dlg = Dialog { title = "Voxel 3D Editor", resizeable = true, onclose = function()
    if st then
      if st.listener and st.sprite then pcall(function() st.sprite.events:off(st.listener) end) end
      if st.siteListener then pcall(function() app.events:off(st.siteListener) end) end
      st = nil
    end
  end }
  st.dlg = dlg

  local function toolRow(list)
    for _, t in ipairs(list) do
      dlg:radio { id = "tool_" .. t.id, text = t.label, selected = st.tool == t.id,
        onclick = function() st.tool = t.id end }
    end
  end
  dlg:separator { text = "Tools" }
  toolRow({ TOOLS[1], TOOLS[2], TOOLS[3], TOOLS[4], TOOLS[5] })
  dlg:newrow()
  toolRow({ TOOLS[6], TOOLS[7], TOOLS[8], TOOLS[9] })
  dlg:newrow()
  dlg:slider { id = "brush", label = "Brush", min = 1, max = 9, value = 1,
    onchange = function() st.brush = dlg.data.brush end }
  dlg:check { id = "mx", text = "Mirror X", selected = false, onclick = function() st.mirrorX = dlg.data.mx end }
  dlg:check { id = "my", text = "Mirror Y", selected = false, onclick = function() st.mirrorY = dlg.data.my end }
  dlg:check { id = "grid", text = "Grid", selected = true, onclick = function()
    st.showGrid = dlg.data.grid; st.dirty = true; repaint() end }
  dlg:check { id = "bounds", text = "Bounds", selected = true, onclick = function()
    st.showBounds = dlg.data.bounds; repaint() end }

  dlg:canvas { id = "view", width = 560, height = 440, hexpand = true, vexpand = true,
    onpaint = onpaint, onmousedown = onmousedown, onmousemove = onmousemove,
    onmouseup = onmouseup, onwheel = onwheel }

  dlg:separator { text = "Camera" }
  dlg:button { text = "Front", onclick = function() setCamera(0, 0) end }
  dlg:button { text = "Right", onclick = function() setCamera(90, 0) end }
  dlg:button { text = "Back", onclick = function() setCamera(180, 0) end }
  dlg:button { text = "Left", onclick = function() setCamera(270, 0) end }
  dlg:button { text = "Top", onclick = function() setCamera(0, 89.9) end }
  dlg:button { text = "3/4", onclick = function() setCamera(30, 30) end }
  dlg:button { text = "Fit", onclick = function() fitZoom(); st.panX, st.panY = 0, 0; st.dirty = true; repaint() end }
  dlg:newrow()
  dlg:separator { text = "Model" }
  dlg:button { text = "Shape...", onclick = shapeDialog }
  dlg:button { text = "Transform...", onclick = transformDialog }
  dlg:button { text = "Render...", onclick = function() VX.commands.renderDialog(st.sprite) end }
  dlg:button { text = "Export...", onclick = function() VX.commands.exportDialog(st.sprite) end }
  dlg:button { text = "Undo", onclick = function() app.sprite = st.sprite; app.command.Undo() end }
  dlg:button { text = "Redo", onclick = function() app.sprite = st.sprite; app.command.Redo() end }

  dlg:show { wait = false }
end

-- Test hooks (used by tests/editor_test.lua to drive the window headlessly)
E._test = {
  state = function() return st end,
  down = onmousedown, move = onmousemove, up = onmouseup, wheel = onwheel,
  render = function(w, h) renderView(w, h); return st.img end,
  hit = function(x, y) return hitAt(x, y) end,
  project = function(x, y, z) return projectPt(x, y, z) end,
}

return E
