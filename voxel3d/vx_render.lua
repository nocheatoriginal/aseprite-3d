-- Voxel -> pixel-art renderer for Voxel 3D.
--
-- Orthographic projection of every exposed voxel face, rasterised with
-- pixel-centre sampling and a depth buffer, then pixel-art post passes:
-- flat face lighting with hue-shifted ramps, per-face ambient occlusion,
-- inner depth-edge lines, a silhouette outline and optional palette snap.
local C = VX.color

local R = {}
local floor, ceil, max, min, sqrt, rad, cos, sin, abs =
  math.floor, math.ceil, math.max, math.min, math.sqrt, math.rad, math.cos, math.sin, math.abs

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b)
  return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
local function norm(a)
  local l = sqrt(dot(a, a))
  if l == 0 then return { 0, 0, 1 } end
  return { a[1] / l, a[2] / l, a[3] / l }
end
local function round(v) return floor(v + 0.5) end

R.VIEWS = { "iso", "rpg", "free", "front", "back", "left", "right", "top" }

-- Build a projection: screen = (rowX . p, rowY . p) (+ offsets added later),
-- depth = view . p (bigger = closer to the camera).
--   cfg.view, cfg.yaw (deg), cfg.pitch (deg), cfg.scale (px)
function R.projection(cfg, yawOverride)
  local view = cfg.view or "iso"
  local yaw = yawOverride or cfg.yaw or 0
  local s = max(0.25, cfg.scale or 2)
  local pitch = cfg.pitch or 30
  local rowX, rowY, theta, phi

  if view == "front" then view, yaw, pitch = "free", yaw + 0, 0
  elseif view == "right" then view, yaw, pitch = "free", yaw + 90, 0
  elseif view == "back" then view, yaw, pitch = "free", yaw + 180, 0
  elseif view == "left" then view, yaw, pitch = "free", yaw + 270, 0
  elseif view == "top" then view, pitch = "free", 90 end

  if view == "iso" then
    local k = round(yaw / 90) % 4
    theta = 45 + 90 * k
    phi = 30
    local t = rad(theta)
    local rx, ry = round(cos(t) * sqrt(2)), round(-sin(t) * sqrt(2))
    local fx, fy = round(sin(t) * sqrt(2)), round(cos(t) * sqrt(2))
    rowX = { s * rx, s * ry, 0 }
    rowY = { s / 2 * fx, s / 2 * fy, -s }
  elseif view == "rpg" then
    local k = round(yaw / 90) % 4
    theta = 90 * k
    phi = 40
    local t = rad(theta)
    local rx, ry = round(cos(t)), round(-sin(t))
    local fx, fy = round(sin(t)), round(cos(t))
    rowX = { s * rx, s * ry, 0 }
    rowY = { s / 2 * fx, s / 2 * fy, -s }
  else
    theta, phi = yaw, max(-89.9, min(90, pitch))
    local t, p = rad(theta), rad(phi)
    local Rv = { cos(t), -sin(t), 0 }
    local U = { -sin(t) * sin(p), -cos(t) * sin(p), cos(p) }
    rowX = { s * Rv[1], s * Rv[2], 0 }
    rowY = { -s * U[1], -s * U[2], -s * U[3] }
    -- snap tiny float noise so axis views stay crisp
    for i = 1, 3 do
      if abs(rowX[i]) < 1e-9 then rowX[i] = 0 end
      if abs(rowY[i]) < 1e-9 then rowY[i] = 0 end
    end
  end

  local t, p = rad(theta), rad(phi)
  local expected = { sin(t) * cos(p), cos(t) * cos(p), sin(p) }
  local v = norm(cross(rowX, rowY))
  if dot(v, expected) < 0 then v = { -v[1], -v[2], -v[3] } end

  return {
    rowX = rowX, rowY = rowY, view = v,
    theta = theta, phi = phi,
    right = { cos(t), -sin(t), 0 },     -- horizontal camera right
    toward = { sin(t), cos(t), 0 },     -- horizontal toward-camera
  }
end

function R.project(P, x, y, z)
  local a, b = P.rowX, P.rowY
  return a[1] * x + a[2] * y + a[3] * z, b[1] * x + b[2] * y + b[3] * z
end

-- Face table: normal, origin offset, in-plane edges.
R.FACES = {
  { n = { 1, 0, 0 },  o = { 1, 0, 0 }, e1 = { 0, 1, 0 }, e2 = { 0, 0, 1 } },
  { n = { -1, 0, 0 }, o = { 0, 0, 0 }, e1 = { 0, 1, 0 }, e2 = { 0, 0, 1 } },
  { n = { 0, 1, 0 },  o = { 0, 1, 0 }, e1 = { 1, 0, 0 }, e2 = { 0, 0, 1 } },
  { n = { 0, -1, 0 }, o = { 0, 0, 0 }, e1 = { 1, 0, 0 }, e2 = { 0, 0, 1 } },
  { n = { 0, 0, 1 },  o = { 0, 0, 1 }, e1 = { 1, 0, 0 }, e2 = { 0, 1, 0 } },
  { n = { 0, 0, -1 }, o = { 0, 0, 0 }, e1 = { 1, 0, 0 }, e2 = { 0, 1, 0 } },
}

function R.lightVector(P, light)
  local lr, lf, lu = -0.5, 0.35, 0.8
  if light == "tr" then lr = 0.5
  elseif light == "top" then lr, lf, lu = -0.1, 0.2, 1
  elseif light == "front" then lr, lf, lu = -0.25, 1, 0.5 end
  local r, f = P.right, P.toward
  return norm({ lr * r[1] + lf * f[1], lr * r[2] + lf * f[2] + 0, lu })
end

-- Brightness of a face orientation (1 = base colour).
function R.faceLight(n, L)
  local d = max(0, dot(n, L))
  return 0.74 + 0.34 * d
end

-- Number of occupied neighbours around the cell in front of a face,
-- weighted (edges 1, corners 0.5).
local function occlusion(m, x, y, z, n, f)
  local qx, qy, qz = x + n[1], y + n[2], z + n[3]
  local a, b = f.e1, f.e2
  local occ = 0
  for i = -1, 1 do
    for j = -1, 1 do
      if i ~= 0 or j ~= 0 then
        if m:get(qx + a[1] * i + b[1] * j, qy + a[2] * i + b[2] * j, qz + a[3] * i + b[3] * j) then
          occ = occ + ((i == 0 or j == 0) and 1 or 0.5)
        end
      end
    end
  end
  return occ
end

-- Screen bounds of the model grid under projection P, relative to the
-- projected grid centre.
local function gridBounds(P, w, d, h)
  local cx, cy = R.project(P, w / 2, d / 2, h / 2)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, px in ipairs({ 0, w }) do for _, py in ipairs({ 0, d }) do for _, pz in ipairs({ 0, h }) do
    local sx, sy = R.project(P, px, py, pz)
    sx, sy = sx - cx, sy - cy
    x0, y0, x1, y1 = min(x0, sx), min(y0, sy), max(x1, sx), max(y1, sy)
  end end end
  return x0, y0, x1, y1
end

-- Shared canvas for a set of projections (turntables stay steady).
function R.layout(projs, w, d, h, margin)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, P in ipairs(projs) do
    local a, b, c, e = gridBounds(P, w, d, h)
    x0, y0, x1, y1 = min(x0, a), min(y0, b), max(x1, c), max(y1, e)
  end
  -- symmetric around the centre so every frame shares one pivot
  local hx = max(-x0, x1)
  local hy = max(-y0, y1)
  local W = 2 * ceil(hx) + 2 * margin
  local H = 2 * ceil(hy) + 2 * margin
  return { w = max(1, W), h = max(1, H), cx = W / 2, cy = H / 2 }
end

local function cfg_scale_threshold(opts)
  local sc = opts.scale or 2
  if sc < 6 then return nil end
  return 1 / sc
end

local EPSX, EPSY = 0.5 + 1.3e-3, 0.5 + 2.9e-3

-- Rasterise model with projection P into a w x h buffer whose centre (cx,cy)
-- is where the grid centre lands. Returns buffer {w,h,color,depth,base}.
function R.rasterize(m, P, lay, opts)
  local W, H = lay.w, lay.h
  local gcx, gcy = R.project(P, m.w / 2, m.d / 2, m.h / 2)
  -- integer offset keeps lattice-aligned projections crisp
  local ox = round(lay.cx - gcx)
  local oy = round(lay.cy - gcy)
  local view = P.view
  local L = R.lightVector(P, opts.light)
  local hue = opts.hue ~= "off"
  local useAO = opts.ao ~= "off"

  local color, depth = {}, {}
  local pick = opts.pick and {} or nil
  local gridT = opts.faceGrid and (cfg_scale_threshold(opts)) or nil
  local NEG = -math.huge

  -- per-orientation constants
  local faces = {}
  for i, f in ipairs(R.FACES) do
    if dot(f.n, view) > 1e-6 then
      local s1x, s1y = R.project(P, f.e1[1], f.e1[2], f.e1[3])
      local s2x, s2y = R.project(P, f.e2[1], f.e2[2], f.e2[3])
      local det = s1x * s2y - s1y * s2x
      if abs(det) > 1e-9 then
        faces[#faces + 1] = {
          f = f, idx = i, s1x = s1x, s1y = s1y, s2x = s2x, s2y = s2y, inv = 1 / det,
          d1 = dot(view, f.e1), d2 = dot(view, f.e2),
          minx = min(0, s1x, s2x, s1x + s2x), maxx = max(0, s1x, s2x, s1x + s2x),
          miny = min(0, s1y, s2y, s1y + s2y), maxy = max(0, s1y, s2y, s1y + s2y),
          light = R.faceLight(f.n, L),
        }
      end
    end
  end

  local rX, rY = P.rowX, P.rowY
  local v1, v2, v3 = view[1], view[2], view[3]
  local data, w, dd = m.data, m.w, m.d
  local get = m.get

  for k, c in pairs(data) do
    local x = k % w
    local r = (k - x) // w
    local y = r % dd
    local z = (r - y) // dd
    for fi = 1, #faces do
      local F = faces[fi]
      local f = F.f
      local n = f.n
      if not get(m, x + n[1], y + n[2], z + n[3]) then
        local px, py, pz = x + f.o[1], y + f.o[2], z + f.o[3]
        local sx = rX[1] * px + rX[2] * py + rX[3] * pz + ox
        local sy = rY[1] * px + rY[2] * py + rY[3] * pz + oy
        local d0 = v1 * px + v2 * py + v3 * pz
        local k2 = F.light
        if useAO then
          local occ = occlusion(m, x, y, z, n, f)
          if occ >= 4 then k2 = k2 * 0.86 elseif occ >= 2.5 then k2 = k2 * 0.93 end
        end
        k2 = floor(k2 * 20 + 0.5) / 20
        local col = C.shade(c, k2, hue)
        local colGrid = gridT and C.shade(c, k2 * 0.88, hue)
        local pickId = pick and (k * 8 + F.idx)
        local bx0 = max(0, floor(sx + F.minx))
        local bx1 = min(W - 1, ceil(sx + F.maxx))
        local by0 = max(0, floor(sy + F.miny))
        local by1 = min(H - 1, ceil(sy + F.maxy))
        local s1x, s1y, s2x, s2y, inv, d1, d2 = F.s1x, F.s1y, F.s2x, F.s2y, F.inv, F.d1, F.d2
        for yy = by0, by1 do
          local cy = yy + EPSY - sy
          local row = yy * W
          for xx = bx0, bx1 do
            local cx = xx + EPSX - sx
            local u = (cx * s2y - cy * s2x) * inv
            if u >= 0 and u < 1 then
              local vv = (s1x * cy - s1y * cx) * inv
              if vv >= 0 and vv < 1 then
                local dep = d0 + u * d1 + vv * d2
                local idx = row + xx
                if dep > (depth[idx] or NEG) then
                  depth[idx] = dep
                  if gridT and (u < gridT or vv < gridT) then color[idx] = colGrid
                  else color[idx] = col end
                  if pick then pick[idx] = pickId end
                end
              end
            end
          end
        end
      end
    end
  end
  return { w = W, h = H, color = color, depth = depth, pick = pick, ox = ox, oy = oy }
end

local OUTLINE_DARK = C.pack(0x1b, 0x18, 0x28)
local OUTLINE_BLACK = C.pack(0, 0, 0)

function R.postprocess(buf, opts, paletteList)
  local W, H = buf.w, buf.h
  local color, depth = buf.color, buf.depth
  local hue = opts.hue ~= "off"

  if opts.edges ~= "off" then
    local thr = 1.6
    local dark = {}
    for idx, dep in pairs(depth) do
      local x = idx % W
      local y = idx // W
      local function closer(j)
        local d2 = depth[j]
        return d2 and d2 - dep > thr
      end
      if (x > 0 and closer(idx - 1)) or (x < W - 1 and closer(idx + 1))
        or (y > 0 and closer(idx - W)) or (y < H - 1 and closer(idx + W)) then
        dark[#dark + 1] = idx
      end
    end
    for _, idx in ipairs(dark) do color[idx] = C.shade(color[idx], 0.7, hue) end
  end

  local mode = opts.outline or "dark"
  if mode ~= "none" and mode ~= "off" then
    local fixed
    if mode == "dark" then fixed = OUTLINE_DARK
    elseif mode == "black" then fixed = OUTLINE_BLACK
    elseif mode ~= "selective" then fixed = C.fromHex(mode) or OUTLINE_DARK end
    local add = {}
    for y = 0, H - 1 do
      for x = 0, W - 1 do
        local idx = y * W + x
        if not color[idx] then
          local nb = (x > 0 and color[idx - 1]) or (x < W - 1 and color[idx + 1])
            or (y > 0 and color[idx - W]) or (y < H - 1 and color[idx + W])
          if nb then add[idx] = fixed or C.shade(nb, 0.35, hue) end
        end
      end
    end
    for idx, c in pairs(add) do color[idx] = c end
  end

  if paletteList and #paletteList > 0 then
    local cache = {}
    for idx, c in pairs(color) do
      local hit = cache[c]
      if not hit then hit = C.nearest(c, paletteList); cache[c] = hit end
      color[idx] = hit
    end
  end

  if opts.bg and opts.bg ~= "none" then
    local bg = C.fromHex(opts.bg)
    if bg then
      for idx = 0, W * H - 1 do if not color[idx] then color[idx] = bg end end
    end
  end
  return buf
end

function R.toImage(buf)
  local W, H = buf.w, buf.h
  local img = Image(W, H, ColorMode.RGB)
  local color = buf.color
  local ok = pcall(function()
    local parts, pack = {}, string.pack
    local zero = pack("<I4", 0)
    for idx = 0, W * H - 1 do
      local c = color[idx]
      parts[idx + 1] = c and pack("<I4", c) or zero
    end
    img.bytes = table.concat(parts)
  end)
  if not ok then
    for idx, c in pairs(color) do img:drawPixel(idx % W, idx // W, c) end
  end
  return img
end

function R.paletteList(sprite)
  local list = {}
  local pal = sprite.palettes[1]
  for i = 0, #pal - 1 do
    local c = pal:getColor(i)
    if c.alpha > 0 then list[#list + 1] = C.pack(c.red, c.green, c.blue, 255) end
  end
  return list
end

-- One image of a model.
function R.renderModel(m, cfg, yaw, lay, paletteList)
  local P = R.projection(cfg, yaw)
  local margin = (cfg.outline == "none" or cfg.outline == "off") and 0 or 1
  lay = lay or R.layout({ P }, m.w, m.d, m.h, margin)
  local buf = R.rasterize(m, P, lay, cfg)
  R.postprocess(buf, cfg, paletteList)
  return R.toImage(buf), lay
end

R.DIR_NAMES = {
  [4] = { "front", "right", "back", "left" },
  [8] = { "front", "front-right", "right", "back-right", "back", "back-left", "left", "front-left" },
}

-- Work out the list of camera yaws (and tag names) for a render job.
function R.jobViews(cfg)
  local views = {}
  local n, tagged = 0, false
  if (cfg.dirs or 0) == 4 or (cfg.dirs or 0) == 8 then n, tagged = cfg.dirs, true
  elseif (cfg.turntable or 0) > 0 then n = floor(cfg.turntable) end
  local c = {}
  for k, v in pairs(cfg) do c[k] = v end
  if n > 0 then
    local step = 360 / n
    -- iso/rpg can only rotate in 90 degree steps; switch to a free camera
    if (c.view == "iso" or c.view == "rpg") and (step % 90 ~= 0) then
      local pitch = c.view == "iso" and 30 or 40
      if c.view == "iso" then c.yaw = (c.yaw or 0) + 45; c.scale = (c.scale or 2) * sqrt(2) end
      c.view, c.pitch = "free", pitch
    end
    for i = 0, n - 1 do
      views[#views + 1] = { yaw = (c.yaw or 0) + i * step, name = tagged and R.DIR_NAMES[n][i + 1] or nil }
    end
  else
    views[1] = { yaw = c.yaw or 0 }
  end
  return views, c
end

-- Render a voxel sprite into `target` (a sprite or nil to create one).
-- Returns the render sprite.
function R.renderSprite(src, cfg, target, opts)
  opts = opts or {}
  local VM = VX.model
  local views, c = R.jobViews(cfg)
  local nsrc = #src.frames
  local models = {}
  local w, d, h = src.width, src.height, 1
  for f = 1, nsrc do
    models[f] = VM.load(src, f)
    h = max(h, models[f].h)
  end
  for f = 1, nsrc do models[f].h = h end
  local projs = {}
  for i, v in ipairs(views) do projs[i] = R.projection(c, v.yaw) end
  local margin = (c.outline == "none" or c.outline == "off") and 0 or 1
  local lay = R.layout(projs, w, d, h, margin)
  local pal = (c.palette == "on") and R.paletteList(src) or nil

  -- frame list: for each view, every source frame (turntable of a static
  -- model = one frame per view; animated model + dirs = blocks per view)
  local jobs = {}
  local spin = (c.turntable or 0) > 0 and not ((c.dirs or 0) == 4 or (c.dirs or 0) == 8)
  if spin then
    for i, v in ipairs(views) do
      local f = ((i - 1) % nsrc) + 1
      jobs[#jobs + 1] = { view = v, frame = f, proj = projs[i], dur = opts.spinDuration or 100 }
    end
  else
    for i, v in ipairs(views) do
      for f = 1, nsrc do
        jobs[#jobs + 1] = { view = v, frame = f, proj = projs[i], dur = src.frames[f].duration * 1000 }
      end
    end
  end

  local images = {}
  for i, job in ipairs(jobs) do
    local buf = R.rasterize(models[job.frame], job.proj, lay, c)
    R.postprocess(buf, c, pal)
    images[i] = R.toImage(buf)
  end

  local spr = target
  if not spr then
    spr = Sprite(lay.w, lay.h, ColorMode.RGB)
  elseif spr.width ~= lay.w or spr.height ~= lay.h then
    spr:crop(0, 0, lay.w, lay.h)
  end
  if pal then spr:setPalette(src.palettes[1]) end

  local layer = spr.layers[1]
  for i = #spr.layers, 2, -1 do spr:deleteLayer(spr.layers[i]) end
  if layer.isGroup then
    local nl = spr:newLayer(); spr:deleteLayer(layer); layer = nl
  end
  layer.name = "render"
  while #spr.frames < #jobs do spr:newEmptyFrame() end
  while #spr.frames > #jobs do spr:deleteFrame(spr.frames[#spr.frames]) end
  for i, job in ipairs(jobs) do
    spr:newCel(layer, i, images[i], Point(0, 0))
    spr.frames[i].duration = job.dur / 1000
  end
  for i = #spr.tags, 1, -1 do spr:deleteTag(spr.tags[i]) end
  local firstOf = {}
  for i, job in ipairs(jobs) do
    local nm = job.view.name
    if nm then
      if not firstOf[nm] then firstOf[nm] = { i, i } else firstOf[nm][2] = i end
    end
  end
  for _, v in ipairs(views) do
    local range = v.name and firstOf[v.name]
    if range then
      local tag = spr:newTag(range[1], range[2])
      tag.name = v.name
    end
  end
  return spr
end

return R
