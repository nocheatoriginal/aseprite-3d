-- Automatic pixel-perfect UV unwrap for Poly 3D.
--
-- Faces are grown into islands by unfolding neighbours across shared edges
-- (so a cylinder side becomes one strip), as long as the fold angle stays
-- below a limit and the island never overlaps itself. Island vertices are
-- scaled to `density` texels per world unit and snapped to whole texels, then
-- islands are packed into the sprite. UVs are stored in texels.
local V, MS = P3.math, P3.mesh
local U = {}
local floor, ceil, max, min, abs, sqrt, cos, rad = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt, math.cos, math.rad

-- 2D basis for a face normal: image u to the right, v downwards.
local function basis(n)
  if abs(n[2]) > 0.7 then
    -- floor/ceiling: x to the right, front (+z) at the bottom; flip for bottom faces
    if n[2] > 0 then return { 1, 0, 0 }, { 0, 0, 1 } end
    return { 1, 0, 0 }, { 0, 0, -1 }
  end
  local u = V.norm(V.cross({ 0, 1, 0 }, n))
  local v = V.norm(V.cross(n, u))      -- points up
  return u, { -v[1], -v[2], -v[3] }   -- image v points down
end
U.basis = basis

-- Point-in-polygon helpers for overlap tests (2D, texel cells).
local function rasterCells(poly, out, check)
  -- poly: list of {x,y}; marks cells whose centre lies inside
  local y0, y1 = math.huge, -math.huge
  for _, p in ipairs(poly) do y0 = min(y0, p[2]); y1 = max(y1, p[2]) end
  local n = #poly
  for cy = floor(y0), ceil(y1) do
    local yc = cy + 0.5
    local xs = {}
    for i = 1, n do
      local a, b = poly[i], poly[i % n + 1]
      if (a[2] <= yc and b[2] > yc) or (b[2] <= yc and a[2] > yc) then
        xs[#xs + 1] = a[1] + (yc - a[2]) / (b[2] - a[2]) * (b[1] - a[1])
      end
    end
    table.sort(xs)
    for i = 1, #xs - 1, 2 do
      for cx = ceil(xs[i] - 0.5), floor(xs[i + 1] - 0.5) do
        local key = cx .. "," .. cy
        if check then
          if out[key] then return false end
        else
          out[key] = true
        end
      end
    end
  end
  return true
end

-- Build islands for one object. Returns list of { faces = {fi=...}, pts = { [fi] = { {x,y},... } } }
local function buildIslands(o, wv, density, angleLimit, faceFilter)
  local E = MS.edges(o)
  local normals = {}
  for fi, f in ipairs(o.faces) do normals[fi] = V.polyNormal(MS.facePoints(o, f, wv)) end
  local assigned = {}
  local islands = {}
  local cosLimit = cos(rad(angleLimit))

  local order = {}
  for fi in ipairs(o.faces) do if not faceFilter or faceFilter[fi] then order[#order + 1] = fi end end
  -- seed with the largest faces first
  local area = {}
  for _, fi in ipairs(order) do
    local pts = MS.facePoints(o, o.faces[fi], wv)
    local a = { 0, 0, 0 }
    for i = 2, #pts - 1 do a = V.add(a, V.cross(V.sub(pts[i], pts[1]), V.sub(pts[i + 1], pts[1]))) end
    area[fi] = V.len(a) / 2
  end
  table.sort(order, function(a, b) if area[a] ~= area[b] then return area[a] > area[b] end return a < b end)

  for _, seed in ipairs(order) do
    if not assigned[seed] then
      local isl = { faces = {}, pts = {} }
      local cells = {}
      local f = o.faces[seed]
      local u, v = basis(normals[seed])
      local p2 = {}
      for k, vi in ipairs(f.v) do
        local p = wv[vi]
        p2[k] = { V.dot(p, u) * density, V.dot(p, v) * density }
      end
      isl.pts[seed] = p2
      isl.faces[seed] = true
      assigned[seed] = true
      rasterCells(p2, cells, false)
      local queue = { seed }
      while #queue > 0 do
        local cur = table.remove(queue, 1)
        local cf = o.faces[cur]
        local cp = isl.pts[cur]
        local n = #cf.v
        for k = 1, n do
          local a, b = cf.v[k], cf.v[k % n + 1]
          local e = E[MS.ekey(a, b)]
          for _, nb in ipairs(e and e.faces or {}) do
            if nb ~= cur and not assigned[nb] and (not faceFilter or faceFilter[nb])
              and V.dot(normals[nb], normals[cur]) >= cosLimit
              and #e.faces == 2 then
              -- unfold nb across edge (a,b): place its verts in 2D
              local A2, B2 = cp[k], cp[k % n + 1]
              local A3, B3 = wv[a], wv[b]
              local ed3 = V.sub(B3, A3)
              local L3 = V.len(ed3)
              if L3 > 1e-9 then
                local ex = V.mul(ed3, 1 / L3)
                local nN = normals[nb]
                local ey = V.cross(nN, ex) -- in-plane perpendicular (left of edge in nb's winding)
                local d2 = { B2[1] - A2[1], B2[2] - A2[2] }
                local L2 = sqrt(d2[1] * d2[1] + d2[2] * d2[2])
                if L2 > 1e-9 then
                  local ux, uy = d2[1] / L2, d2[2] / L2
                  -- 2D perpendicular: the side of the edge opposite to the current face
                  local px, py = -uy, ux
                  -- determine which side the current face lies on
                  local cc = { 0, 0 }
                  for _, q in ipairs(cp) do cc[1], cc[2] = cc[1] + q[1] / n, cc[2] + q[2] / n end
                  local side = (cc[1] - A2[1]) * px + (cc[2] - A2[2]) * py
                  -- side of nb's centroid relative to edge in 3D using ey
                  local nf = o.faces[nb]
                  local c3 = V.centroid(MS.facePoints(o, nf, wv))
                  local s3 = V.dot(V.sub(c3, A3), ey)
                  local sign = ((side > 0) == (s3 > 0)) and -1 or 1
                  local scale = L2 / L3
                  local np = {}
                  for kk, vi in ipairs(nf.v) do
                    local d = V.sub(wv[vi], A3)
                    local along = V.dot(d, ex) * scale
                    local perp = V.dot(d, ey) * scale * sign
                    np[kk] = { A2[1] + ux * along + px * perp, A2[2] + uy * along + py * perp }
                  end
                  -- overlap check against the island
                  if rasterCells(np, cells, true) then
                    rasterCells(np, cells, false)
                    isl.pts[nb] = np
                    isl.faces[nb] = true
                    assigned[nb] = true
                    queue[#queue + 1] = nb
                  end
                end
              end
            end
          end
        end
      end
      islands[#islands + 1] = isl
    end
  end
  return islands
end

-- Snap island coords to texels, shift to origin. Returns w, h.
local function finalizeIsland(isl)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for _, pts in pairs(isl.pts) do
    for _, p in ipairs(pts) do
      p[1], p[2] = floor(p[1] + 0.5), floor(p[2] + 0.5)
      x0, y0, x1, y1 = min(x0, p[1]), min(y0, p[2]), max(x1, p[1]), max(y1, p[2])
    end
  end
  for _, pts in pairs(isl.pts) do
    for _, p in ipairs(pts) do p[1], p[2] = p[1] - x0, p[2] - y0 end
  end
  isl.w, isl.h = max(1, x1 - x0), max(1, y1 - y0)
end

-- Shelf packing; returns true if everything fits in W x H.
local function shelfPack(islands, W, H, pad, startY)
  table.sort(islands, function(a, b)
    if a.h ~= b.h then return a.h > b.h end
    return a.w > b.w
  end)
  local x, y, rowH = pad, (startY or 0) + pad, 0
  for _, isl in ipairs(islands) do
    if isl.w + 2 * pad > W then return false end
    if x + isl.w + pad > W then
      x = pad; y = y + rowH + pad; rowH = 0
    end
    isl.x, isl.y = x, y
    x = x + isl.w + pad
    rowH = max(rowH, isl.h)
  end
  return y + rowH + pad <= H
end

-- First-fit packing into the free space of an occupancy mask.
local function maskPack(islands, W, H, pad, occupied)
  table.sort(islands, function(a, b) return a.w * a.h > b.w * b.h end)
  local function free(x, y, w, h)
    for yy = y - pad, y + h + pad - 1 do
      for xx = x - pad, x + w + pad - 1 do
        if xx >= 0 and yy >= 0 and xx < W and yy < H and occupied[yy * W + xx] then return false end
      end
    end
    return true
  end
  for _, isl in ipairs(islands) do
    local ok = false
    for y = pad, H - isl.h - pad do
      for x = pad, W - isl.w - pad do
        if free(x, y, isl.w, isl.h) then
          isl.x, isl.y = x, y
          for yy = y, y + isl.h - 1 do for xx = x, x + isl.w - 1 do occupied[yy * W + xx] = true end end
          ok = true
          break
        end
      end
      if ok then break end
    end
    if not ok then return false end
  end
  return true
end

-- Unwrap. opts: density (texels per unit, default 16), angle (deg, 46),
-- pad (1), onlyMissing (bool: keep existing UVs, place new faces into free
-- space), objects (list, default all visible), fit (shrink density to fit).
-- Returns { density = used, islands = n, ok = bool, rects = {...} }
function U.unwrap(scene, W, H, opts)
  opts = opts or {}
  local density = opts.density or 16
  local angle = opts.angle or 46
  local pad = opts.pad or 1
  local objs = opts.objects or scene.objects

  local occupied
  if opts.onlyMissing then
    occupied = {}
    for _, o in ipairs(scene.objects) do
      for _, f in ipairs(o.faces) do
        if f.uv then
          local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
          for _, t in ipairs(f.uv) do
            x0, y0, x1, y1 = min(x0, t[1]), min(y0, t[2]), max(x1, t[1]), max(y1, t[2])
          end
          for yy = max(0, floor(y0)), min(H - 1, ceil(y1) - 1) do
            for xx = max(0, floor(x0)), min(W - 1, ceil(x1) - 1) do occupied[yy * W + xx] = true end
          end
        end
      end
    end
  end

  for attempt = 1, 12 do
    local all = {}
    for oi, o in ipairs(objs) do
      if not o.hidden then
        -- object space with scale but without rotation/position: rotated
        -- objects still get axis-aligned (pixel-friendly) islands
        local wv = {}
        local sc = o.scl or { 1, 1, 1 }
        for i, p in ipairs(o.verts) do wv[i] = { p[1] * sc[1], p[2] * sc[2], p[3] * sc[3] } end
        local filter
        if opts.onlyMissing then
          filter = {}
          local anyMissing = false
          for fi, f in ipairs(o.faces) do if not f.uv then filter[fi] = true; anyMissing = true end end
          if not anyMissing then filter = nil end
        end
        if not opts.onlyMissing or filter then
          for _, isl in ipairs(buildIslands(o, wv, density * (o.td or 1), angle, filter)) do
            finalizeIsland(isl)
            isl.obj = o
            isl.oi = oi
            all[#all + 1] = isl
          end
        end
      end
    end
    if #all == 0 then return { density = density, islands = 0, ok = true, rects = {} } end
    local ok
    if occupied then
      local occ = {}
      for k, v in pairs(occupied) do occ[k] = v end
      ok = maskPack(all, W, H, pad, occ)
    else
      ok = shelfPack(all, W, H, pad)
    end
    if ok or (opts.fit == false) or attempt == 12 then
      if ok then
        local rects = {}
        for _, isl in ipairs(all) do
          for fi, pts in pairs(isl.pts) do
            local f = isl.obj.faces[fi]
            f.uv = {}
            for k, p in ipairs(pts) do f.uv[k] = { p[1] + isl.x, p[2] + isl.y } end
          end
          rects[#rects + 1] = { object = isl.obj.name, x = isl.x, y = isl.y, w = isl.w, h = isl.h, faces = isl.faces }
        end
        return { density = density, islands = #all, ok = true, rects = rects }
      end
      return { density = density, islands = #all, ok = false, rects = {} }
    end
    density = density * 0.8
  end
end

-- Texel rectangle covered by a set of faces (for agents/tools).
function U.faceRect(o, faceSet)
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for fi in pairs(faceSet) do
    local f = o.faces[fi]
    if f and f.uv then
      for _, t in ipairs(f.uv) do x0, y0, x1, y1 = min(x0, t[1]), min(y0, t[2]), max(x1, t[1]), max(y1, t[2]) end
    end
  end
  if x0 == math.huge then return nil end
  return { x = floor(x0), y = floor(y0), w = ceil(x1) - floor(x0), h = ceil(y1) - floor(y0) }
end

-- Polygons (texel coords) of faces, for guides / fills.
function U.facePolys(o, faceSet)
  local polys = {}
  for fi, f in ipairs(o.faces) do
    if (not faceSet or faceSet[fi]) and f.uv then
      local p = {}
      for k, t in ipairs(f.uv) do p[k] = { t[1], t[2] } end
      polys[#polys + 1] = p
    end
  end
  return polys
end

-- Fill the texels covered by polygons on an Image (cells whose centre is inside,
-- plus the polygon border so thin faces are never empty).
function U.polyCells(poly)
  local cells = {}
  rasterCells(poly, cells, false)
  -- also the texels along the border (pulled half a texel inwards), so
  -- slivers and thin triangles never stay empty
  local c = { 0, 0 }
  for _, p in ipairs(poly) do c[1], c[2] = c[1] + p[1] / #poly, c[2] + p[2] / #poly end
  local inner = {}
  for i, p in ipairs(poly) do
    local dx, dy = c[1] - p[1], c[2] - p[2]
    local l = math.sqrt(dx * dx + dy * dy)
    local t = l > 0.5 and 0.5 / l or 1
    inner[i] = { p[1] + dx * t, p[2] + dy * t }
  end
  for i = 1, #inner do
    local a, b = inner[i], inner[i % #inner + 1]
    local n = math.max(1, math.ceil(math.max(math.abs(b[1] - a[1]), math.abs(b[2] - a[2]))))
    for k = 0, n do
      local x = math.floor(a[1] + (b[1] - a[1]) * k / n)
      local y = math.floor(a[2] + (b[2] - a[2]) * k / n)
      cells[x .. "," .. y] = true
    end
  end
  return cells
end

function U.fillPolys(img, polys, color)
  for _, poly in ipairs(polys) do
    local cells = U.polyCells(poly)
    for key in pairs(cells) do
      local x, y = key:match("(-?%d+),(-?%d+)")
      x, y = tonumber(x), tonumber(y)
      if x >= 0 and y >= 0 and x < img.width and y < img.height then img:drawPixel(x, y, color) end
    end
  end
end

U.rasterCells = rasterCells
return U
