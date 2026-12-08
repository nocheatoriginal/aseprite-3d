-- Drives the Voxel 3D editor with synthetic mouse events in a GUI instance.
local out = io.open("/tmp/vxt/editor_test.txt", "w")
local function log(...) local t = {} for i=1,select("#",...) do t[#t+1]=tostring(select(i,...)) end out:write(table.concat(t," ").."\n"); out:flush() end
local ok, err = pcall(function()
  local VM, E = VX.model, VX.editor
  local spr = VM.newDocument(12, 12, 10)
  E.open(spr)
  local T = E._test
  local st = T.state()
  st.zoom = 12; st.yaw = 30; st.pitch = 30
  local function RR() return T.render(st.lastW or 560, st.lastH or 440) end
  RR()
  local function ev(x, y, extra) local e = { x = x, y = y, button = MouseButton.LEFT } for k,v in pairs(extra or {}) do e[k]=v end return e end
  local function cnt() return VM.load(spr, 1):count() end
  -- ground click at centre of grid cell (6,6)
  local gx, gy = T.project(6.5, 6.5, 0)
  log("ground hit", (function() local h=T.hit(gx,gy) return h and (h.x..","..h.y..","..h.z) or "nil" end)())
  st.tool = "attach"; T.down(ev(gx, gy)); T.up(ev(gx, gy))
  log("after attach", cnt())
  -- attach on top of that voxel
  RR()
  local tx, ty = T.project(6.5, 6.5, 1)
  local h = T.hit(tx, ty); log("top hit", h and (h.x..","..h.y..","..h.z.." n="..table.concat(h.n,",")) or "nil")
  T.down(ev(tx, ty)); T.up(ev(tx, ty)); log("after attach top", cnt())
  -- box on ground from (1,1) to (4,3)
  st.tool = "box"; RR()
  local ax, ay = T.project(1.5, 1.5, 0); local bx, by = T.project(4.5, 3.5, 0)
  local function hs(h) return h and (h.x..','..h.y..','..h.z..' v='..tostring(h.voxel)) or 'nil' end
  log('box hits', hs(T.hit(ax,ay)), hs(T.hit(bx,by)), ax, ay, bx, by)
  T.down(ev(ax, ay)); log('after down', st.work and st.work:count(), hs(T.hit(bx,by))); T.move(ev(bx, by)); log('after move', st.work and st.work:count(), st.dragStart and table.concat(st.dragStart.cell, ','), st.dragLast and table.concat(st.dragLast, ',')); T.up(ev(bx, by)); log("after box (+12)", cnt())
  -- extrude the box top
  st.tool = "extrude"; RR()
  local ex, ey = T.project(2.5, 2.5, 1)
  T.down(ev(ex, ey)); T.up(ev(ex, ey)); log("after extrude (+12)", cnt())
  -- mirror X attach
  st.tool = "attach"; st.mirrorX = true; RR()
  local mx, my = T.project(1.5, 9.5, 0)
  T.down(ev(mx, my)); T.up(ev(mx, my)); log("after mirrored attach (+2)", cnt())
  -- erase drag
  st.mirrorX = false; st.tool = "erase"; RR()
  local rx, ry = T.project(6.5, 6.5, 2)
  T.down(ev(rx, ry)); T.up(ev(rx, ry)); log("after erase (-1)", cnt())
  -- undo through Aseprite
  app.sprite = spr; app.command.Undo(); log("after undo (+1)", cnt())
  -- orbit + zoom
  T.down({x=100,y=100,button=MouseButton.RIGHT}); T.move({x=160,y=120}); T.up({x=160,y=120})
  T.wheel({deltaY=-1}); log("cam", st.yaw, st.pitch, st.zoom)
  -- layers
  local names = {} for _, s in ipairs(VM.sliceLayers(spr)) do names[#names+1]=s.layer.name end
  log("slices", table.concat(names, " "))
  st.zoom = 12; st.yaw=30; st.pitch=30; st.panX=0; st.panY=0
  RR():saveAs("/tmp/vxt/editor_view.png"); log("canvas", st.lastW, st.lastH)
  spr:saveAs("/tmp/vxt/editor_model.aseprite")
  log("done")
end)
if not ok then log("ERROR", err) end
out:close()
