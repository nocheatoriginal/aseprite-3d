-- Software rasteriser for Poly 3D: textured, z-buffered, near-clipped
-- polygons with pixel-art lighting, rendered at a low resolution on purpose.
local V, MS = P3.math, P3.mesh
local R = {}
local floor, ceil, max, min, abs, sqrt, tan, rad, cos, sin =
  math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt, math.tan, math.rad, math.cos, math.sin

--------------------------------------------------------------------------------
-- Colour packing (Aseprite RGBA layout)
--------------------------------------------------------------------------------
local function pack(r, g, b, a) return (r & 255) | ((g & 255) << 8) | ((b & 255) << 16) | (((a or 255) & 255) << 24) end
R.pack = pack
local function rgb2hsl(r, g, b)
  r, g, b = r / 255, g / 255, b / 255
  local mx, mn = max(r, g, b), min(r, g, b)
  local l = (mx + mn) / 2
  if mx == mn then return 0, 0, l end
  local d = mx - mn
  local s = l > 0.5 and d / (2 - mx - mn) or d / (mx + mn)
  local h
  if mx == r then h = (g - b) / d + (g < b and 6 or 0)
  elseif mx == g then h = (b - r) / d + 2
  else h = (r - g) / d + 4 end
  return h * 60, s, l
end
local function hue2rgb(p, q, t)
  if t < 0 then t = t + 1 end
  if t > 1 then t = t - 1 end
  if t < 1 / 6 then return p + (q - p) * 6 * t end
  if t < 1 / 2 then return q end
  if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
  return p
end
local function hsl2rgb(h, s, l)
  h = (h % 360) / 360
  if s <= 0 then local v = floor(l * 255 + 0.5); return v, v, v end
  local q = l < 0.5 and l * (1 + s) or l + s - l * s
  local p = 2 * l - q
  return floor(hue2rgb(p, q, h + 1 / 3) * 255 + 0.5), floor(hue2rgb(p, q, h) * 255 + 0.5), floor(hue2rgb(p, q, h - 1 / 3) * 255 + 0.5)
end
local function rotateHue(h, target, deg)
  local diff = ((target - h + 540) % 360) - 180
  if abs(diff) < deg then return target end
  return h + (diff > 0 and deg or -deg)
end

-- Pixel-art shading: shadows get darker, a bit more saturated and drift
-- towards blue-violet; lights drift towards warm yellow.
local function shadeColor(c, k)
  local r, g, b, a = c & 255, (c >> 8) & 255, (c >> 16) & 255, (c >> 24) & 255
  local h, s, l = rgb2hsl(r, g, b)
  if k < 1 then
    local t = 1 - k
    l = l * (1 - t * 0.85)
    if s > 0.05 then h = rotateHue(h, 245, t * 30); s = min(1, s * (1 + t * 0.25)) end
  elseif k > 1 then
    local t = k - 1
    l = l + (1 - l) * t * 0.9
    if s > 0.05 then h = rotateHue(h, 55, t * 40) end
  end
  r, g, b = hsl2rgb(h, s, max(0, min(1, l)))
  return pack(r, g, b, a)
end
R.shadeColor = shadeColor


local function mix(c1, c2, t)
  local r1, g1, b1 = c1 & 255, (c1 >> 8) & 255, (c1 >> 16) & 255
  local r2, g2, b2 = c2 & 255, (c2 >> 8) & 255, (c2 >> 16) & 255
  return pack(floor(r1 + (r2 - r1) * t), floor(g1 + (g2 - g1) * t), floor(b1 + (b2 - b1) * t), 255)
end
R.mix = mix

--------------------------------------------------------------------------------
-- Texture: flatten the sprite (visible layers whose name does not start
-- with '@') into a lookup table.
--------------------------------------------------------------------------------
function R.textureFromSprite(spr, frame)
  frame = frame or 1
  local img = Image(spr.width, spr.height, ColorMode.RGB)
  local function walk(layers, parentVisible)
    for _, l in ipairs(layers) do
      local vis = parentVisible and l.isVisible and l.name:sub(1, 1) ~= "@"
      if l.isGroup then walk(l.layers, vis)
      elseif vis and not l.isReference then
        local cel = l:cel(frame)
        if cel then
          local op = floor((cel.opacity or 255) * (l.opacity or 255) / 255)
          img:drawImage(cel.image, cel.position, op, l.blendMode)
        end
      end
    end
  end
  local ok = spr.colorMode == ColorMode.RGB and pcall(walk, spr.layers, true)
  if not ok then
    -- indexed / grayscale sprites: let Aseprite convert (all visible layers)
    img = Image(spr.width, spr.height, ColorMode.RGB)
    img:drawSprite(spr, frame)
  end
  return R.textureFromImage(img)
end

function R.textureFromImage(img)
  local W, H = img.width, img.height
  local data = {}
  local ok = pcall(function()
    local bytes = img.bytes
    local unpack = string.unpack
    local i = 0
    for pos = 1, #bytes, 4 do
      data[i] = unpack("<I4", bytes, pos)
      i = i + 1
    end
  end)
  if not ok then
    for it in img:pixels() do data[it.y * W + it.x] = it() end
  end
  R.dilate(data, W, H, 2)
  return { w = W, h = H, data = data, image = img }
end

-- Bleed opaque texels into transparent neighbours (UV seams / island
-- borders), `iterations` pixels wide. Larger transparent areas stay
-- transparent, so alpha cut-outs still work.
function R.dilate(data, W, H, iterations)
  for _ = 1, iterations or 1 do
    local add = {}
    for y = 0, H - 1 do
      local row = y * W
      for x = 0, W - 1 do
        local i = row + x
        local c = data[i]
        if not c or ((c >> 24) & 255) < 128 then
          local n
          local function try(j)
            local d = data[j]
            if d and ((d >> 24) & 255) >= 128 then n = d end
          end
          if x > 0 then try(i - 1) end
          if not n and x < W - 1 then try(i + 1) end
          if not n and y > 0 then try(i - W) end
          if not n and y < H - 1 then try(i + W) end
          if n then add[i] = n end
        end
      end
    end
    for i, c in pairs(add) do data[i] = c end
  end
  return data
end

-- Image of the (dilated) texture data.
function R.dataToImage(tex)
  local img = Image(tex.w, tex.h, ColorMode.RGB)
  local parts, spack = {}, string.pack
  for i = 0, tex.w * tex.h - 1 do parts[i + 1] = spack("<I4", tex.data[i] or 0) end
  img.bytes = table.concat(parts)
  return img
end

--------------------------------------------------------------------------------
-- Camera
--------------------------------------------------------------------------------
-- cam = { target={x,y,z}, yaw (deg), pitch (deg), dist, fov (deg), ortho (bool), orthoSize }
function R.setupCamera(cam, W, H)
  local yaw, pitch = rad(cam.yaw or 30), rad(cam.pitch or 25)
  local t = cam.target or { 0, 0.5, 0 }
  local dist = cam.dist or 4
  local dir = { cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw) } -- from target to camera
  local eye = { t[1] + dir[1] * dist, t[2] + dir[2] * dist, t[3] + dir[3] * dist }
  local fwd = { -dir[1], -dir[2], -dir[3] }
  local right = V.norm(V.cross(fwd, { 0, 1, 0 }))
  if V.len(V.cross(fwd, { 0, 1, 0 })) < 1e-6 then right = { cos(yaw), 0, -sin(yaw) } end
  local up = V.cross(right, fwd)
  local C = {
    eye = eye, fwd = fwd, right = right, up = up, W = W, H = H, ortho = cam.ortho,
    near = 0.02,
  }
  if cam.ortho then
    C.scale = H / (cam.orthoSize or dist * 0.8) / 2 -- pixels per unit
  else
    C.focal = (H / 2) / tan(rad(cam.fov or 40) / 2)
  end
  -- view-space transform
  function C.view(p)
    local d = { p[1] - eye[1], p[2] - eye[2], p[3] - eye[3] }
    return d[1] * right[1] + d[2] * right[2] + d[3] * right[3],
      d[1] * up[1] + d[2] * up[2] + d[3] * up[3],
      d[1] * fwd[1] + d[2] * fwd[2] + d[3] * fwd[3]
  end
  function C.toScreen(x, y, z)
    if C.ortho then return W / 2 + x * C.scale, H / 2 - y * C.scale end
    return W / 2 + x * C.focal / z, H / 2 - y * C.focal / z
  end
  function C.project(p)
    local x, y, z = C.view(p)
    if not C.ortho and z < C.near then return nil end
    local sx, sy = C.toScreen(x, y, z)
    return sx, sy, z
  end
  -- ray through screen point (buffer pixel coords, continuous)
  function C.ray(sx, sy)
    if C.ortho then
      local x, y = (sx - W / 2) / C.scale, (H / 2 - sy) / C.scale
      local o = V.add(V.add(eye, V.mul(right, x)), V.mul(up, y))
      o = V.sub(o, V.mul(fwd, 50))
      return o, fwd
    end
    local x, y = (sx - W / 2) / C.focal, (H / 2 - sy) / C.focal
    local d = V.norm(V.add(V.add(fwd, V.mul(right, x)), V.mul(up, y)))
    return eye, d
  end
  return C
end

--------------------------------------------------------------------------------
-- Rasteriser
--------------------------------------------------------------------------------
local NEAR = 0.02

-- Clip a polygon (list of {x,y,z,u,v}) against z >= near.
local function clipNear(poly, near)
  local out = {}
  local n = #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    local ain, bin = a[3] >= near, b[3] >= near
    if ain then out[#out + 1] = a end
    if ain ~= bin then
      local t = (near - a[3]) / (b[3] - a[3])
      out[#out + 1] = {
        a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, near,
        a[4] + (b[4] - a[4]) * t, a[5] + (b[5] - a[5]) * t,
      }
    end
  end
  return out
end

local EPS_X, EPS_Y = 0.5 + 1.1e-4, 0.5 + 2.3e-4

-- Draw one screen triangle. p = { sx, sy, iz (1/z or -z for ortho), u*iz, v*iz }
local function rasterTri(buf, a, b, c, shade, tex, flat, pickId, tint, affine)
  local W, H = buf.w, buf.h
  local x0 = max(0, floor(min(a[1], b[1], c[1])))
  local x1 = min(W - 1, ceil(max(a[1], b[1], c[1])))
  local y0 = max(0, floor(min(a[2], b[2], c[2])))
  local y1 = min(H - 1, ceil(max(a[2], b[2], c[2])))
  if x0 > x1 or y0 > y1 then return end
  local area = (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1])
  if abs(area) < 1e-9 then return end
  local inv = 1 / area
  local color, depth, pick = buf.color, buf.depth, buf.pick
  local texel, shadeBuf = buf.texel, buf.shade
  local tw, th, tdata = 0, 0, nil
  if tex then tw, th, tdata = tex.w, tex.h, tex.data end
  local shadeCache = {}
  local ax, ay, bx, by, cx, cy = a[1], a[2], b[1], b[2], c[1], c[2]
  local az, au, av, bz, bu, bv, cz, cu, cv = a[3], a[4], a[5], b[3], b[4], b[5], c[3], c[4], c[5]
  for y = y0, y1 do
    local py = y + EPS_Y
    local row = y * W
    for x = x0, x1 do
      local px = x + EPS_X
      local w0 = ((bx - px) * (cy - py) - (by - py) * (cx - px)) * inv
      local w1 = ((cx - px) * (ay - py) - (cy - py) * (ax - px)) * inv
      local w2 = 1 - w0 - w1
      if w0 >= 0 and w1 >= 0 and w2 >= 0 then
        local iz = w0 * az + w1 * bz + w2 * cz
        local idx = row + x
        local d = depth[idx]
        if not d or iz > d then
          local col, tix
          if tdata then
            local u = w0 * au + w1 * bu + w2 * cu
            local v = w0 * av + w1 * bv + w2 * cv
            if not affine then local z = 1 / iz; u, v = u * z, v * z end
            local tx, ty = floor(u), floor(v)
            if tx < 0 then tx = 0 elseif tx >= tw then tx = tw - 1 end
            if ty < 0 then ty = 0 elseif ty >= th then ty = th - 1 end
            tix = ty * tw + tx
            col = tdata[tix] or 0
            if ((col >> 24) & 255) < 128 then col = nil end
          else
            col = flat
          end
          if col then
            local sc = shadeCache[col]
            if not sc then
              sc = shade == 1 and (col | 0xff000000) or shadeColor(col | 0xff000000, shade)
              if tint then sc = mix(sc, tint, 0.35) end
              shadeCache[col] = sc
            end
            depth[idx] = iz
            color[idx] = sc
            if pick then pick[idx] = pickId end
            if texel then texel[idx] = tix; shadeBuf[idx] = shade end
          end
        end
      end
    end
  end
end

-- Draw a world-space polygon. pts: list of {x,y,z}; uvs: list of {u,v} or nil
function R.drawPolygon(buf, C, pts, uvs, opts)
  local poly = {}
  for i, p in ipairs(pts) do
    local x, y, z = C.view(p)
    local t = uvs and uvs[i] or { 0, 0 }
    poly[i] = { x, y, z, t[1], t[2] }
  end
  if not C.ortho then
    poly = clipNear(poly, NEAR)
    if #poly < 3 then return end
  end
  local sp = {}
  for i, q in ipairs(poly) do
    local sx, sy = C.toScreen(q[1], q[2], q[3])
    local iz
    if C.ortho then iz = 1000 - q[3] else iz = 1 / q[3] end
    if C.ortho then sp[i] = { sx, sy, iz, q[4], q[5] }   -- affine is exact in ortho
    else sp[i] = { sx, sy, iz, q[4] * iz, q[5] * iz } end
  end
  local tex = uvs and opts.tex or nil
  for i = 2, #sp - 1 do
    rasterTri(buf, sp[1], sp[i], sp[i + 1], opts.shade or 1, tex, opts.flat, opts.pick, opts.tint, C.ortho)
  end
end

function R.newBuffer(W, H, withPick, withTexel)
  return { w = W, h = H, color = {}, depth = {}, pick = withPick and {} or nil,
    texel = withTexel and {} or nil, shade = withTexel and {} or nil }
end

-- Lighting is camera-relative (upper left, from the viewer's side), so every
-- view direction of a sprite set is lit the same way.
function R.lightFor(C)
  local r, u, f = C.right, C.up, C.fwd
  return V.norm({ -0.5 * r[1] + 0.8 * u[1] - 0.45 * f[1], -0.5 * r[2] + 0.8 * u[2] - 0.45 * f[2], -0.5 * r[3] + 0.8 * u[3] - 0.45 * f[3] })
end

function R.faceShade(n, opts, L)
  if opts and opts.unlit then return 1 end
  local d = V.dot(n, L or V.norm({ -0.45, 0.85, 0.55 }))
  local k = 0.7 + 0.4 * max(0, d)
  -- quantise into a few pixel-art steps
  return floor(k * 10 + 0.5) / 10
end

local NO_UV = pack(190, 190, 200, 255)

-- Render the scene. opts: tex, selection (obj -> faceSet), activeObj,
-- unlit, cull (bool), ground (bool), pick (bool), objectTint (obj->color)
function R.renderScene(scene, C, W, H, opts)
  opts = opts or {}
  local buf = R.newBuffer(W, H, opts.pick, opts.texels)
  if opts.ground ~= false then
    local G1, G2 = pack(176, 178, 188), pack(140, 142, 154)
    if opts.groundColors then G1, G2 = opts.groundColors[1], opts.groundColors[2] end
    local n = opts.groundSize or 6
    for i = -n, n - 1 do
      for j = -n, n - 1 do
        local col = ((i + j) % 2 == 0) and G1 or G2
        R.drawPolygon(buf, C, { { i, 0, j + 1 }, { i + 1, 0, j + 1 }, { i + 1, 0, j }, { i, 0, j } }, nil,
          { flat = col, shade = 1, pick = 0 })
      end
    end
    -- ground must never hide geometry lying exactly on it
    for k, d in pairs(buf.depth) do buf.depth[k] = d - (C.ortho and 0.002 or d * 0.002) end
  end
  local L = opts.light or R.lightFor(C)
  for oi, o in ipairs(scene.objects) do
    if not o.hidden then
      local wv = MS.worldVerts(o)
      local sel = opts.selection and opts.selection[o]
      local otint = opts.objectTint and opts.objectTint[o]
      for fi, f in ipairs(o.faces) do
        local pts = MS.facePoints(o, f, wv)
        local n = V.polyNormal(pts)
        local facing
        if C.ortho then facing = V.dot(n, C.fwd) < 0
        else facing = V.dot(n, V.sub(C.eye, pts[1])) > 0 end
        if facing or not opts.cull then
          local shade = o.unlit and 1 or R.faceShade(n, opts, L)
          if not facing and not o.unlit then shade = shade * 0.6 end
          local tint = (sel and sel[fi]) and pack(255, 150, 40) or otint
          R.drawPolygon(buf, C, pts, f.uv, {
            tex = opts.tex, flat = NO_UV, shade = shade,
            pick = oi * 65536 + fi, tint = tint,
          })
        end
      end
    end
  end
  return buf
end

--------------------------------------------------------------------------------
-- Pixel-art post passes and conversion
--------------------------------------------------------------------------------
function R.outline(buf, color, onlyObjects)
  local W, H = buf.w, buf.h
  local c, pick = buf.color, buf.pick
  local add = {}
  local function solid(i)
    if not c[i] then return false end
    if onlyObjects and pick then return (pick[i] or 0) > 0 end
    return true
  end
  for y = 0, H - 1 do
    for x = 0, W - 1 do
      local i = y * W + x
      if not solid(i) then
        if (x > 0 and solid(i - 1)) or (x < W - 1 and solid(i + 1))
          or (y > 0 and solid(i - W)) or (y < H - 1 and solid(i + W)) then
          add[i] = color
        end
      end
    end
  end
  for i, col in pairs(add) do c[i] = col end
end

-- Dark contour where one object passes in front of another (needs pick):
-- the farther pixel next to a closer, different object gets darkened.
function R.innerLines(buf, amount, ortho)
  local W, H = buf.w, buf.h
  local c, d, pick = buf.color, buf.depth, buf.pick
  if not pick then return end
  local k = amount or 0.55
  local mark = {}
  for i, id in pairs(pick) do
    local oi = id // 65536
    if oi > 0 and c[i] then
      local x, y = i % W, i // W
      local di = d[i]
      local function test(j)
        local pj = pick[j]
        if pj and pj // 65536 ~= oi and pj // 65536 > 0 and d[j] and d[j] > (ortho and (di + 0.06) or (di * 1.02)) then return true end
        return false
      end
      if (x > 0 and test(i - 1)) or (x < W - 1 and test(i + 1)) or (y > 0 and test(i - W)) or (y < H - 1 and test(i + W)) then
        mark[#mark + 1] = i
      end
    end
  end
  for _, i in ipairs(mark) do c[i] = shadeColor(c[i], k) end
end

function R.toImage(buf, bg)
  local W, H = buf.w, buf.h
  local img = Image(W, H, ColorMode.RGB)
  local color = buf.color
  local ok = pcall(function()
    local parts, spack = {}, string.pack
    local zero = spack("<I4", bg or 0)
    for i = 0, W * H - 1 do
      local c = color[i]
      parts[i + 1] = c and spack("<I4", c) or zero
    end
    img.bytes = table.concat(parts)
  end)
  if not ok then
    for i, c in pairs(color) do img:drawPixel(i % W, i // W, c) end
  end
  return img
end

-- Pick the closest face under a world ray. Returns obj index, face index,
-- t, hit point, and texel (u,v) if the face is UV-mapped.
function R.raycast(scene, o, d, onlyObj)
  local best
  for oi, ob in ipairs(scene.objects) do
    if not ob.hidden and (not onlyObj or onlyObj == ob) then
      local wv = MS.worldVerts(ob)
      for fi, f in ipairs(ob.faces) do
        local n = #f.v
        for k = 2, n - 1 do
          local a, b, c = wv[f.v[1]], wv[f.v[k]], wv[f.v[k + 1]]
          local t, u, v = V.rayTri(o, d, a, b, c)
          if t and (not best or t < best.t) then
            local hit = { o[1] + d[1] * t, o[2] + d[2] * t, o[3] + d[3] * t }
            local tu, tv
            if f.uv then
              local A, B, Cc = f.uv[1], f.uv[k], f.uv[k + 1]
              local w0 = 1 - u - v
              tu = A[1] * w0 + B[1] * u + Cc[1] * v
              tv = A[2] * w0 + B[2] * u + Cc[2] * v
            end
            best = { oi = oi, obj = ob, fi = fi, t = t, hit = hit, u = tu, v = tv }
          end
        end
      end
    end
  end
  return best
end

return R
