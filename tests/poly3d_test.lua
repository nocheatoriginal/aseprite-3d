-- GUI self-test for the Poly 3D editor. Run with:
--   POLY3D_TEST=$PWD/tests/poly3d_test.lua /Applications/Aseprite.app/Contents/MacOS/aseprite
-- Results go to /tmp/p3t/gui.txt, view snapshots to /tmp/p3t/gui_*.png
local out = io.open("/tmp/p3t/gui.txt", "w")
local function log(...)
  local t = {}
  for i = 1, select("#", ...) do t[#t + 1] = tostring(select(i, ...)) end
  out:write(table.concat(t, " ") .. "\n"); out:flush()
end

local ok, err = pcall(function()
  local MS, D, K, E = P3.mesh, P3.doc, P3.commands, P3.editor
  local spr = Sprite(64, 64, ColorMode.RGB)
  spr.layers[1].name = "texture"
  K.initModel(spr, "cube", { density = 16 })
  E.open(spr)
  local T = E._test
  local st = T.state()
  local W, H = 640, 420
  local function R() return T.render(W, H) end
  local function ev(x, y, extra)
    local e = { x = x, y = y, button = MouseButton.LEFT }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
  end
  local function key(code, extra)
    local e = { code = code, key = "" }
    for k, v in pairs(extra or {}) do e[k] = v end
    T.key(e)
  end
  local function counts()
    local s = D.load(spr)
    local o = s.objects[1]
    return o and #o.verts or 0, o and #o.faces or 0, #s.objects
  end
  local function click(x, y, extra) T.down(ev(x, y, extra)); T.up(ev(x, y, extra)) end
  st.cam.yaw, st.cam.pitch = 35, 25
  R()
  log("start v/f/objs", counts())

  -- object mode: select + grab
  local cx, cy = T.project({ 0, 0.5, 0 })
  click(cx, cy)
  log("object selected", st.active and st.active.name, next(st.objSel) ~= nil)
  st.lastMx, st.lastMy = cx, cy
  key("KeyG")
  T.move(ev(cx + 60, cy))
  T.down(ev(cx + 60, cy)); T.up(ev(cx + 60, cy))
  local o = D.load(spr).objects[1]
  log("after grab pos", o.pos[1], o.pos[2], o.pos[3])
  key("KeyZ", { ctrlKey = true })
  log("after undo pos", D.load(spr).objects[1].pos[1])

  -- edit mode: select top face, extrude up 0.5
  key("Tab")
  log("mode", st.mode, st.selMode)
  R()
  local tx, ty = T.project({ 0, 1, 0 })
  click(tx, ty)
  log("top face selected", next(st.selF))
  st.lastMx, st.lastMy = tx, ty
  key("KeyE")
  log("extrude modal", st.modal and st.modal.kind)
  T.move(ev(tx, ty - 40, { ctrlKey = true }))
  T.down(ev(tx, ty - 40)); T.up(ev(tx, ty - 40))
  local v, f = counts()
  log("after extrude v/f", v, f)
  local top = 0
  for _, p in ipairs(D.load(spr).objects[1].verts) do top = math.max(top, p[2]) end
  log("top height", top)

  -- inset the (still selected) top face
  R()
  local ix, iy = T.project({ 0, top, 0 })
  st.lastMx, st.lastMy = ix + 80, iy
  key("KeyI")
  T.move(ev(ix + 40, iy))
  T.down(ev(ix + 40, iy)); T.up(ev(ix + 40, iy))
  log("after inset v/f", counts())

  -- loop cut on a vertical edge (front-right corner)
  R()
  local ex, ey = T.project({ 0.5, 0.5, 0.5 })
  T.move(ev(ex, ey))
  key("KeyR", { ctrlKey = true })
  log("after loopcut v/f", counts())

  -- undo / redo through Aseprite
  key("KeyZ", { ctrlKey = true })
  log("undo loopcut v/f", counts())
  key("KeyZ", { ctrlKey = true, shiftKey = true })
  log("redo loopcut v/f", counts())

  -- add a cylinder, delete it
  key("Tab")
  E.addPrimitive("cylinder", { size = { 0.6, 0.4, 0.6 }, seg = 8, pos = { 1.2, 0, 0 } })
  log("objects after add", select(3, counts()))
  R()
  R():saveAs("/tmp/p3t/gui_model.png")

  -- paint: draw a red stroke over the front face
  app.fgColor = Color { r = 255, g = 0, b = 0 }
  app.tool = "pencil"
  key("KeyP")
  log("mode", st.mode)
  R()
  local px, py = T.project({ -0.3, 0.4, 0.5 })
  local qx, qy = T.project({ 0.3, 0.4, 0.5 })
  T.down(ev(px, py)); T.move(ev((px + qx) / 2, py)); T.move(ev(qx, qy)); T.up(ev(qx, qy))
  local img = Image(spr.spec); img:drawSprite(spr, 1)
  local red = 0
  for it in img:pixels() do
    local c = it()
    if (c & 255) == 255 and ((c >> 8) & 255) == 0 then red = red + 1 end
  end
  log("red texels after stroke", red)
  R():saveAs("/tmp/p3t/gui_paint.png")

  -- bucket on the right face
  app.fgColor = Color { r = 0, g = 0, b = 255 }
  app.tool = "paint_bucket"
  local bx, by = T.project({ 0.5, 0.3, 0 })
  T.down(ev(bx, by)); T.up(ev(bx, by))
  img = Image(spr.spec); img:drawSprite(spr, 1)
  local blue = 0
  for it in img:pixels() do local c = it(); if (c & 255) == 0 and ((c >> 16) & 255) == 255 then blue = blue + 1 end end
  log("blue texels after face fill", blue)
  app.tool = "pencil"
  R():saveAs("/tmp/p3t/gui_paint2.png")
  key("KeyP")

  -- export + render
  local r = K.exportObj(spr, "/tmp/p3t/gui.obj")
  log("export", r.objects, r.faces)
  local rs = K.renderToSprite(spr, D.load(spr), { yaw = 35, pitch = 30, turntable = 8, keepFocus = true })
  log("render sprite", rs.width, rs.height, #rs.frames)
  K.saveRender(rs, "/tmp/p3t/gui_turn.png"); log("png ok")
  K.saveRender(rs, "/tmp/p3t/gui_turn.gif"); log("gif ok")
  spr:saveAs("/tmp/p3t/gui_model.aseprite")
  log("done")
end)
if not ok then log("ERROR", err, debug and debug.traceback and "" or "") end
out:close()
