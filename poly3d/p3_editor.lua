-- Poly 3D editor window: Blender-like modelling, UV view and texture painting.
local V, MS, U, R, D = P3.math, P3.mesh, P3.uv, P3.render, P3.doc

local E = {}
local floor, ceil, max, min, abs, sqrt, atan, pi = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt, math.atan, math.pi

local st = nil
local SEL = R.pack(255, 160, 40)
local SEL_ACTIVE = R.pack(255, 220, 120)

--------------------------------------------------------------------------------
-- State helpers
--------------------------------------------------------------------------------

local function repaint() if st and st.dlg then st.dlg:repaint() end end
local function status(msg) if st then st.msg = msg; st.msgTime = os.clock() end end

local function activeObj()
  if not st then return nil end
  local o = st.active
  for _, x in ipairs(st.scene.objects) do if x == o then return o end end
  st.active = st.scene.objects[#st.scene.objects]
  return st.active
end

local function clearEditSel() st.selV, st.selE, st.selF = {}, {}, {} end

-- Keep the three selection sets consistent with the primary one.
local function syncSel(from)
  local o = activeObj()
  if not o then clearEditSel(); return end
  from = from or st.selMode
  if from == "face" then
    st.selV = MS.vertsOfFaces(o, st.selF)
    st.selE = {}
    for fi in pairs(st.selF) do
      local f = o.faces[fi]
      if f then for k = 1, #f.v do st.selE[MS.ekey(f.v[k], f.v[k % #f.v + 1])] = true end end
    end
  elseif from == "edge" then
    st.selV = {}
    for key in pairs(st.selE) do
      local a, b = key:match("(%d+):(%d+)")
      st.selV[tonumber(a)] = true; st.selV[tonumber(b)] = true
    end
    st.selF = MS.facesOfVerts(o, st.selV, true)
  else
    st.selF = MS.facesOfVerts(o, st.selV, true)
    st.selE = {}
    for fi in pairs(st.selF) do
      local f = o.faces[fi]
      for k = 1, #f.v do st.selE[MS.ekey(f.v[k], f.v[k % #f.v + 1])] = true end
    end
    for key, e in pairs(MS.edges(o)) do
      if st.selV[e.a] and st.selV[e.b] then st.selE[key] = true end
    end
  end
end

local function pruneSel()
  local o = activeObj()
  if not o then clearEditSel(); return end
  for vi in pairs(st.selV) do if not o.verts[vi] then st.selV[vi] = nil end end
  for fi in pairs(st.selF) do if not o.faces[fi] then st.selF[fi] = nil end end
  syncSel()
  for ob in pairs(st.objSel) do
    local alive = false
    for _, x in ipairs(st.scene.objects) do if x == ob then alive = true end end
    if not alive then st.objSel[ob] = nil end
  end
end

local function count(set) local n = 0 for _ in pairs(set) do n = n + 1 end return n end

--------------------------------------------------------------------------------
-- Document sync
--------------------------------------------------------------------------------

local function texDirty() if st then st.tex = nil; st.dirty = true end end

local function reloadFromSprite()
  if not st or not st.sprite then return end
  local text = D.text(st.sprite)
  if text ~= st.text then
    local activeName = st.active and st.active.name
    local selNames = {}
    for o in pairs(st.objSel) do selNames[o.name] = true end
    st.scene = MS.deserialize(text)
    st.text = text
    st.active, st.objSel = nil, {}
    for _, o in ipairs(st.scene.objects) do
      if o.name == activeName then st.active = o end
      if selNames[o.name] then st.objSel[o] = true end
    end
    activeObj()
    pruneSel()
  end
  texDirty()
end

local function newFacesOf(scene)
  local missing = {}
  for _, o in ipairs(scene.objects) do
    for fi, f in ipairs(o.faces) do if not f.uv then missing[#missing + 1] = { o, fi } end end
  end
  return missing
end

-- Commit the working scene into the sprite (one undo step). opts.unwrap:
-- give faces without UVs a place in the texture and paint them a base colour.
-- Keep the object drop-down in the window in sync with the scene.
local function refreshObjList()
  if not st or not st.dlg then return end
  local names = {}
  for _, o in ipairs(st.scene.objects) do names[#names + 1] = o.name end
  if #names == 0 then names = { "(no objects)" } end
  local cur = st.active and st.active.name or names[1]
  local key = table.concat(names, "\1") .. "\2" .. cur
  if key == st.objListKey then return end
  st.objListKey = key
  pcall(function() st.dlg:modify { id = "objlist", options = names, option = cur } end)
end

local function commit(label, opts)
  opts = opts or {}
  local spr = st.sprite
  local extra
  if st.autoUV and (opts.unwrap ~= false) then
    local missing = newFacesOf(st.scene)
    if #missing > 0 then
      local res = U.unwrap(st.scene, spr.width, spr.height, { onlyMissing = true, density = st.density, fit = true })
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
        local base = st.baseColor
        extra = function()
          local layer = D.paintLayer(spr)
          if not layer then return end
          local frame = app.frame or spr.frames[1]
          local img = Image(spr.spec)
          local cel = layer:cel(frame)
          if cel then img:drawImage(cel.image, cel.position) end
          local px = base
          U.fillPolys(img, polys, px)
          spr:newCel(layer, frame, img, Point(0, 0))
        end
        if res.density < st.density - 1e-6 then
          status(string.format("Texture is getting full: new faces got %.1f px/unit. Enlarge the canvas for more room.", res.density))
        end
      else
        status("No free texture space for the new faces – enlarge the canvas (Sprite > Canvas Size) and press U.")
      end
    end
  end
  st.text = D.commit(spr, st.scene, label, extra)
  if extra then texDirty() end
  st.dirty = true
  pruneSel()
  refreshObjList()
end
E.commit = function(label, opts) if st then commit(label, opts) end end

--------------------------------------------------------------------------------
-- Rendering
--------------------------------------------------------------------------------

local function ensureTexture()
  if not st.tex then
    st.tex = R.textureFromSprite(st.sprite, app.sprite == st.sprite and app.frame and app.frame.frameNumber or 1)
  end
  return st.tex
end

local function render(w, h)
  local pf = st.pf
  local bw, bh = max(8, ceil(w / pf)), max(8, ceil(h / pf))
  local C = R.setupCamera(st.cam, bw, bh)
  local selection
  if st.mode == "edit" and activeObj() and next(st.selF) then
    selection = { [activeObj()] = st.selF }
  end
  local buf = R.renderScene(st.scene, C, bw, bh, {
    tex = ensureTexture(), selection = selection, pick = true,
    unlit = not st.shading, cull = false, ground = st.ground,
  })
  -- orange outline around selected objects (object mode)
  if st.mode == "object" and next(st.objSel) then
    local pick, color = buf.pick, buf.color
    local selIdx = {}
    for oi, o in ipairs(st.scene.objects) do if st.objSel[o] then selIdx[oi] = (o == st.active) and SEL_ACTIVE or SEL end end
    local add = {}
    for i, id in pairs(pick) do
      local oi = id // 65536
      local col = selIdx[oi]
      if col then
        local x, y = i % bw, i // bw
        local function other(j) local p = pick[j]; return not p or p // 65536 ~= oi end
        if (x == 0 or other(i - 1)) or (x == bw - 1 or other(i + 1)) or (y == 0 or other(i - bw)) or (y == bh - 1 or other(i + bw)) then
          add[i] = col
        end
      end
    end
    for i, c in pairs(add) do color[i] = c end
  end
  st.buf, st.C, st.bw, st.bh = buf, C, bw, bh
  st.img = R.toImage(buf, R.pack(62, 60, 72))
  st.dirty = false
end

-- canvas <-> buffer
local function projectW(p)
  local sx, sy, z = st.C.project(p)
  if not sx then return nil end
  return sx * st.pf, sy * st.pf, z
end

local function visibleW(p)
  if st.xray then return true end
  local C, buf = st.C, st.buf
  local x, y, z = C.view(p)
  if not C.ortho and z < 0.02 then return false end
  local sx, sy = C.toScreen(x, y, z)
  local ix, iy = floor(sx), floor(sy)
  if ix < 0 or iy < 0 or ix >= buf.w or iy >= buf.h then return false end
  local best
  for dy = -1, 1 do for dx = -1, 1 do
    local xx, yy = ix + dx, iy + dy
    if xx >= 0 and yy >= 0 and xx < buf.w and yy < buf.h then
      local d = buf.depth[yy * buf.w + xx]
      local p = buf.pick[yy * buf.w + xx]
      if d and p and p > 0 and (not best or d < best) then best = d end
    end
  end end
  if not best then return true end
  local iz = C.ortho and (1000 - z) or (1 / z)
  if C.ortho then return iz >= best - 0.03 end
  return iz >= best * 0.985
end

--------------------------------------------------------------------------------
-- Picking
--------------------------------------------------------------------------------

local function rayAt(mx, my)
  return st.C.ray(mx / st.pf, my / st.pf)
end

local function pickId(mx, my)
  local bx, by = floor(mx / st.pf), floor(my / st.pf)
  if bx < 0 or by < 0 or bx >= st.bw or by >= st.bh then return nil end
  local id = st.buf.pick[by * st.bw + bx]
  if not id or id == 0 then return nil end
  return id // 65536, id % 65536
end

local function pickVert(mx, my)
  local o = activeObj()
  if not o then return nil end
  local wv = MS.worldVerts(o)
  local best, bd = nil, 12 * 12
  for vi, p in ipairs(wv) do
    local sx, sy = projectW(p)
    if sx then
      local d = (sx - mx) ^ 2 + (sy - my) ^ 2
      if d < bd and visibleW(p) then best, bd = vi, d end
    end
  end
  return best
end

local function segDist2(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local l = dx * dx + dy * dy
  local t = l > 0 and max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l)) or 0
  local qx, qy = ax + dx * t, ay + dy * t
  return (px - qx) ^ 2 + (py - qy) ^ 2, t
end

local function pickEdge(mx, my)
  local o = activeObj()
  if not o then return nil end
  local wv = MS.worldVerts(o)
  local best, bd = nil, 10 * 10
  for key, e in pairs(MS.edges(o)) do
    local ax, ay = projectW(wv[e.a])
    local bx, by = projectW(wv[e.b])
    if ax and bx then
      local d = segDist2(mx, my, ax, ay, bx, by)
      if d < bd and visibleW(V.lerp(wv[e.a], wv[e.b], 0.5)) then best, bd = key, d end
    end
  end
  return best
end

local function pickFace(mx, my)
  local oi, fi = pickId(mx, my)
  if oi and st.scene.objects[oi] == activeObj() then return fi end
  return nil
end

--------------------------------------------------------------------------------
-- Overlay drawing
--------------------------------------------------------------------------------

local function line(gc, ax, ay, bx, by) gc:beginPath(); gc:moveTo(ax, ay); gc:lineTo(bx, by); gc:stroke() end

local function drawEditOverlay(gc)
  local o = activeObj()
  if not o then return end
  local wv = MS.worldVerts(o)
  local proj, vis = {}, {}
  for vi, p in ipairs(wv) do
    local x, y = projectW(p)
    if x then proj[vi] = { x, y }; vis[vi] = visibleW(p) end
  end
  gc.strokeWidth = 1
  local edges = MS.edges(o)
  for key, e in pairs(edges) do
    local a, b = proj[e.a], proj[e.b]
    if a and b then
      local mid = V.lerp(wv[e.a], wv[e.b], 0.5)
      local seen = visibleW(mid)
      if st.selE[key] then gc.color = Color { r = 255, g = 170, b = 50, a = seen and 255 or 110 }
      elseif st.hoverE == key then gc.color = Color { r = 255, g = 255, b = 255, a = 230 }
      else gc.color = Color { r = 20, g = 20, b = 28, a = seen and 200 or 50 } end
      line(gc, a[1], a[2], b[1], b[2])
    end
  end
  if st.selMode == "vert" or st.selMode == "edge" then
    for vi, p in pairs(proj) do
      if vis[vi] or st.xray then
        if st.selV[vi] then gc.color = Color { r = 255, g = 170, b = 50 }
        elseif st.hoverV == vi then gc.color = Color { r = 255, g = 255, b = 255 }
        else gc.color = Color { r = 20, g = 20, b = 28 } end
        gc:fillRect(Rectangle(floor(p[1]) - 2, floor(p[2]) - 2, 5, 5))
      end
    end
  end
  if st.selMode == "face" then
    for fi in pairs(st.selF) do
      local c = MS.faceCenter(o, fi, wv)
      local x, y = projectW(c)
      if x and visibleW(c) then
        gc.color = Color { r = 255, g = 170, b = 50 }
        gc:fillRect(Rectangle(floor(x) - 2, floor(y) - 2, 4, 4))
      end
    end
    if st.hoverF and o.faces[st.hoverF] then
      local f = o.faces[st.hoverF]
      gc.color = Color { r = 255, g = 255, b = 255, a = 200 }
      gc.strokeWidth = 2
      gc:beginPath()
      for k, vi in ipairs(f.v) do
        local p = proj[vi]
        if p then if k == 1 then gc:moveTo(p[1], p[2]) else gc:lineTo(p[1], p[2]) end end
      end
      gc:closePath(); gc:stroke()
    end
  end
end

local function drawAxes(gc, w, h)
  -- small orientation gizmo bottom-left
  local C = st.C
  local cx, cy, L = 34, h - 40, 22
  local axes = { { { 1, 0, 0 }, Color { r = 230, g = 70, b = 70 }, "X" },
    { { 0, 1, 0 }, Color { r = 110, g = 210, b = 80 }, "Y" }, { { 0, 0, 1 }, Color { r = 80, g = 140, b = 240 }, "Z" } }
  gc.strokeWidth = 2
  for _, a in ipairs(axes) do
    local x = V.dot(a[1], C.right)
    local y = V.dot(a[1], C.up)
    gc.color = a[2]
    line(gc, cx, cy, cx + x * L, cy - y * L)
    gc:fillText(a[3], cx + x * (L + 6) - 3, cy - y * (L + 6) - 6)
  end
end

local function drawModalHint(gc, w)
  local m = st.modal
  if not m then return end
  local names = { grab = "Move", rotate = "Rotate", scale = "Scale", extrude = "Extrude", inset = "Inset" }
  local txt = (names[m.kind] or m.kind)
  if m.axis then txt = txt .. "  along " .. ({ "X", "Y", "Z" })[m.axis] end
  if m.value then txt = txt .. string.format("  %.3f", m.value) end
  txt = txt .. "   [X/Y/Z axis · Ctrl snap · click/Enter ok · Esc/right cancel]"
  gc.color = Color { r = 255, g = 220, b = 140 }
  gc:fillText(txt, 8, 26)
  -- axis line
  if m.axis and m.pivotW then
    local ax = ({ { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } })[m.axis]
    local a = V.add(m.pivotW, V.mul(ax, -50))
    local b = V.add(m.pivotW, V.mul(ax, 50))
    local ax1, ay1 = projectW(a)
    local bx1, by1 = projectW(b)
    if ax1 and bx1 then
      gc.color = ({ Color { r = 230, g = 70, b = 70 }, Color { r = 110, g = 210, b = 80 }, Color { r = 80, g = 140, b = 240 } })[m.axis]
      gc.strokeWidth = 1
      line(gc, ax1, ay1, bx1, by1)
    end
  end
end

--------------------------------------------------------------------------------
-- UV view
--------------------------------------------------------------------------------

local function uvLayout(w, h)
  local tex = ensureTexture()
  local z = st.uvZoom or max(1, floor(min((w - 20) / tex.w, (h - 40) / tex.h)))
  st.uvZoom = z
  local ox = floor((w - tex.w * z) / 2) + (st.uvPanX or 0)
  local oy = floor((h - tex.h * z) / 2) + (st.uvPanY or 0)
  return ox, oy, z, tex
end

local function drawUV(gc, w, h)
  local ox, oy, z, tex = uvLayout(w, h)
  -- checker background
  for y = 0, tex.h - 1, 8 do for x = 0, tex.w - 1, 8 do
    gc.color = ((x // 8 + y // 8) % 2 == 0) and Color { r = 90, g = 90, b = 100 } or Color { r = 70, g = 70, b = 80 }
    gc:fillRect(Rectangle(ox + x * z, oy + y * z, min(8, tex.w - x) * z, min(8, tex.h - y) * z))
  end end
  gc:drawImage(tex.image, Rectangle(0, 0, tex.w, tex.h), Rectangle(ox, oy, tex.w * z, tex.h * z))
  gc.strokeWidth = 1
  local o = activeObj()
  for _, ob in ipairs(st.scene.objects) do
    if not ob.hidden then
      for fi, f in ipairs(ob.faces) do
        if f.uv then
          local sel = (ob == o and st.selF[fi])
          if sel then gc.color = Color { r = 255, g = 170, b = 50 }
          elseif ob == o then gc.color = Color { r = 255, g = 255, b = 255, a = 170 }
          else gc.color = Color { r = 255, g = 255, b = 255, a = 60 } end
          gc:beginPath()
          for k, t in ipairs(f.uv) do
            local x, y = ox + t[1] * z, oy + t[2] * z
            if k == 1 then gc:moveTo(x, y) else gc:lineTo(x, y) end
          end
          gc:closePath(); gc:stroke()
        end
      end
    end
  end
  gc.color = Color { r = 200, g = 205, b = 220 }
  gc:fillText(string.format("UV  %dx%d  zoom %d  –  click a face to select, drag to move (snaps to pixels)", tex.w, tex.h, z), 8, 8)
end

local function uvAt(mx, my)
  local ox, oy, z = uvLayout(st.lastW, st.lastH)
  return (mx - ox) / z, (my - oy) / z
end

local function pointInPoly(x, y, poly)
  local inside = false
  local n = #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    if (a[2] > y) ~= (b[2] > y) and x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then inside = not inside end
  end
  return inside
end

local function uvPickFace(mx, my)
  local u, v = uvAt(mx, my)
  local o = activeObj()
  if not o then return nil end
  for fi = #o.faces, 1, -1 do
    local f = o.faces[fi]
    if f.uv and pointInPoly(u, v, f.uv) then return fi end
  end
  return nil
end

--------------------------------------------------------------------------------
-- Paint
--------------------------------------------------------------------------------

local function brushSize()
  local ok, s = pcall(function() return app.brush.size end)
  return ok and s or 1
end

local function paintTool()
  local id = app.tool and app.tool.id or "pencil"
  if id == "eraser" or id == "spray" or id == "paint_bucket" or id == "pencil" then return id end
  return "pencil"
end

local function texelAt(mx, my)
  local o, d = rayAt(mx, my)
  local hit = R.raycast(st.scene, o, d)
  if hit and hit.u then return floor(hit.u), floor(hit.v), hit end
  return nil
end

local function previewDab(tx, ty, color)
  local tex = ensureTexture()
  local s = brushSize()
  local r0 = floor((s - 1) / 2)
  for dy = -r0, s - 1 - r0 do for dx = -r0, s - 1 - r0 do
    if s <= 2 or (dx + 0.5 - (s % 2 == 0 and 0.5 or 0)) ^ 2 + (dy + 0.5 - (s % 2 == 0 and 0.5 or 0)) ^ 2 <= (s / 2) ^ 2 + 0.25 then
      local x, y = tx + dx, ty + dy
      if x >= 0 and y >= 0 and x < tex.w and y < tex.h then tex.data[y * tex.w + x] = color end
    end
  end end
end

-- True when two faces share an edge whose UVs are identical on both sides,
-- i.e. a stroke can continue across it in texture space.
local function seamless(o, f1, f2)
  if f1 == f2 then return true end
  local a, b = o.faces[f1], o.faces[f2]
  if not (a and b and a.uv and b.uv) then return false end
  for i = 1, #a.v do
    local p, q = a.v[i], a.v[i % #a.v + 1]
    for j = 1, #b.v do
      local r, s = b.v[j], b.v[j % #b.v + 1]
      if p == s and q == r then
        local up, uq = a.uv[i], a.uv[i % #a.v + 1]
        local ur, us = b.uv[j], b.uv[j % #b.v + 1]
        return abs(up[1] - us[1]) < 0.01 and abs(up[2] - us[2]) < 0.01
          and abs(uq[1] - ur[1]) < 0.01 and abs(uq[2] - ur[2]) < 0.01
      end
    end
  end
  return false
end

local function strokeAdd(tx, ty, hit)
  local S = st.stroke
  local segs = S.segs
  local seg = segs[#segs]
  local last = seg and seg[#seg]
  local col = S.erase and 0 or (R.pack(app.fgColor.red, app.fgColor.green, app.fgColor.blue, 255))
  if last and last.x == tx and last.y == ty then return end
  if last and hit and S.lastHit and (hit.obj ~= S.lastHit.obj or not seamless(hit.obj, S.lastHit.fi, hit.fi)) then
    seg = nil -- crossed a UV seam: start a new segment
  end
  S.lastHit = hit
  if not seg then seg = {}; segs[#segs + 1] = seg end
  -- preview: interpolate dabs
  if last and seg[#seg] == last then
    local n = max(abs(tx - last.x), abs(ty - last.y))
    for i = 1, n do
      previewDab(floor(last.x + (tx - last.x) * i / n + 0.5), floor(last.y + (ty - last.y) * i / n + 0.5), col)
    end
  else
    previewDab(tx, ty, col)
  end
  seg[#seg + 1] = Point(tx, ty)
end

local function strokeCommit()
  local S = st.stroke
  st.stroke = nil
  if not S or #S.segs == 0 then return end
  local spr = st.sprite
  local layer = D.paintLayer(spr)
  if not layer then status("No image layer to paint on."); return end
  D.preserveSite(spr, function()
    app.sprite = spr
    local frame = app.frame or spr.frames[1]
    app.transaction("3D paint", function()
      for _, seg in ipairs(S.segs) do
        app.useTool { tool = S.tool, color = app.fgColor, points = seg, layer = layer, frame = frame }
      end
    end)
  end)
  texDirty()
end

-- Bucket on the model: fill the clicked face (Shift: whole object) exactly.
local function faceFill(hit, wholeObject)
  local spr = st.sprite
  local layer = D.paintLayer(spr)
  if not layer then return end
  local polys = {}
  local o = hit.obj
  for fi, f in ipairs(o.faces) do
    if (wholeObject or fi == hit.fi) and f.uv then
      local p = {}
      for k, t in ipairs(f.uv) do p[k] = { t[1], t[2] } end
      polys[#polys + 1] = p
    end
  end
  D.preserveSite(spr, function()
    app.sprite = spr
    local frame = app.frame or spr.frames[1]
    app.transaction("3D face fill", function()
      local img = Image(spr.spec)
      local cel = layer:cel(frame)
      if cel then img:drawImage(cel.image, cel.position) end
      U.fillPolys(img, polys, app.fgColor)
      spr:newCel(layer, frame, img, Point(0, 0))
    end)
  end)
  texDirty()
end

--------------------------------------------------------------------------------
-- Modal transforms
--------------------------------------------------------------------------------

local AXES = { { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 } }

local function selectedObjects()
  local list = {}
  for _, o in ipairs(st.scene.objects) do if st.objSel[o] then list[#list + 1] = o end end
  return list
end

local function startModal(kind, mx, my, extra)
  local m = { kind = kind, mx = mx, my = my, axis = extra and extra.axis }
  local o = activeObj()
  if st.mode == "edit" then
    if not o then return end
    syncSel()
    local verts = extra and extra.verts or st.selV
    if not next(verts) then status("Nothing selected."); return end
    m.obj = o
    m.verts = verts
    m.origObj = extra and extra.origObj or MS.copyObject(o)
    m.orig = {}
    for vi, p in ipairs(o.verts) do m.orig[vi] = { p[1], p[2], p[3] } end
    local pts = {}
    for vi in pairs(verts) do pts[#pts + 1] = o.verts[vi] end
    m.pivotL = V.centroid(pts)
    m.pivotW = MS.toWorldFn(o)(m.pivotL)
    m.toL = MS.toLocalFn(o)
    m.dirW = extra and extra.dirW
    m.faces = extra and extra.faces
  else
    local objs = selectedObjects()
    if #objs == 0 then status("No object selected."); return end
    m.objs = objs
    m.origT = {}
    local c = { 0, 0, 0 }
    for i, ob in ipairs(objs) do
      m.origT[i] = { V.copy(ob.pos), V.copy(ob.rot), V.copy(ob.scl) }
      c = V.add(c, ob.pos)
    end
    m.pivotW = V.mul(c, 1 / #objs)
  end
  m.pivotS = { projectW(m.pivotW) }
  if not m.pivotS[1] then m.pivotS = { st.lastW / 2, st.lastH / 2 } end
  st.modal = m
  status(nil)
end

local function snapOn(ev) return ev and (ev.ctrlKey or ev.metaKey) end

local function pixelsPerUnit(pW)
  local ax, ay = projectW(pW)
  local bx, by = projectW(V.add(pW, st.C.right))
  if not ax or not bx then return 50 end
  return max(1e-3, sqrt((bx - ax) ^ 2 + (by - ay) ^ 2))
end

local function axisAmount(m, mx, my, axisW)
  local ax, ay = projectW(m.pivotW)
  local bx, by = projectW(V.add(m.pivotW, axisW))
  if not ax or not bx then return 0 end
  local vx, vy = bx - ax, by - ay
  local l2 = vx * vx + vy * vy
  if l2 < 1e-6 then return 0 end
  return ((mx - m.mx) * vx + (my - m.my) * vy) / l2
end

local function updateModal(mx, my, ev)
  local m = st.modal
  if not m then return end
  local snap = snapOn(ev)
  local grid = st.grid or 0.0625

  if m.kind == "grab" or m.kind == "extrude" then
    local d
    if m.dirW then
      local a = axisAmount(m, mx, my, m.dirW)
      if snap then a = V.round(a, grid) end
      d = V.mul(m.dirW, a); m.value = a
    elseif m.axis then
      local a = axisAmount(m, mx, my, AXES[m.axis])
      if snap then a = V.round(a, grid) end
      d = V.mul(AXES[m.axis], a); m.value = a
    else
      local ppu = pixelsPerUnit(m.pivotW)
      d = V.add(V.mul(st.C.right, (mx - m.mx) / ppu), V.mul(st.C.up, -(my - m.my) / ppu))
      if snap then d = { V.round(d[1], grid), V.round(d[2], grid), V.round(d[3], grid) } end
      m.value = nil
    end
    if m.obj then
      local dl = m.toL(d, true)
      for vi in pairs(m.verts) do
        local p = m.orig[vi]
        m.obj.verts[vi] = { p[1] + dl[1], p[2] + dl[2], p[3] + dl[3] }
      end
    else
      for i, ob in ipairs(m.objs) do
        local p = m.origT[i][1]
        ob.pos = { p[1] + d[1], p[2] + d[2], p[3] + d[3] }
      end
    end
  elseif m.kind == "rotate" then
    local px, py = m.pivotS[1], m.pivotS[2]
    local a0 = atan(m.my - py, m.mx - px)
    local a1 = atan(my - py, mx - px)
    local ang = a1 - a0
    if snap then ang = V.round(ang, pi / 12) end
    m.value = ang * 180 / pi
    local axisW = m.axis and AXES[m.axis] or V.mul(st.C.fwd, -1)
    -- screen y points down: rotate opposite so the model follows the mouse
    local signFix = -1
    if m.obj then
      local axL = V.norm(m.toL(axisW, true))
      for vi in pairs(m.verts) do
        local p = V.sub(m.orig[vi], m.pivotL)
        m.obj.verts[vi] = V.add(V.rotateAxis(p, axL, ang * signFix), m.pivotL)
      end
    else
      local k = m.axis or 2
      local sgn = V.dot(AXES[k], V.mul(st.C.fwd, -1)) >= 0 and 1 or -1
      if not m.axis then sgn = 1 end
      for i, ob in ipairs(m.objs) do
        local r = V.copy(m.origT[i][2])
        r[k] = r[k] + m.value * signFix * sgn
        ob.rot = r
        -- orbit positions around the pivot for multi-object rotation
        local p = V.sub(m.origT[i][1], m.pivotW)
        ob.pos = V.add(V.rotateAxis(p, AXES[k], ang * signFix * sgn), m.pivotW)
      end
    end
  elseif m.kind == "scale" then
    local px, py = m.pivotS[1], m.pivotS[2]
    local d0 = max(4, sqrt((m.mx - px) ^ 2 + (m.my - py) ^ 2))
    local d1 = sqrt((mx - px) ^ 2 + (my - py) ^ 2)
    local s = d1 / d0
    if snap then s = V.round(s, 0.1) end
    m.value = s
    local sv = { s, s, s }
    if m.axis then sv = { 1, 1, 1 }; sv[m.axis] = s end
    if m.obj then
      -- scale along world axes expressed in local space
      local toW = MS.toWorldFn(m.obj)
      for vi in pairs(m.verts) do
        local pw = toW(m.orig[vi])
        local q = V.sub(pw, m.pivotW)
        q = { q[1] * sv[1], q[2] * sv[2], q[3] * sv[3] }
        m.obj.verts[vi] = m.toL(V.add(q, m.pivotW))
      end
    else
      for i, ob in ipairs(m.objs) do
        local sc = m.origT[i][3]
        ob.scl = { sc[1] * sv[1], sc[2] * sv[2], sc[3] * sv[3] }
        local p = V.sub(m.origT[i][1], m.pivotW)
        ob.pos = V.add({ p[1] * sv[1], p[2] * sv[2], p[3] * sv[3] }, m.pivotW)
      end
    end
  elseif m.kind == "inset" then
    local ppu = pixelsPerUnit(m.pivotW)
    local dist = sqrt((mx - m.pivotS[1]) ^ 2 + (my - m.pivotS[2]) ^ 2)
    local d0 = sqrt((m.mx - m.pivotS[1]) ^ 2 + (m.my - m.pivotS[2]) ^ 2)
    local amount = max(0, (d0 - dist) / ppu)
    if snap then amount = V.round(amount, grid) end
    m.value = amount
    local fresh = MS.copyObject(m.origObj)
    local inner = MS.insetFaces(fresh, m.faces, amount)
    for k, v in pairs(fresh) do m.obj[k] = v end
    m.inner = inner
  end
  st.dirty = true
end

local function endModal(ok)
  local m = st.modal
  if not m then return end
  st.modal = nil
  if ok then
    local labels = { grab = "3D move", rotate = "3D rotate", scale = "3D scale", extrude = "3D extrude", inset = "3D inset" }
    if m.kind == "inset" and m.inner then st.selF = m.inner; syncSel("face") end
    commit(labels[m.kind] or "3D edit", { unwrap = (m.kind == "extrude" or m.kind == "inset") })
  else
    if m.obj then
      for k, v in pairs(m.origObj) do m.obj[k] = v end
      if m.kind == "extrude" or m.kind == "inset" then
        st.selF = m.origSelF or st.selF
        syncSel("face")
      end
    else
      for i, ob in ipairs(m.objs) do
        ob.pos, ob.rot, ob.scl = m.origT[i][1], m.origT[i][2], m.origT[i][3]
      end
    end
    pruneSel()
  end
  st.dirty = true
end

--------------------------------------------------------------------------------
-- Operations
--------------------------------------------------------------------------------

local function faceSelectionForOps()
  syncSel()
  if next(st.selF) then return st.selF end
  return nil
end

local OPS = {}

function OPS.extrude(mx, my)
  local o = activeObj()
  if st.mode ~= "edit" or not o then return status("Extrude works on faces in Edit Mode (Tab).") end
  local fs = faceSelectionForOps()
  if not fs then return status("Select faces to extrude.") end
  local origObj = MS.copyObject(o)
  local origSel = {}
  for k in pairs(fs) do origSel[k] = true end
  local n = MS.regionNormal(o, fs)
  local moved = MS.extrudeFaces(o, fs)
  local toW = MS.toWorldFn(o)
  local nW = V.norm(V.sub(toW(n), toW({ 0, 0, 0 })))
  startModal("extrude", mx or st.lastMx or st.lastW / 2, my or st.lastMy or st.lastH / 2,
    { verts = moved, origObj = origObj, dirW = nW })
  if st.modal then st.modal.origSelF = origSel end
  st.dirty = true
end

function OPS.inset(mx, my)
  local o = activeObj()
  if st.mode ~= "edit" or not o then return status("Inset works on faces in Edit Mode.") end
  local fs = faceSelectionForOps()
  if not fs then return status("Select faces to inset.") end
  local faces = {}
  for k in pairs(fs) do faces[k] = true end
  startModal("inset", mx or st.lastMx or st.lastW / 2, my or st.lastMy or st.lastH / 2,
    { faces = faces, origObj = MS.copyObject(o) })
  if st.modal then st.modal.origSelF = faces end
end

function OPS.loopcut(mx, my)
  local o = activeObj()
  if st.mode ~= "edit" or not o then return status("Loop Cut works in Edit Mode.") end
  local key
  if st.selMode == "edge" and count(st.selE) == 1 then key = next(st.selE) end
  key = key or (mx and pickEdge(mx, my)) or st.hoverE
  if not key then return status("Hover an edge (or select one edge) and press Ctrl+R.") end
  local a, b = key:match("(%d+):(%d+)")
  local newV = MS.loopCut(o, tonumber(a), tonumber(b), st.cuts or 1)
  if not next(newV) then return status("No quad ring through that edge.") end
  st.selMode = "vert"; st.selV = newV; syncSel("vert")
  commit("3D loop cut")
  if st.dlg then st.dlg:modify { id = "sm_vert", selected = true } end
end

function OPS.delete()
  if st.mode == "object" then
    local keep = {}
    for _, o in ipairs(st.scene.objects) do if not st.objSel[o] then keep[#keep + 1] = o end end
    if #keep == #st.scene.objects then return end
    st.scene.objects = keep
    st.objSel = {}
    st.active = keep[#keep]
    commit("3D delete objects", { unwrap = false })
    return
  end
  local o = activeObj()
  if not o then return end
  syncSel()
  if st.selMode == "face" then MS.deleteFaces(o, st.selF)
  else MS.deleteVerts(o, st.selV) end
  clearEditSel()
  commit("3D delete", { unwrap = false })
end

function OPS.merge()
  local o = activeObj()
  if st.mode ~= "edit" or not o then return end
  syncSel()
  if count(st.selV) < 2 then return status("Select at least two vertices to merge.") end
  MS.mergeVerts(o, st.selV)
  clearEditSel()
  commit("3D merge", { unwrap = false })
end

function OPS.subdivide()
  local o = activeObj()
  if st.mode ~= "edit" or not o then return end
  local fs = faceSelectionForOps()
  if not fs then return status("Select faces to subdivide.") end
  MS.subdivide(o, fs)
  clearEditSel()
  commit("3D subdivide")
end

function OPS.flip()
  local o = activeObj()
  if st.mode == "edit" and o then
    local fs = faceSelectionForOps()
    if fs then MS.flipFaces(o, fs); commit("3D flip normals", { unwrap = false }) end
  end
end

-- Make a face from the selected vertices (ordered around their centre).
function OPS.makeFace()
  local o = activeObj()
  if st.mode ~= "edit" or not o then return end
  syncSel()
  local list = {}
  for vi in pairs(st.selV) do list[#list + 1] = vi end
  if #list < 3 then return status("Select 3 or more vertices to make a face.") end
  local pts = {}
  for i, vi in ipairs(list) do pts[i] = o.verts[vi] end
  local c = V.centroid(pts)
  -- best-fit normal by Newell over the angular order around the camera view
  local toL = MS.toLocalFn(o)
  local viewL = V.norm(toL(V.mul(st.C.fwd, -1), true))
  local u = V.norm(V.cross(math.abs(viewL[2]) < 0.9 and { 0, 1, 0 } or { 1, 0, 0 }, viewL))
  local w = V.cross(viewL, u)
  table.sort(list, function(a, b)
    local pa, pb = V.sub(o.verts[a], c), V.sub(o.verts[b], c)
    return atan(V.dot(pa, w), V.dot(pa, u)) < atan(V.dot(pb, w), V.dot(pb, u))
  end)
  o.faces[#o.faces + 1] = { v = list }
  st.selMode = "face"; st.selF = { [#o.faces] = true }; syncSel("face")
  commit("3D make face")
end

function OPS.duplicate(mx, my)
  if st.mode == "object" then
    local objs = selectedObjects()
    if #objs == 0 then return end
    st.objSel = {}
    for _, o in ipairs(objs) do
      local c = MS.copyObject(o)
      c.name = MS.uniqueName(st.scene, o.name)
      st.scene.objects[#st.scene.objects + 1] = c
      st.objSel[c] = true
      st.active = c
    end
    startModal("grab", mx or st.lastMx, my or st.lastMy)
  else
    local o = activeObj()
    local fs = faceSelectionForOps()
    if not o or not fs then return status("Select faces to duplicate.") end
    local origObj = MS.copyObject(o)
    local map = {}
    local newF = {}
    for fi in pairs(fs) do
      local f = o.faces[fi]
      local nv = {}
      for k, vi in ipairs(f.v) do
        if not map[vi] then o.verts[#o.verts + 1] = V.copy(o.verts[vi]); map[vi] = #o.verts end
        nv[k] = map[vi]
      end
      o.faces[#o.faces + 1] = { v = nv }
      newF[#o.faces] = true
    end
    st.selF = newF; syncSel("face")
    local moved = {}
    for _, ni in pairs(map) do moved[ni] = true end
    startModal("grab", mx or st.lastMx, my or st.lastMy, { verts = moved, origObj = origObj })
    if st.modal then st.modal.kind = "extrude"; st.modal.dirW = nil end
  end
end

function OPS.unwrap(fill)
  local spr = st.sprite
  local res = U.unwrap(st.scene, spr.width, spr.height, { density = st.density, fit = true })
  if not res.ok then return status("Could not fit the UVs – enlarge the canvas.") end
  local extra
  if fill then
    local polysByObj = {}
    for oi, o in ipairs(st.scene.objects) do polysByObj[oi] = U.facePolys(o) end
    local base = st.baseColor
    extra = function()
      local layer = D.paintLayer(spr)
      if not layer then return end
      local frame = app.frame or spr.frames[1]
      local img = Image(spr.spec)
      for _, polys in pairs(polysByObj) do U.fillPolys(img, polys, base) end
      spr:newCel(layer, frame, img, Point(0, 0))
    end
  end
  st.text = D.commit(spr, st.scene, "3D unwrap", extra)
  texDirty()
  E.updateGuide()
  status(string.format("Unwrapped: %d islands at %.1f px per unit.", res.islands, res.density))
end

function OPS.mirror()
  local o = activeObj()
  if not o then return end
  MS.mirrorX(o)
  commit("3D mirror X", { unwrap = false })
  status("Mirrored across local X (shares the same texture pixels).")
end

function OPS.applyTransform()
  for _, o in ipairs(selectedObjects()) do MS.applyTransform(o) end
  commit("3D apply transform", { unwrap = false })
end

function OPS.join()
  local objs = selectedObjects()
  local a = activeObj()
  if #objs < 2 or not st.objSel[a] then return status("Select 2+ objects (the active one receives the rest).") end
  local keep = {}
  for _, o in ipairs(st.scene.objects) do
    if o ~= a and st.objSel[o] then MS.join(a, o) else keep[#keep + 1] = o end
  end
  st.scene.objects = keep
  st.objSel = { [a] = true }
  commit("3D join", { unwrap = false })
end

function OPS.selectAll()
  if st.mode == "object" then
    if next(st.objSel) then st.objSel = {} else for _, o in ipairs(st.scene.objects) do st.objSel[o] = true end end
  else
    local o = activeObj()
    if not o then return end
    if next(st.selV) then clearEditSel()
    else
      for vi in ipairs(o.verts) do st.selV[vi] = true end
      syncSel("vert")
    end
  end
  st.dirty = true
end

function OPS.selectLinked(mx, my)
  local o = activeObj()
  if st.mode ~= "edit" or not o then return end
  local seed = {}
  local fi = mx and pickFace(mx, my)
  if fi then seed[fi] = true else for k in pairs(st.selF) do seed[k] = true end end
  if not next(seed) then
    for k in pairs(MS.facesOfVerts(o, st.selV, false)) do seed[k] = true end
  end
  local all = MS.linkedFaces(o, seed)
  for k in pairs(all) do st.selF[k] = true end
  syncSel("face")
  st.dirty = true
end

function OPS.hide(unhide)
  if unhide then for _, o in ipairs(st.scene.objects) do o.hidden = nil end
  else for o in pairs(st.objSel) do o.hidden = true end; st.objSel = {} end
  commit(unhide and "3D unhide" or "3D hide", { unwrap = false })
end

E.OPS = OPS

local function addPrimitive(kind, opts)
  opts = opts or {}
  local o = MS.primitive(kind, opts)
  o.name = MS.uniqueName(st.scene, opts.name or (kind:sub(1, 1):upper() .. kind:sub(2)))
  o.pos = opts.pos or V.copy(st.cam.target and { st.cam.target[1], 0, st.cam.target[3] } or { 0, 0, 0 })
  st.scene.objects[#st.scene.objects + 1] = o
  st.objSel = { [o] = true }
  st.active = o
  if st.mode == "edit" then
    clearEditSel()
  end
  commit("3D add " .. kind)
  return o
end
E.addPrimitive = function(kind, opts) if st then return addPrimitive(kind, opts) end end

local function addDialog()
  local d = Dialog { title = "Add Mesh", parent = st.dlg }
  d:combobox { id = "kind", label = "Shape", option = "cube", options = MS.PRIMITIVES }
  d:number { id = "sx", label = "Size X / Y / Z", text = "1", decimals = 3 }
  d:number { id = "sy", text = "1", decimals = 3 }
  d:number { id = "sz", text = "1", decimals = 3 }
  d:number { id = "seg", label = "Segments", text = "8", decimals = 0 }
  d:number { id = "rings", label = "Rings (sphere)", text = "6", decimals = 0 }
  d:button { id = "ok", text = "Add", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  addPrimitive(r.kind, { size = { r.sx, r.sy, r.sz }, seg = max(3, r.seg), rings = max(2, r.rings) })
  repaint()
end
E.addDialog = function() if st then addDialog() end end

-- Exact values for the active object (N panel in Blender).
local function propsDialog()
  local o = activeObj()
  if not o then return status("No object.") end
  local d = Dialog { title = "Object: " .. o.name, parent = st.dlg }
  d:entry { id = "name", label = "Name", text = o.name }
  local function vec(id, label, v)
    d:number { id = id .. "1", label = label, text = string.format("%.4g", v[1]), decimals = 4 }
    d:number { id = id .. "2", text = string.format("%.4g", v[2]), decimals = 4 }
    d:number { id = id .. "3", text = string.format("%.4g", v[3]), decimals = 4 }
  end
  vec("p", "Position", o.pos)
  vec("r", "Rotation", o.rot)
  vec("s", "Scale", o.scl)
  d:check { id = "unlit", label = "Material", text = "Glow / unlit (screens, LEDs)", selected = o.unlit == true }
  d:number { id = "td", label = "Texel density ×", text = tostring(o.td or 1), decimals = 2 }
  d:check { id = "hidden", text = "Hidden", selected = o.hidden == true }
  d:button { id = "ok", text = "Apply", focus = true }
  d:button { id = "cancel", text = "Cancel" }
  d:show()
  local r = d.data
  if not r.ok then return end
  local name = (r.name or ""):gsub("%s", "_")
  if name ~= "" and name ~= o.name then o.name = MS.uniqueName(st.scene, name) end
  o.pos = { r.p1, r.p2, r.p3 }
  o.rot = { r.r1, r.r2, r.r3 }
  o.scl = { r.s1, r.s2, r.s3 }
  o.unlit = r.unlit or nil
  local td = (r.td and r.td > 0) and r.td or 1
  local tdChanged = td ~= (o.td or 1)
  o.td = td ~= 1 and td or nil
  o.hidden = r.hidden or nil
  commit("3D object properties", { unwrap = false })
  if tdChanged then status("Texel density changed – press U (Unwrap) to apply it.") end
  repaint()
end
E.propsDialog = function() if st then propsDialog() end end

local function fillActiveObject()
  local o = activeObj()
  if not o then return end
  local fs = (st.mode == "edit" and next(st.selF)) and st.selF or MS.facesByDir(o, "all")
  local spr = st.sprite
  local layer = D.paintLayer(spr)
  if not layer then return end
  local polys = U.facePolys(o, fs)
  D.preserveSite(spr, function()
    app.sprite = spr
    local frame = app.frame or spr.frames[1]
    app.transaction("3D fill object", function()
      local img = Image(spr.spec)
      local cel = layer:cel(frame)
      if cel then img:drawImage(cel.image, cel.position) end
      U.fillPolys(img, polys, app.fgColor)
      spr:newCel(layer, frame, img, Point(0, 0))
    end)
  end)
  texDirty()
end

--------------------------------------------------------------------------------
-- Camera
--------------------------------------------------------------------------------

local function frameAll()
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  local list = st.scene.objects
  if st.mode == "object" and next(st.objSel) then list = selectedObjects() end
  for _, o in ipairs(list) do
    if not o.hidden then
      local a, b = MS.bounds(o, MS.worldVerts(o))
      for k = 1, 3 do lo[k] = min(lo[k], a[k]); hi[k] = max(hi[k], b[k]) end
    end
  end
  if lo[1] == math.huge then lo, hi = { -0.5, 0, -0.5 }, { 0.5, 1, 0.5 } end
  st.cam.target = V.mul(V.add(lo, hi), 0.5)
  local size = max(0.5, V.len(V.sub(hi, lo)))
  st.cam.dist = size * 1.6 + 0.5
  st.cam.orthoSize = size * 1.2
  st.dirty = true
end
E.frameAll = function() if st then frameAll(); repaint() end end

local function setView(yaw, pitch)
  st.cam.yaw, st.cam.pitch = yaw, pitch
  st.dirty = true
  repaint()
end

local function orbit(dx, dy)
  st.cam.yaw = (st.cam.yaw - dx * 0.5) % 360
  st.cam.pitch = max(-89.5, min(89.5, st.cam.pitch + dy * 0.4))
  st.dirty = true
end

local function pan(dx, dy)
  local ppu = pixelsPerUnit(st.cam.target)
  st.cam.target = V.add(st.cam.target, V.add(V.mul(st.C.right, -dx / ppu), V.mul(st.C.up, dy / ppu)))
  st.dirty = true
end

local function zoom(steps)
  local f = 1.15 ^ steps
  st.cam.dist = max(0.3, min(200, st.cam.dist * f))
  st.cam.orthoSize = max(0.2, (st.cam.orthoSize or st.cam.dist * 0.8) * f)
  st.dirty = true
end

--------------------------------------------------------------------------------
-- Canvas events
--------------------------------------------------------------------------------

local function onpaint(ev)
  local gc = ev.context
  local w, h = gc.width, gc.height
  st.lastW, st.lastH = w, h
  if st.uvView then
    gc.color = Color { r = 44, g = 44, b = 54 }
    gc:fillRect(Rectangle(0, 0, w, h))
    drawUV(gc, w, h)
    return
  end
  if st.dirty or not st.img or st.renderW ~= w or st.renderH ~= h then
    st.renderW, st.renderH = w, h
    render(w, h)
  end
  gc:drawImage(st.img, Rectangle(0, 0, st.img.width, st.img.height),
    Rectangle(0, 0, st.img.width * st.pf, st.img.height * st.pf))
  if st.mode == "edit" then drawEditOverlay(gc) end
  if st.box then
    local b = st.box
    gc.strokeWidth = 1
    gc.color = Color { r = 255, g = 255, b = 255, a = 200 }
    gc:strokeRect(Rectangle(min(b.x0, b.x1), min(b.y0, b.y1), abs(b.x1 - b.x0), abs(b.y1 - b.y0)))
  end
  drawAxes(gc, w, h)
  drawModalHint(gc, w)
  -- status bar
  local o = activeObj()
  local nv, nf = 0, 0
  for _, ob in ipairs(st.scene.objects) do nv = nv + #ob.verts; nf = nf + #ob.faces end
  local modeName = ({ object = "Object Mode", edit = "Edit Mode", paint = "Paint" })[st.mode]
  local info
  if st.mode == "edit" then
    info = string.format("%s  %s | sel %d v %d f | %s", modeName, st.selMode, count(st.selV), count(st.selF), o and o.name or "-")
  elseif st.mode == "paint" then
    info = string.format("Paint (%s, brush %d) | Alt pick colour · bucket = face fill, Shift = whole object", paintTool(), brushSize())
  else
    info = string.format("%s | %d selected | active: %s", modeName, count(st.objSel), o and o.name or "-")
  end
  info = info .. string.format(" | V %d F %d", nv, nf)
  gc.color = Color { r = 30, g = 30, b = 38, a = 200 }
  gc:fillRect(Rectangle(0, h - 18, w, 18))
  gc.color = Color { r = 210, g = 214, b = 228 }
  gc:fillText(info, 6, h - 15)
  if st.msg and os.clock() - (st.msgTime or 0) < 6 then
    gc.color = Color { r = 255, g = 210, b = 120 }
    gc:fillText(st.msg, 8, 8)
  end
  if #st.scene.objects == 0 then
    gc.color = Color { r = 220, g = 220, b = 235 }
    gc:fillText("Empty scene – Shift+A or 'Add' to add a mesh", w / 2 - 140, h / 2)
  end
end

local function updateHover(mx, my)
  st.hoverV, st.hoverE, st.hoverF = nil, nil, nil
  if st.mode ~= "edit" or not st.buf then return end
  if st.selMode == "vert" then st.hoverV = pickVert(mx, my)
  elseif st.selMode == "edge" then st.hoverE = pickEdge(mx, my)
  else st.hoverF = pickFace(mx, my) end
end

local function clickSelect(mx, my, ev)
  local add = ev.shiftKey
  if st.mode == "object" then
    local oi = pickId(mx, my)
    local o = oi and st.scene.objects[oi]
    if not add then st.objSel = {} end
    if o then
      if add and st.objSel[o] and st.active == o then st.objSel[o] = nil
      else st.objSel[o] = true; st.active = o end
    end
  else
    if not add then clearEditSel() end
    if st.selMode == "vert" then
      local vi = pickVert(mx, my)
      if vi then if add and st.selV[vi] then st.selV[vi] = nil else st.selV[vi] = true end end
      syncSel("vert")
    elseif st.selMode == "edge" then
      local key = pickEdge(mx, my)
      if key then if add and st.selE[key] then st.selE[key] = nil else st.selE[key] = true end end
      syncSel("edge")
    else
      local fi = pickFace(mx, my)
      if not fi then
        -- clicking another object's face switches the active object
        local oi = pickId(mx, my)
        if oi and st.scene.objects[oi] ~= activeObj() then
          st.active = st.scene.objects[oi]
          clearEditSel()
          fi = pickFace(mx, my)
        end
      end
      if fi then if add and st.selF[fi] then st.selF[fi] = nil else st.selF[fi] = true end end
      syncSel("face")
    end
  end
  st.dirty = true
end

local function boxSelect(b, add)
  local x0, x1 = min(b.x0, b.x1), max(b.x0, b.x1)
  local y0, y1 = min(b.y0, b.y1), max(b.y0, b.y1)
  local function inside(p)
    local x, y = projectW(p)
    return x and x >= x0 and x <= x1 and y >= y0 and y <= y1
  end
  if st.mode == "object" then
    if not add then st.objSel = {} end
    for _, o in ipairs(st.scene.objects) do
      if not o.hidden then
        local a, bb = MS.bounds(o, MS.worldVerts(o))
        if inside(V.mul(V.add(a, bb), 0.5)) then st.objSel[o] = true; st.active = o end
      end
    end
  else
    local o = activeObj()
    if not o then return end
    if not add then clearEditSel() end
    local wv = MS.worldVerts(o)
    if st.selMode == "face" then
      for fi in ipairs(o.faces) do
        local c = MS.faceCenter(o, fi, wv)
        if inside(c) and visibleW(c) then st.selF[fi] = true end
      end
      syncSel("face")
    else
      for vi, p in ipairs(wv) do if inside(p) and visibleW(p) then st.selV[vi] = true end end
      syncSel("vert")
      if st.selMode == "edge" then syncSel("vert") end
    end
  end
  st.dirty = true
end

local function onmousedown(ev)
  local mx, my = ev.x, ev.y
  st.lastMx, st.lastMy = mx, my
  st.downX, st.downY = mx, my
  if st.modal then
    if ev.button == MouseButton.LEFT then endModal(true) else endModal(false) end
    repaint(); return
  end
  local isOrbit = ev.button == MouseButton.RIGHT or ev.button == MouseButton.MIDDLE
    or (ev.button == MouseButton.LEFT and ev.altKey and st.mode ~= "paint")
  if st.uvView then
    if ev.button == MouseButton.LEFT then
      local fi = uvPickFace(mx, my)
      if fi and st.selF[fi] and not ev.shiftKey then
        local o = activeObj()
        st.drag = { kind = "uvmove", u0 = { uvAt(mx, my) }, orig = MS.copyObject(o) }
      else
        if not ev.shiftKey then clearEditSel() end
        if fi then st.selF[fi] = true end
        syncSel("face")
        if fi then st.drag = { kind = "uvmove", u0 = { uvAt(mx, my) }, orig = MS.copyObject(activeObj()) } end
      end
    else
      st.drag = { kind = "uvpan" }
    end
    repaint(); return
  end
  if isOrbit then
    st.drag = { kind = (ev.shiftKey and "pan") or "orbit" }
  elseif ev.button == MouseButton.LEFT then
    if st.mode == "paint" then
      local tx, ty, hit = texelAt(mx, my)
      if ev.altKey then
        if tx then
          local tex = ensureTexture()
          local c = tex.data[ty * tex.w + tx] or 0
          app.fgColor = Color { r = c & 255, g = (c >> 8) & 255, b = (c >> 16) & 255, a = 255 }
        end
      elseif paintTool() == "paint_bucket" then
        if hit then faceFill(hit, ev.shiftKey) end
      else
        st.stroke = { segs = {}, tool = paintTool(), erase = paintTool() == "eraser" }
        if tx then strokeAdd(tx, ty, hit) end
        st.dirty = true
      end
    else
      st.drag = { kind = "select", shift = ev.shiftKey }
    end
  end
  repaint()
end

local function onmousemove(ev)
  local mx, my = ev.x, ev.y
  local dx, dy = mx - (st.lastMx or mx), my - (st.lastMy or my)
  st.lastMx, st.lastMy = mx, my
  if st.modal then
    updateModal(mx, my, ev)
    repaint(); return
  end
  local drag = st.drag
  if drag then
    if drag.kind == "orbit" then orbit(dx, dy); st.orbiting = true
    elseif drag.kind == "pan" then pan(dx, dy)
    elseif drag.kind == "uvpan" then st.uvPanX, st.uvPanY = (st.uvPanX or 0) + dx, (st.uvPanY or 0) + dy
    elseif drag.kind == "uvmove" then
      local u, v = uvAt(mx, my)
      local du, dv = floor(u - drag.u0[1] + 0.5), floor(v - drag.u0[2] + 0.5)
      local o = activeObj()
      for fi in pairs(st.selF) do
        local f, of = o.faces[fi], drag.orig.faces[fi]
        if f and f.uv and of and of.uv then
          for k, t in ipairs(of.uv) do f.uv[k] = { t[1] + du, t[2] + dv } end
        end
      end
      drag.moved = (du ~= 0 or dv ~= 0)
    elseif drag.kind == "select" then
      if abs(mx - st.downX) + abs(my - st.downY) > 4 then
        st.box = { x0 = st.downX, y0 = st.downY, x1 = mx, y1 = my }
      end
    end
    st.dirty = true
  elseif st.stroke then
    local tx, ty, hit = texelAt(mx, my)
    if tx then strokeAdd(tx, ty, hit); st.dirty = true end
  else
    if not st.uvView and st.buf then
      local before = tostring(st.hoverV) .. tostring(st.hoverE) .. tostring(st.hoverF)
      updateHover(mx, my)
      if before == tostring(st.hoverV) .. tostring(st.hoverE) .. tostring(st.hoverF) then return end
    end
  end
  repaint()
end

local function onmouseup(ev)
  local mx, my = ev.x, ev.y
  local drag = st.drag
  st.drag = nil
  st.orbiting = false
  if st.stroke then strokeCommit() end
  if drag then
    if drag.kind == "select" then
      if st.box then boxSelect(st.box, drag.shift) else clickSelect(mx, my, ev) end
      st.box = nil
      refreshObjList()
    elseif drag.kind == "uvmove" and drag.moved then
      commit("3D move UVs", { unwrap = false })
    end
  end
  st.dirty = true
  repaint()
end

local function onwheel(ev)
  local dx, dy = ev.deltaX or 0, ev.deltaY or 0
  if st.uvView then
    local z = st.uvZoom or 1
    if dy < 0 then st.uvZoom = min(32, z + 1) elseif dy > 0 then st.uvZoom = max(1, z - 1) end
    repaint(); return
  end
  if st.touchpad and not (ev.ctrlKey or ev.metaKey or ev.altKey) then
    if ev.shiftKey then pan(-dx * 4, -dy * 4) else orbit(dx * 4, dy * 4) end
  else
    zoom(dy > 0 and 1 or (dy < 0 and -1 or 0))
  end
  repaint()
end

local function setMode(mode)
  if st.modal then endModal(false) end
  if mode == "edit" and not activeObj() then status("Add a mesh first."); mode = "object" end
  st.mode = mode
  if mode == "edit" then pruneSel() end
  st.dirty = true
  if st.dlg then
    pcall(function() st.dlg:modify { id = "mode_" .. mode, selected = true } end)
  end
  repaint()
end
E.setMode = function(m) if st then setMode(m) end end

local function setSelMode(m)
  if st.mode ~= "edit" then setMode("edit") end
  syncSel()
  st.selMode = m
  if m == "face" then st.selF = MS.facesOfVerts(activeObj(), st.selV, true); syncSel("face")
  elseif m == "vert" then syncSel("vert") end
  pcall(function() st.dlg:modify { id = "sm_" .. m, selected = true } end)
  st.dirty = true
  repaint()
end

local function onkeydown(ev)
  local code = ev.code or ""
  local ctrl = ev.ctrlKey or ev.metaKey
  local handled = true
  local mx, my = st.lastMx or (st.lastW or 400) / 2, st.lastMy or (st.lastH or 300) / 2

  if st.modal then
    if code == "Escape" then endModal(false)
    elseif code == "Enter" or code == "NumpadEnter" or code == "Space" then endModal(true)
    elseif code == "KeyX" or code == "KeyY" or code == "KeyZ" then
      local a = ({ KeyX = 1, KeyY = 2, KeyZ = 3 })[code]
      if st.modal.dirW then
        -- extrude: switch from normal to a world axis
        st.modal.dirW = nil
      end
      st.modal.axis = (st.modal.axis == a) and nil or a
      updateModal(mx, my, ev)
    else handled = false end
    if handled then ev.stopPropagation(); repaint() end
    return
  end

  if ctrl and code == "KeyZ" then
    app.sprite = st.sprite
    if ev.shiftKey then app.redo() else app.undo() end
  elseif ctrl and code == "KeyY" then app.sprite = st.sprite; app.redo()
  elseif ctrl and code == "KeyR" then OPS.loopcut(mx, my)
  elseif code == "Tab" then setMode(st.mode == "edit" and "object" or "edit")
  elseif code == "KeyP" and not ctrl then setMode(st.mode == "paint" and "object" or "paint")
  elseif st.mode == "paint" then handled = false
  elseif code == "Digit1" and st.mode == "edit" then setSelMode("vert")
  elseif code == "Digit2" and st.mode == "edit" then setSelMode("edge")
  elseif code == "Digit3" and st.mode == "edit" then setSelMode("face")
  elseif code == "Numpad1" then setView(0, 0)
  elseif code == "Numpad3" then setView(90, 0)
  elseif code == "Numpad7" then setView(0, 89.5)
  elseif code == "Numpad5" then st.cam.ortho = not st.cam.ortho; st.dirty = true
  elseif code == "Home" or code == "NumpadDecimal" then frameAll()
  elseif code == "KeyA" and ev.shiftKey then addDialog()
  elseif code == "KeyA" then OPS.selectAll()
  elseif code == "KeyG" then startModal("grab", mx, my)
  elseif code == "KeyR" then startModal("rotate", mx, my)
  elseif code == "KeyS" then startModal("scale", mx, my)
  elseif code == "KeyE" then OPS.extrude(mx, my)
  elseif code == "KeyI" then OPS.inset(mx, my)
  elseif code == "KeyD" and ev.shiftKey then OPS.duplicate(mx, my)
  elseif code == "KeyX" or code == "Delete" or code == "Backspace" then OPS.delete()
  elseif code == "KeyM" then OPS.merge()
  elseif code == "KeyF" then OPS.makeFace()
  elseif code == "KeyL" then OPS.selectLinked(mx, my)
  elseif code == "KeyU" then OPS.unwrap(false)
  elseif code == "KeyH" then OPS.hide(ev.altKey)
  elseif code == "KeyJ" and ctrl then OPS.join()
  elseif code == "KeyN" then propsDialog()
  else handled = false end
  if handled then ev.stopPropagation(); repaint() end
end

--------------------------------------------------------------------------------
-- UV guide layer: wireframe of all UVs on a hidden-from-texture '@uv' layer
--------------------------------------------------------------------------------

function E.updateGuide(spr, scene, create)
  spr = spr or (st and st.sprite)
  scene = scene or (st and st.scene)
  if not spr or not scene then return end
  local layer = D.findLayer(spr, "@uv")
  if not layer and not create then return end
  D.preserveSite(spr, function()
    app.sprite = spr
    app.transaction("3D UV guide", function()
      if not layer then
        layer = spr:newLayer()
        layer.name = "@uv"
        layer.opacity = 150
        layer.stackIndex = #spr.layers
      end
      local img = Image(spr.spec)
      local col = Color { r = 255, g = 255, b = 255, a = 255 }
      for _, o in ipairs(scene.objects) do
        for _, f in ipairs(o.faces) do
          if f.uv then
            local n = #f.uv
            for k = 1, n do
              local a, b = f.uv[k], f.uv[k % n + 1]
              local steps = max(1, ceil(max(abs(b[1] - a[1]), abs(b[2] - a[2]))))
              for i = 0, steps do
                local x = floor(a[1] + (b[1] - a[1]) * i / steps)
                local y = floor(a[2] + (b[2] - a[2]) * i / steps)
                x = min(x, spr.width - 1); y = min(y, spr.height - 1)
                if x >= 0 and y >= 0 then img:drawPixel(x, y, col) end
              end
            end
          end
        end
      end
      spr:newCel(layer, spr.frames[1], img, Point(0, 0))
    end)
  end)
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------

local function attach(spr)
  if st.listener and st.sprite then pcall(function() st.sprite.events:off(st.listener) end) end
  st.sprite = spr
  st.text = nil
  st.scene = MS.newScene()
  st.objSel, st.active = {}, nil
  clearEditSel()
  reloadFromSprite()
  st.listener = spr.events:on("change", function()
    if st and st.sprite == spr and not st.modal and not st.stroke then reloadFromSprite(); refreshObjList(); repaint() end
  end)
  frameAll()
end

function E.close()
  if not st then return end
  local d = st.dlg
  if st.listener and st.sprite then pcall(function() st.sprite.events:off(st.listener) end) end
  if st.siteListener then pcall(function() app.events:off(st.siteListener) end) end
  st = nil
  if d then pcall(function() d:close() end) end
end

function E.isOpen() return st ~= nil end
function E.reload() if st then st.text = nil; reloadFromSprite(); st.dirty = true; repaint() end end
function E.sprite() return st and st.sprite end

function E.open(spr)
  if st then
    if st.sprite ~= spr then attach(spr) end
    repaint()
    return
  end
  st = {
    mode = "object", selMode = "face", objSel = {}, selV = {}, selE = {}, selF = {},
    cam = { target = { 0, 0.5, 0 }, yaw = 35, pitch = 25, dist = 4, fov = 40, ortho = false },
    pf = 2, shading = true, ground = true, xray = false, autoUV = true, density = 16,
    grid = 0.0625, cuts = 1, dirty = true,
    baseColor = Color { r = 200, g = 200, b = 210 },
  }
  attach(spr)
  st.siteListener = app.events:on("sitechange", function()
    if not st then return end
    local s = app.sprite
    if s and s ~= st.sprite and D.hasModel(s) then attach(s); repaint()
    elseif s == st.sprite then texDirty(); repaint() end
  end)

  local dlg = Dialog { title = "Poly 3D", resizeable = true, onclose = function()
    if st then
      if st.listener and st.sprite then pcall(function() st.sprite.events:off(st.listener) end) end
      if st.siteListener then pcall(function() app.events:off(st.siteListener) end) end
      st = nil
    end
  end }
  st.dlg = dlg

  dlg:radio { id = "mode_object", text = "Object", selected = true, onclick = function() setMode("object") end }
  dlg:radio { id = "mode_edit", text = "Edit", onclick = function() setMode("edit") end }
  dlg:radio { id = "mode_paint", text = "Paint", onclick = function() setMode("paint") end }
  dlg:separator()
  dlg:radio { id = "sm_vert", text = "Vert", onclick = function() setSelMode("vert") end }
  dlg:radio { id = "sm_edge", text = "Edge", onclick = function() setSelMode("edge") end }
  dlg:radio { id = "sm_face", text = "Face", selected = true, onclick = function() setSelMode("face") end }
  dlg:check { id = "uv", text = "UV", onclick = function() st.uvView = dlg.data.uv; repaint() end }
  dlg:check { id = "xray", text = "X-Ray", onclick = function() st.xray = dlg.data.xray; st.dirty = true; repaint() end }
  dlg:check { id = "ortho", text = "Ortho", onclick = function() st.cam.ortho = dlg.data.ortho; st.dirty = true; repaint() end }
  dlg:check { id = "shade", text = "Shading", selected = true, onclick = function() st.shading = dlg.data.shade; st.dirty = true; repaint() end }
  dlg:check { id = "touch", text = "Touchpad", onclick = function() st.touchpad = dlg.data.touch end }
  dlg:newrow()
  dlg:combobox { id = "objlist", label = "Object", options = { "(no objects)" }, onchange = function()
    local name = dlg.data.objlist
    for _, o in ipairs(st.scene.objects) do
      if o.name == name then
        st.active = o
        if st.mode ~= "edit" then st.objSel = { [o] = true } else clearEditSel() end
      end
    end
    st.dirty = true; repaint()
  end }
  dlg:button { text = "Properties…", onclick = function() propsDialog() end }
  dlg:button { text = "Fill with FG", onclick = function() fillActiveObject(); repaint() end }
  dlg:button { text = "Undo", onclick = function() app.sprite = st.sprite; app.undo() end }
  dlg:button { text = "Redo", onclick = function() app.sprite = st.sprite; app.redo() end }
  dlg:newrow()
  dlg:canvas { id = "view", width = 560, height = 380, hexpand = true, vexpand = true,
    ontouchmagnify = function(ev) zoom(-(ev.magnification or 0) * 8); repaint() end,
    onpaint = onpaint, onmousedown = onmousedown, onmousemove = onmousemove, onmouseup = onmouseup,
    onwheel = onwheel, onkeydown = onkeydown }
  dlg:newrow()
  dlg:button { text = "Add…", onclick = addDialog }
  dlg:button { text = "Extrude (E)", onclick = function() OPS.extrude(); repaint() end }
  dlg:button { text = "Inset (I)", onclick = function() OPS.inset(); repaint() end }
  dlg:button { text = "Loop Cut", onclick = function() OPS.loopcut(st.lastMx, st.lastMy); repaint() end }
  dlg:button { text = "Subdivide", onclick = function() OPS.subdivide(); repaint() end }
  dlg:button { text = "Merge (M)", onclick = function() OPS.merge(); repaint() end }
  dlg:button { text = "Face (F)", onclick = function() OPS.makeFace(); repaint() end }
  dlg:button { text = "Delete", onclick = function() OPS.delete(); repaint() end }
  dlg:newrow()
  dlg:button { text = "Move (G)", onclick = function() startModal("grab", st.lastMx or 300, st.lastMy or 200); repaint() end }
  dlg:button { text = "Rotate (R)", onclick = function() startModal("rotate", st.lastMx or 300, st.lastMy or 200); repaint() end }
  dlg:button { text = "Scale (S)", onclick = function() startModal("scale", st.lastMx or 300, st.lastMy or 200); repaint() end }
  dlg:button { text = "Duplicate", onclick = function() OPS.duplicate(); repaint() end }
  dlg:button { text = "Mirror X", onclick = function() OPS.mirror(); repaint() end }
  dlg:button { text = "Flip", onclick = function() OPS.flip(); repaint() end }
  dlg:button { text = "Join", onclick = function() OPS.join(); repaint() end }
  dlg:button { text = "Apply Xform", onclick = function() OPS.applyTransform(); repaint() end }
  dlg:newrow()
  dlg:button { text = "Unwrap (U)", onclick = function() OPS.unwrap(false); repaint() end }
  dlg:button { text = "Unwrap + Fill", onclick = function() OPS.unwrap(true); repaint() end }
  dlg:button { text = "UV Guide", onclick = function() E.updateGuide(nil, nil, true) end }
  dlg:number { id = "density", label = "px/unit", text = "16", decimals = 0,
    onchange = function() st.density = max(1, dlg.data.density or 16) end }
  dlg:number { id = "cuts", label = "cuts", text = "1", decimals = 0,
    onchange = function() st.cuts = max(1, dlg.data.cuts or 1) end }
  dlg:slider { id = "pf", label = "Pixel", min = 1, max = 4, value = 2,
    onchange = function() st.pf = dlg.data.pf; st.dirty = true; repaint() end }
  dlg:newrow()
  dlg:button { text = "Front", onclick = function() setView(0, 0) end }
  dlg:button { text = "Right", onclick = function() setView(90, 0) end }
  dlg:button { text = "Back", onclick = function() setView(180, 0) end }
  dlg:button { text = "Top", onclick = function() setView(0, 89.5) end }
  dlg:button { text = "Persp", onclick = function() setView(35, 25) end }
  dlg:button { text = "Frame", onclick = function() frameAll(); repaint() end }
  dlg:button { text = "Render…", onclick = function() P3.commands.renderDialog(st.sprite) end }
  dlg:button { text = "Export OBJ…", onclick = function() P3.commands.exportDialog(st.sprite) end }
  dlg:button { text = "?", onclick = function() P3.commands.help() end }
  dlg:show { wait = false }
  refreshObjList()
end

-- Test hooks
E._test = {
  state = function() return st end,
  down = function(e) onmousedown(e) end, move = function(e) onmousemove(e) end,
  up = function(e) onmouseup(e) end, key = function(e) e.stopPropagation = e.stopPropagation or function() end; onkeydown(e) end,
  wheel = function(e) onwheel(e) end,
  render = function(w, h) st.lastW, st.lastH = w, h; render(w, h); return st.img end,
  project = function(p) return projectW(p) end,
  commit = function(l) commit(l) end,
}

return E
