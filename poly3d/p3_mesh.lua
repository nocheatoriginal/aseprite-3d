-- Mesh data, primitives, edit operations and (de)serialisation for Poly 3D.
--
-- scene  = { objects = { obj, ... } }
-- obj    = { name, verts = { {x,y,z}, ... }, faces = { face, ... },
--            pos = {x,y,z}, rot = {deg x,y,z}, scl = {x,y,z} }
-- face   = { v = { i1, i2, ... },  uv = { {u,v}, ... } | nil }   (CCW from outside)
-- UVs are stored in texture pixels (u right, v down), so they stay pixel exact.
local V = P3.math

local M = {}
local floor, max, min, abs, sqrt, pi, sin, cos = math.floor, math.max, math.min, math.abs, math.sqrt, math.pi, math.sin, math.cos

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

function M.newObject(name)
  return { name = name or "Object", verts = {}, faces = {}, pos = { 0, 0, 0 }, rot = { 0, 0, 0 }, scl = { 1, 1, 1 } }
end

function M.newScene() return { objects = {} } end

function M.copyObject(o)
  local c = M.newObject(o.name)
  for i, p in ipairs(o.verts) do c.verts[i] = { p[1], p[2], p[3] } end
  for i, f in ipairs(o.faces) do
    local nf = { v = {} }
    for k, vi in ipairs(f.v) do nf.v[k] = vi end
    if f.uv then
      nf.uv = {}
      for k, t in ipairs(f.uv) do nf.uv[k] = { t[1], t[2] } end
    end
    c.faces[i] = nf
  end
  c.pos, c.rot, c.scl = V.copy(o.pos), V.copy(o.rot), V.copy(o.scl)
  c.hidden, c.unlit, c.td = o.hidden, o.unlit, o.td
  return c
end

function M.copyScene(s)
  local c = M.newScene()
  for i, o in ipairs(s.objects) do c.objects[i] = M.copyObject(o) end
  return c
end

function M.uniqueName(scene, base)
  local taken = {}
  for _, o in ipairs(scene.objects) do taken[o.name] = true end
  if not taken[base] then return base end
  local i = 1
  while taken[base .. "." .. string.format("%03d", i)] do i = i + 1 end
  return base .. "." .. string.format("%03d", i)
end

function M.findObject(scene, name)
  for i, o in ipairs(scene.objects) do if o.name == name then return o, i end end
  return nil
end

-- local -> world
function M.toWorldFn(o)
  local R = V.rotMatrix(o.rot)
  local s, p = o.scl, o.pos
  return function(v)
    local q = V.mulMat(R, { v[1] * s[1], v[2] * s[2], v[3] * s[3] })
    return { q[1] + p[1], q[2] + p[2], q[3] + p[3] }
  end
end

-- world -> local (direction only when isDir)
function M.toLocalFn(o)
  local R = V.rotMatrix(o.rot)
  local s, p = o.scl, o.pos
  return function(w, isDir)
    local d = isDir and w or { w[1] - p[1], w[2] - p[2], w[3] - p[3] }
    -- R is orthonormal: inverse = transpose
    local q = {
      R[1] * d[1] + R[4] * d[2] + R[7] * d[3],
      R[2] * d[1] + R[5] * d[2] + R[8] * d[3],
      R[3] * d[1] + R[6] * d[2] + R[9] * d[3],
    }
    return { q[1] / (s[1] ~= 0 and s[1] or 1), q[2] / (s[2] ~= 0 and s[2] or 1), q[3] / (s[3] ~= 0 and s[3] or 1) }
  end
end

function M.worldVerts(o)
  local f = M.toWorldFn(o)
  local out = {}
  for i, p in ipairs(o.verts) do out[i] = f(p) end
  return out
end

function M.facePoints(o, f, verts)
  verts = verts or o.verts
  local pts = {}
  for k, vi in ipairs(f.v) do pts[k] = verts[vi] end
  return pts
end

function M.faceNormal(o, fi, verts)
  return V.polyNormal(M.facePoints(o, o.faces[fi], verts))
end

function M.faceCenter(o, fi, verts)
  return V.centroid(M.facePoints(o, o.faces[fi], verts))
end

local function ekey(a, b) if a < b then return a .. ":" .. b end return b .. ":" .. a end
M.ekey = ekey

-- Edge table: key -> { a, b, faces = { fi, ... } }
function M.edges(o)
  local E = {}
  for fi, f in ipairs(o.faces) do
    local n = #f.v
    for k = 1, n do
      local a, b = f.v[k], f.v[k % n + 1]
      local key = ekey(a, b)
      local e = E[key]
      if not e then e = { a = min(a, b), b = max(a, b), faces = {} }; E[key] = e end
      e.faces[#e.faces + 1] = fi
    end
  end
  return E
end

function M.bounds(o, verts)
  verts = verts or o.verts
  local lo = { math.huge, math.huge, math.huge }
  local hi = { -math.huge, -math.huge, -math.huge }
  for _, p in ipairs(verts) do
    for k = 1, 3 do lo[k] = min(lo[k], p[k]); hi[k] = max(hi[k], p[k]) end
  end
  if lo[1] == math.huge then return { 0, 0, 0 }, { 0, 0, 0 } end
  return lo, hi
end

--------------------------------------------------------------------------------
-- Primitives (all centred on the origin, sitting on y = 0 unless noted)
--------------------------------------------------------------------------------

local function addQuad(o, a, b, c, d) o.faces[#o.faces + 1] = { v = { a, b, c, d } } end
local function addTri(o, a, b, c) o.faces[#o.faces + 1] = { v = { a, b, c } } end
local function addV(o, x, y, z) o.verts[#o.verts + 1] = { x, y, z }; return #o.verts end

-- Box from (-sx/2, 0, -sz/2) to (sx/2, sy, sz/2)
function M.cube(name, sx, sy, sz)
  sx, sy, sz = sx or 1, sy or sx or 1, sz or sx or 1
  local o = M.newObject(name or "Cube")
  local x0, x1, y0, y1, z0, z1 = -sx / 2, sx / 2, 0, sy, -sz / 2, sz / 2
  local p = {
    addV(o, x0, y0, z0), addV(o, x1, y0, z0), addV(o, x1, y0, z1), addV(o, x0, y0, z1),
    addV(o, x0, y1, z0), addV(o, x1, y1, z0), addV(o, x1, y1, z1), addV(o, x0, y1, z1),
  }
  addQuad(o, p[4], p[3], p[7], p[8]) -- front  (+z)
  addQuad(o, p[2], p[1], p[5], p[6]) -- back   (-z)
  addQuad(o, p[3], p[2], p[6], p[7]) -- right  (+x)
  addQuad(o, p[1], p[4], p[8], p[5]) -- left   (-x)
  addQuad(o, p[8], p[7], p[6], p[5]) -- top    (+y)
  addQuad(o, p[1], p[2], p[3], p[4]) -- bottom (-y)
  return o
end

function M.plane(name, sx, sz, nx, nz)
  sx, sz, nx, nz = sx or 2, sz or sx or 2, nx or 1, nz or nx or 1
  local o = M.newObject(name or "Plane")
  local idx = {}
  for j = 0, nz do
    idx[j] = {}
    for i = 0, nx do idx[j][i] = addV(o, -sx / 2 + sx * i / nx, 0, -sz / 2 + sz * j / nz) end
  end
  for j = 0, nz - 1 do for i = 0, nx - 1 do
    addQuad(o, idx[j + 1][i], idx[j + 1][i + 1], idx[j][i + 1], idx[j][i])
  end end
  return o
end

function M.cylinder(name, r, h, seg, r2)
  r, h, seg = r or 0.5, h or 1, max(3, seg or 8)
  r2 = r2 or r
  local o = M.newObject(name or "Cylinder")
  local bot, top = {}, {}
  for i = 0, seg - 1 do
    local a = 2 * pi * i / seg
    bot[i] = addV(o, r * sin(a), 0, r * cos(a))
  end
  if r2 > 1e-6 then
    for i = 0, seg - 1 do
      local a = 2 * pi * i / seg
      top[i] = addV(o, r2 * sin(a), h, r2 * cos(a))
    end
    for i = 0, seg - 1 do
      local j = (i + 1) % seg
      addQuad(o, bot[i], bot[j], top[j], top[i])
    end
    local cap = {}
    for i = 0, seg - 1 do cap[#cap + 1] = top[i] end
    o.faces[#o.faces + 1] = { v = cap }
  else
    local apex = addV(o, 0, h, 0)
    for i = 0, seg - 1 do addTri(o, bot[i], bot[(i + 1) % seg], apex) end
  end
  local capb = {}
  for i = seg - 1, 0, -1 do capb[#capb + 1] = bot[i] end
  o.faces[#o.faces + 1] = { v = capb }
  return o
end

function M.cone(name, r, h, seg) local o = M.cylinder(name or "Cone", r, h, seg, 0); return o end

-- UV sphere sitting on the ground.
function M.sphere(name, r, seg, rings)
  r, seg, rings = r or 0.5, max(3, seg or 12), max(2, rings or 6)
  local o = M.newObject(name or "Sphere")
  local bottom = addV(o, 0, 0, 0)
  local rows = {}
  for j = 1, rings - 1 do
    local t = pi * j / rings
    local y = r - r * cos(t)
    local rr = r * sin(t)
    rows[j] = {}
    for i = 0, seg - 1 do
      local a = 2 * pi * i / seg
      rows[j][i] = addV(o, rr * sin(a), y, rr * cos(a))
    end
  end
  local top = addV(o, 0, 2 * r, 0)
  for i = 0, seg - 1 do
    local k = (i + 1) % seg
    addTri(o, bottom, rows[1][k], rows[1][i])
    for j = 1, rings - 2 do addQuad(o, rows[j][i], rows[j][k], rows[j + 1][k], rows[j + 1][i]) end
    addTri(o, rows[rings - 1][i], rows[rings - 1][k], top)
  end
  return o
end

function M.torus(name, R, r, seg, sides)
  R, r, seg, sides = R or 0.5, r or 0.2, max(3, seg or 12), max(3, sides or 6)
  local o = M.newObject(name or "Torus")
  local idx = {}
  for i = 0, seg - 1 do
    idx[i] = {}
    local a = 2 * pi * i / seg
    for j = 0, sides - 1 do
      local b = 2 * pi * j / sides
      local d = R + r * cos(b)
      idx[i][j] = addV(o, d * sin(a), r + r * sin(b), d * cos(a))
    end
  end
  for i = 0, seg - 1 do
    local i2 = (i + 1) % seg
    for j = 0, sides - 1 do
      local j2 = (j + 1) % sides
      addQuad(o, idx[i][j], idx[i2][j], idx[i2][j2], idx[i][j2])
    end
  end
  return o
end

-- Triangular prism (roof): ridge along x.
function M.wedge(name, sx, sy, sz)
  sx, sy, sz = sx or 1, sy or 0.5, sz or 1
  local o = M.newObject(name or "Wedge")
  local x0, x1, z0, z1 = -sx / 2, sx / 2, -sz / 2, sz / 2
  local a = addV(o, x0, 0, z1)
  local b = addV(o, x1, 0, z1)
  local c = addV(o, x1, 0, z0)
  local d = addV(o, x0, 0, z0)
  local e = addV(o, x0, sy, 0)
  local f = addV(o, x1, sy, 0)
  addQuad(o, a, b, f, e)       -- front slope
  addQuad(o, c, d, e, f)       -- back slope
  addTri(o, b, c, f)           -- right gable
  addTri(o, d, a, e)           -- left gable
  addQuad(o, d, c, b, a)       -- bottom
  return o
end

M.PRIMITIVES = { "cube", "plane", "cylinder", "cone", "sphere", "torus", "wedge" }

-- size = {x, y, z}: every primitive fills exactly that box, so spheres
-- become ellipsoids and cylinders/cones can be oval.
local function scaleVerts(o, sx, sy, sz)
  for _, p in ipairs(o.verts) do p[1], p[2], p[3] = p[1] * sx, p[2] * sy, p[3] * sz end
  return o
end

function M.primitive(kind, opts)
  opts = opts or {}
  local s = opts.size or { 1, 1, 1 }
  local sx, sy, sz = s[1], s[2] or s[1], s[3] or s[1]
  if kind == "cube" then return M.cube(opts.name, sx, sy, sz)
  elseif kind == "plane" then return M.plane(opts.name, sx, sz, opts.seg or 1, opts.seg or 1)
  elseif kind == "cylinder" then return scaleVerts(M.cylinder(opts.name, 0.5, 1, opts.seg or 8, opts.top and opts.top * 0.5), sx, sy, sz)
  elseif kind == "cone" then return scaleVerts(M.cone(opts.name, 0.5, 1, opts.seg or 8), sx, sy, sz)
  elseif kind == "sphere" then return scaleVerts(M.sphere(opts.name, 0.5, opts.seg or 12, opts.rings or 6), sx, sy, sz)
  elseif kind == "torus" then
    local tube = opts.tube or sx / 8
    return M.torus(opts.name, sx / 2 - tube, tube, opts.seg or 12, opts.sides or 6)
  elseif kind == "wedge" then return M.wedge(opts.name, sx, sy, sz)
  end
  error("unknown primitive '" .. tostring(kind) .. "'")
end

--------------------------------------------------------------------------------
-- Selection helpers
--------------------------------------------------------------------------------

function M.vertsOfFaces(o, faceSet)
  local vs = {}
  for fi in pairs(faceSet) do
    local f = o.faces[fi]
    if f then for _, vi in ipairs(f.v) do vs[vi] = true end end
  end
  return vs
end

function M.facesOfVerts(o, vertSet, all)
  local fs = {}
  for fi, f in ipairs(o.faces) do
    local cnt = 0
    for _, vi in ipairs(f.v) do if vertSet[vi] then cnt = cnt + 1 end end
    if (all and cnt == #f.v) or (not all and cnt > 0) then fs[fi] = true end
  end
  return fs
end

-- Faces whose (local) normal points mostly along dir ("top", "front"...).
local DIRS = {
  top = { 0, 1, 0 }, bottom = { 0, -1, 0 }, front = { 0, 0, 1 }, back = { 0, 0, -1 },
  right = { 1, 0, 0 }, left = { -1, 0, 0 },
}
M.DIRS = DIRS
function M.facesByDir(o, which)
  local fs = {}
  for fi in ipairs(o.faces) do
    local n = M.faceNormal(o, fi)
    local ok
    if which == "all" or which == nil then ok = true
    elseif which == "side" or which == "sides" then ok = abs(n[2]) < 0.5
    elseif DIRS[which] then ok = V.dot(n, DIRS[which]) > 0.7
    elseif tonumber(which) then ok = (fi == tonumber(which))
    end
    if ok then fs[fi] = true end
  end
  return fs
end

function M.linkedFaces(o, faceSet)
  local E = M.edges(o)
  local adj = {}
  for _, e in pairs(E) do
    for _, a in ipairs(e.faces) do
      adj[a] = adj[a] or {}
      for _, b in ipairs(e.faces) do if a ~= b then adj[a][#adj[a] + 1] = b end end
    end
  end
  local out, stack = {}, {}
  for fi in pairs(faceSet) do out[fi] = true; stack[#stack + 1] = fi end
  while #stack > 0 do
    local f = table.remove(stack)
    for _, g in ipairs(adj[f] or {}) do
      if not out[g] then out[g] = true; stack[#stack + 1] = g end
    end
  end
  return out
end

--------------------------------------------------------------------------------
-- Edit operations (in place, on object-local coordinates)
--------------------------------------------------------------------------------

function M.transformVerts(o, vertSet, fn)
  for vi in pairs(vertSet) do
    local p = o.verts[vi]
    if p then o.verts[vi] = fn(p) end
  end
end

-- Remove vertices that no face uses; keeps faces valid.
function M.compact(o)
  local used, map, nv = {}, {}, {}
  for _, f in ipairs(o.faces) do for _, vi in ipairs(f.v) do used[vi] = true end end
  for i, p in ipairs(o.verts) do
    if used[i] then nv[#nv + 1] = p; map[i] = #nv end
  end
  for _, f in ipairs(o.faces) do for k, vi in ipairs(f.v) do f.v[k] = map[vi] end end
  o.verts = nv
  return map
end

function M.deleteFaces(o, faceSet)
  local nf = {}
  for fi, f in ipairs(o.faces) do if not faceSet[fi] then nf[#nf + 1] = f end end
  o.faces = nf
  M.compact(o)
end

function M.deleteVerts(o, vertSet)
  M.deleteFaces(o, M.facesOfVerts(o, vertSet, false))
end

-- Region extrude. Returns the set of new (moved) vertex indices and the new
-- side faces; the selected faces keep their index and now use the new verts.
function M.extrudeFaces(o, faceSet)
  local E = {}
  for fi in pairs(faceSet) do
    local f = o.faces[fi]
    local n = #f.v
    for k = 1, n do
      local a, b = f.v[k], f.v[k % n + 1]
      local key = ekey(a, b)
      local e = E[key]
      if e then e.count = e.count + 1 else E[key] = { a = a, b = b, count = 1 } end
    end
  end
  local newIdx = {}
  for vi in pairs(M.vertsOfFaces(o, faceSet)) do
    local p = o.verts[vi]
    o.verts[#o.verts + 1] = { p[1], p[2], p[3] }
    newIdx[vi] = #o.verts
  end
  local sides = {}
  -- boundary edges in the winding of their face -> side quads
  for _, e in pairs(E) do
    if e.count == 1 then
      o.faces[#o.faces + 1] = { v = { e.a, e.b, newIdx[e.b], newIdx[e.a] } }
      sides[#o.faces] = true
    end
  end
  for fi in pairs(faceSet) do
    local f = o.faces[fi]
    for k, vi in ipairs(f.v) do f.v[k] = newIdx[vi] end
  end
  local moved = {}
  for _, ni in pairs(newIdx) do moved[ni] = true end
  return moved, sides
end

-- Average normal of a face set (local space).
function M.regionNormal(o, faceSet)
  local n = { 0, 0, 0 }
  for fi in pairs(faceSet) do n = V.add(n, M.faceNormal(o, fi)) end
  return V.norm(n)
end

-- Individual inset: each face shrinks towards its centre by `amount` (local
-- units); a ring of quads fills the gap. Inner faces keep (shrunk) UVs.
function M.insetFaces(o, faceSet, amount)
  local inner = {}
  local list = {}
  for fi in pairs(faceSet) do list[#list + 1] = fi end
  table.sort(list)
  for _, fi in ipairs(list) do
    local f = o.faces[fi]
    local pts = M.facePoints(o, f)
    local c = V.centroid(pts)
    local n = #f.v
    local newv = {}
    for k = 1, n do
      local p = pts[k]
      local d = V.sub(c, p)
      local l = V.len(d)
      local t = l > 1e-9 and min(0.95, amount / l) or 0
      o.verts[#o.verts + 1] = V.lerp(p, c, t)
      newv[k] = #o.verts
    end
    local uvIn
    if f.uv then
      local cu, cv = 0, 0
      for _, t in ipairs(f.uv) do cu, cv = cu + t[1], cv + t[2] end
      cu, cv = cu / n, cv / n
      uvIn = {}
      for k = 1, n do
        local p = pts[k]
        local l = V.len(V.sub(c, p))
        local t = l > 1e-9 and min(0.95, amount / l) or 0
        uvIn[k] = { f.uv[k][1] + (cu - f.uv[k][1]) * t, f.uv[k][2] + (cv - f.uv[k][2]) * t }
      end
    end
    for k = 1, n do
      local k2 = k % n + 1
      o.faces[#o.faces + 1] = { v = { f.v[k], f.v[k2], newv[k2], newv[k] } }
    end
    f.v = newv
    f.uv = uvIn
    inner[fi] = true
  end
  return inner
end

-- Merge vertices into their centre.
function M.mergeVerts(o, vertSet)
  local list = {}
  for vi in pairs(vertSet) do list[#list + 1] = vi end
  if #list < 2 then return end
  table.sort(list)
  local pts = {}
  for i, vi in ipairs(list) do pts[i] = o.verts[vi] end
  local c = V.centroid(pts)
  local keep = list[1]
  o.verts[keep] = c
  local nf = {}
  for _, f in ipairs(o.faces) do
    local nv, nuv = {}, f.uv and {} or nil
    for k, vi in ipairs(f.v) do
      local t = vertSet[vi] and keep or vi
      if nv[#nv] ~= t then
        nv[#nv + 1] = t
        if nuv then nuv[#nuv + 1] = f.uv[k] end
      end
    end
    if #nv > 1 and nv[1] == nv[#nv] then nv[#nv] = nil; if nuv then nuv[#nuv] = nil end end
    if #nv >= 3 then f.v = nv; f.uv = nuv; nf[#nf + 1] = f end
  end
  o.faces = nf
  M.compact(o)
end

function M.flipFaces(o, faceSet)
  for fi in pairs(faceSet) do
    local f = o.faces[fi]
    local n = #f.v
    local nv, nuv = {}, f.uv and {} or nil
    for k = n, 1, -1 do nv[#nv + 1] = f.v[k]; if nuv then nuv[#nuv + 1] = f.uv[k] end end
    f.v, f.uv = nv, nuv
  end
end

-- Edge ring through quads starting at edge (a, b).
function M.edgeRing(o, a, b)
  local E = M.edges(o)
  local ring, seenE, seenF = {}, {}, {}
  local function opposite(fi, x, y)
    local f = o.faces[fi]
    if #f.v ~= 4 then return nil end
    for k = 1, 4 do
      local p, q = f.v[k], f.v[k % 4 + 1]
      local c, d = f.v[(k + 1) % 4 + 1], f.v[(k + 2) % 4 + 1]
      -- returns (vertex across from x, vertex across from y)
      if p == x and q == y then return d, c end
      if p == y and q == x then return c, d end
    end
  end
  local function walk(x, y)
    while true do
      local key = ekey(x, y)
      if seenE[key] then return true end
      seenE[key] = true
      ring[#ring + 1] = { x, y }
      local e = E[key]
      local nextF
      for _, fi in ipairs(e and e.faces or {}) do if not seenF[fi] then nextF = fi; break end end
      if not nextF then return false end
      seenF[nextF] = true
      local ax, ay = opposite(nextF, x, y)
      if not ax then return false end
      x, y = ax, ay
    end
  end
  local closed = walk(a, b)
  if not closed then
    -- walk the other direction from the start edge
    local first = ring[1]
    seenE[ekey(first[1], first[2])] = nil
    local back = {}
    local saved = ring
    ring = {}
    walk(first[1], first[2])
    back = ring
    ring = {}
    for i = #back, 2, -1 do ring[#ring + 1] = back[i] end
    for _, e in ipairs(saved) do ring[#ring + 1] = e end
  end
  return ring, seenF
end

-- Loop cut: split every quad crossed by the edge ring of (a, b) into
-- cuts+1 strips. UVs are interpolated so painted textures stay in place.
function M.loopCut(o, a, b, cuts)
  cuts = max(1, cuts or 1)
  local ring, faces = M.edgeRing(o, a, b)
  if #ring == 0 then return {} end
  -- new vertices along each ring edge, ordered from x to y
  local along = {}
  for _, e in ipairs(ring) do
    local x, y = e[1], e[2]
    local list = {}
    for c = 1, cuts do
      local t = c / (cuts + 1)
      o.verts[#o.verts + 1] = V.lerp(o.verts[x], o.verts[y], t)
      list[c] = #o.verts
    end
    along[ekey(x, y)] = { x = x, y = y, list = list }
  end
  local newVerts = {}
  for _, e in pairs(along) do for _, vi in ipairs(e.list) do newVerts[vi] = true end end
  local function cutPoints(p, q)
    -- returns new vertex list ordered p -> q
    local e = along[ekey(p, q)]
    if not e then return nil end
    local out = {}
    if e.x == p then for i = 1, #e.list do out[i] = e.list[i] end
    else for i = #e.list, 1, -1 do out[#out + 1] = e.list[i] end end
    return out
  end
  local nf = {}
  for fi, f in ipairs(o.faces) do
    local done = false
    if faces[fi] and #f.v == 4 then
      for k = 1, 4 do
        local p0, p1 = f.v[k], f.v[k % 4 + 1]
        local p2, p3 = f.v[(k + 1) % 4 + 1], f.v[(k + 2) % 4 + 1]
        local A = cutPoints(p0, p1)
        local B = cutPoints(p3, p2)
        if A and B then
          -- edges p0->p1 and p3->p2 are cut: build strips
          local uv = f.uv
          local function uvl(i, j, t)
            return { uv[i][1] + (uv[j][1] - uv[i][1]) * t, uv[i][2] + (uv[j][2] - uv[i][2]) * t }
          end
          local i0, i1, i2, i3 = k, k % 4 + 1, (k + 1) % 4 + 1, (k + 2) % 4 + 1
          local left = { p0 }; local right = { p3 }
          local luv, ruv = uv and { uv[i0] } or nil, uv and { uv[i3] } or nil
          for c = 1, cuts do
            left[#left + 1] = A[c]; right[#right + 1] = B[c]
            if uv then
              luv[#luv + 1] = uvl(i0, i1, c / (cuts + 1))
              ruv[#ruv + 1] = uvl(i3, i2, c / (cuts + 1))
            end
          end
          left[#left + 1] = p1; right[#right + 1] = p2
          if uv then luv[#luv + 1] = uv[i1]; ruv[#ruv + 1] = uv[i2] end
          for s = 1, cuts + 1 do
            nf[#nf + 1] = {
              v = { left[s], left[s + 1], right[s + 1], right[s] },
              uv = uv and { luv[s], luv[s + 1], ruv[s + 1], ruv[s] } or nil,
            }
          end
          done = true
          break
        end
      end
    end
    if not done then
      -- faces next to the ring (non quads) get the new verts inserted
      local nv, nuv = {}, f.uv and {} or nil
      local n = #f.v
      for k = 1, n do
        local p, q = f.v[k], f.v[k % n + 1]
        nv[#nv + 1] = p
        if nuv then nuv[#nuv + 1] = f.uv[k] end
        local mid = cutPoints(p, q)
        if mid then
          for c, vi in ipairs(mid) do
            nv[#nv + 1] = vi
            if nuv then
              local t = c / (#mid + 1)
              local a1, b1 = f.uv[k], f.uv[k % n + 1]
              nuv[#nuv + 1] = { a1[1] + (b1[1] - a1[1]) * t, a1[2] + (b1[2] - a1[2]) * t }
            end
          end
        end
      end
      f.v, f.uv = nv, nuv
      nf[#nf + 1] = f
    end
  end
  o.faces = nf
  return newVerts
end

-- Subdivide selected quads/triangles once (midpoint split).
function M.subdivide(o, faceSet)
  local mids = {}
  local function mid(a, b)
    local key = ekey(a, b)
    if not mids[key] then
      o.verts[#o.verts + 1] = V.lerp(o.verts[a], o.verts[b], 0.5)
      mids[key] = #o.verts
    end
    return mids[key]
  end
  local nf = {}
  for fi, f in ipairs(o.faces) do
    if faceSet[fi] and (#f.v == 4 or #f.v == 3) then
      local n = #f.v
      local m, muv = {}, {}
      for k = 1, n do
        m[k] = mid(f.v[k], f.v[k % n + 1])
        if f.uv then
          local a, b = f.uv[k], f.uv[k % n + 1]
          muv[k] = { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2 }
        end
      end
      if n == 4 then
        local c = V.centroid(M.facePoints(o, f))
        o.verts[#o.verts + 1] = c
        local ci = #o.verts
        local cuv
        if f.uv then
          cuv = { 0, 0 }
          for _, t in ipairs(f.uv) do cuv[1], cuv[2] = cuv[1] + t[1] / 4, cuv[2] + t[2] / 4 end
        end
        for k = 1, 4 do
          local prev = (k + 2) % 4 + 1
          nf[#nf + 1] = { v = { f.v[k], m[k], ci, m[prev] },
            uv = f.uv and { f.uv[k], muv[k], cuv, muv[prev] } or nil }
        end
      else
        nf[#nf + 1] = { v = { f.v[1], m[1], m[3] }, uv = f.uv and { f.uv[1], muv[1], muv[3] } or nil }
        nf[#nf + 1] = { v = { m[1], f.v[2], m[2] }, uv = f.uv and { muv[1], f.uv[2], muv[2] } or nil }
        nf[#nf + 1] = { v = { m[3], m[2], f.v[3] }, uv = f.uv and { muv[3], muv[2], f.uv[3] } or nil }
        nf[#nf + 1] = { v = { m[1], m[2], m[3] }, uv = f.uv and { muv[1], muv[2], muv[3] } or nil }
      end
    else
      nf[#nf + 1] = f
    end
  end
  -- neighbours of subdivided faces need the midpoints too (avoid T-gaps)
  for _, f in ipairs(nf) do
    local n = #f.v
    local nv, nuv, changed = {}, f.uv and {} or nil, false
    for k = 1, n do
      local p, q = f.v[k], f.v[k % n + 1]
      nv[#nv + 1] = p
      if nuv then nuv[#nuv + 1] = f.uv[k] end
      local mm = mids[ekey(p, q)]
      if mm and mm ~= p and mm ~= q then
        -- only if this face does not already use the midpoint
        local uses = false
        for _, vi in ipairs(f.v) do if vi == mm then uses = true end end
        if not uses then
          nv[#nv + 1] = mm; changed = true
          if nuv then
            local a, b = f.uv[k], f.uv[k % n + 1]
            nuv[#nuv + 1] = { (a[1] + b[1]) / 2, (a[2] + b[2]) / 2 }
          end
        end
      end
    end
    if changed then f.v, f.uv = nv, nuv end
  end
  o.faces = nf
end

-- Mirror (copy) the object across its local X = 0 plane and weld the seam.
function M.mirrorX(o)
  local n0 = #o.verts
  local map = {}
  for i = 1, n0 do
    local p = o.verts[i]
    if abs(p[1]) < 1e-5 then map[i] = i
    else o.verts[#o.verts + 1] = { -p[1], p[2], p[3] }; map[i] = #o.verts end
  end
  local nf = #o.faces
  for fi = 1, nf do
    local f = o.faces[fi]
    local nv, nuv = {}, f.uv and {} or nil
    for k = #f.v, 1, -1 do nv[#nv + 1] = map[f.v[k]]; if nuv then nuv[#nuv + 1] = { f.uv[k][1], f.uv[k][2] } end end
    o.faces[#o.faces + 1] = { v = nv, uv = nuv }
  end
end

-- Apply pos/rot/scale into the vertices.
function M.applyTransform(o)
  o.verts = M.worldVerts(o)
  o.pos, o.rot, o.scl = { 0, 0, 0 }, { 0, 0, 0 }, { 1, 1, 1 }
end

function M.join(dst, src)
  local toW = M.toWorldFn(src)
  local toL = M.toLocalFn(dst)
  local off = #dst.verts
  for i, p in ipairs(src.verts) do dst.verts[off + i] = toL(toW(p)) end
  for _, f in ipairs(src.faces) do
    local nv = {}
    for k, vi in ipairs(f.v) do nv[k] = vi + off end
    local nuv
    if f.uv then nuv = {}; for k, t in ipairs(f.uv) do nuv[k] = { t[1], t[2] } end end
    dst.faces[#dst.faces + 1] = { v = nv, uv = nuv }
  end
end

--------------------------------------------------------------------------------
-- Serialisation: an .obj-like text that keeps pixel UVs and transforms.
--------------------------------------------------------------------------------

local function num(v)
  if v == floor(v) then return string.format("%d", v) end
  local s = string.format("%.5f", v):gsub("0+$", ""):gsub("%.$", "")
  return s
end

function M.serialize(scene)
  local out = { "p3d 1" }
  for _, o in ipairs(scene.objects) do
    out[#out + 1] = "o " .. o.name:gsub("%s", "_")
    out[#out + 1] = "t " .. table.concat({ num(o.pos[1]), num(o.pos[2]), num(o.pos[3]),
      num(o.rot[1]), num(o.rot[2]), num(o.rot[3]), num(o.scl[1]), num(o.scl[2]), num(o.scl[3]) }, " ")
    if o.hidden then out[#out + 1] = "h 1" end
    if o.unlit then out[#out + 1] = "u 1" end
    if o.td and o.td ~= 1 then out[#out + 1] = "d " .. num(o.td) end
    for _, p in ipairs(o.verts) do out[#out + 1] = "v " .. num(p[1]) .. " " .. num(p[2]) .. " " .. num(p[3]) end
    for _, f in ipairs(o.faces) do
      local parts = { "f" }
      for k, vi in ipairs(f.v) do
        if f.uv then parts[#parts + 1] = vi .. "/" .. num(f.uv[k][1]) .. "/" .. num(f.uv[k][2])
        else parts[#parts + 1] = tostring(vi) end
      end
      out[#out + 1] = table.concat(parts, " ")
    end
  end
  return table.concat(out, "\n")
end

function M.deserialize(text)
  local scene = M.newScene()
  local o
  for line in (text or ""):gmatch("[^\n]+") do
    local tag, rest = line:match("^(%S+)%s*(.*)$")
    if tag == "o" then
      o = M.newObject(rest)
      scene.objects[#scene.objects + 1] = o
    elseif o and tag == "t" then
      local n = {}
      for x in rest:gmatch("%S+") do n[#n + 1] = tonumber(x) end
      o.pos = { n[1] or 0, n[2] or 0, n[3] or 0 }
      o.rot = { n[4] or 0, n[5] or 0, n[6] or 0 }
      o.scl = { n[7] or 1, n[8] or 1, n[9] or 1 }
    elseif o and tag == "h" then
      o.hidden = true
    elseif o and tag == "u" then
      o.unlit = true
    elseif o and tag == "d" then
      o.td = tonumber(rest)
    elseif o and tag == "v" then
      local x, y, z = rest:match("(%S+)%s+(%S+)%s+(%S+)")
      o.verts[#o.verts + 1] = { tonumber(x), tonumber(y), tonumber(z) }
    elseif o and tag == "f" then
      local f = { v = {} }
      local uv = {}
      local hasUV = true
      for tok in rest:gmatch("%S+") do
        local vi, u, v = tok:match("^(%d+)/([^/]+)/([^/]+)$")
        if vi then
          f.v[#f.v + 1] = tonumber(vi); uv[#uv + 1] = { tonumber(u), tonumber(v) }
        else
          f.v[#f.v + 1] = tonumber(tok); hasUV = false
        end
      end
      if hasUV and #uv == #f.v then f.uv = uv end
      o.faces[#o.faces + 1] = f
    end
  end
  return scene
end

--------------------------------------------------------------------------------
-- Wavefront .obj import (positions, faces, UVs) / export
--------------------------------------------------------------------------------

function M.importObj(text, texW, texH)
  local scene = M.newScene()
  local pos, uvs = {}, {}
  local o
  local map
  local function ensure(name)
    if not o or name then
      o = M.newObject(name or "Imported")
      map = {}
      scene.objects[#scene.objects + 1] = o
    end
  end
  for line in text:gmatch("[^\r\n]+") do
    local tag, rest = line:match("^%s*(%S+)%s*(.*)$")
    if tag == "v" then
      local x, y, z = rest:match("(%S+)%s+(%S+)%s+(%S+)")
      pos[#pos + 1] = { tonumber(x), tonumber(y), tonumber(z) }
    elseif tag == "vt" then
      local u, v = rest:match("(%S+)%s+(%S+)")
      uvs[#uvs + 1] = { tonumber(u), tonumber(v) }
    elseif tag == "o" or tag == "g" then
      ensure(rest ~= "" and rest or nil)
    elseif tag == "f" then
      ensure(nil)
      local f = { v = {} }
      local fuv, hasUV = {}, true
      for tok in rest:gmatch("%S+") do
        local a, b = tok:match("^(%-?%d+)/?(%-?%d*)")
        a = tonumber(a); b = tonumber(b)
        if a < 0 then a = #pos + 1 + a end
        if not map[a] then o.verts[#o.verts + 1] = V.copy(pos[a]); map[a] = #o.verts end
        f.v[#f.v + 1] = map[a]
        if b then
          if b < 0 then b = #uvs + 1 + b end
          local t = uvs[b]
          fuv[#fuv + 1] = { t[1] * texW, (1 - t[2]) * texH }
        else hasUV = false end
      end
      if hasUV and #fuv == #f.v then f.uv = fuv end
      o.faces[#o.faces + 1] = f
    end
  end
  return scene
end

function M.exportObj(scene, texW, texH, mtlName, matName)
  local out = { "# Poly 3D for Aseprite" }
  if mtlName then out[#out + 1] = "mtllib " .. mtlName end
  local vbase, tbase, nbase = 0, 0, 0
  for _, o in ipairs(scene.objects) do
    if not o.hidden then
      out[#out + 1] = "o " .. o.name:gsub("%s", "_")
      local wv = M.worldVerts(o)
      for _, p in ipairs(wv) do out[#out + 1] = string.format("v %.5f %.5f %.5f", p[1], p[2], p[3]) end
      local tcount, ncount = 0, 0
      local faceLines = {}
      for _, f in ipairs(o.faces) do
        local n = V.polyNormal(M.facePoints(o, f, wv))
        out[#out + 1] = string.format("vn %.4f %.4f %.4f", n[1], n[2], n[3])
        ncount = ncount + 1
        local parts = { "f" }
        for k, vi in ipairs(f.v) do
          local t = f.uv and f.uv[k] or { 0.5, 0.5 }
          out[#out + 1] = string.format("vt %.6f %.6f", t[1] / texW, 1 - t[2] / texH)
          tcount = tcount + 1
          parts[#parts + 1] = (vi + vbase) .. "/" .. (tbase + tcount) .. "/" .. (nbase + ncount)
        end
        faceLines[#faceLines + 1] = table.concat(parts, " ")
      end
      if matName then out[#out + 1] = "usemtl " .. matName end
      out[#out + 1] = "s off"
      for _, l in ipairs(faceLines) do out[#out + 1] = l end
      vbase, tbase, nbase = vbase + #wv, tbase + tcount, nbase + ncount
    end
  end
  out[#out + 1] = ""
  return table.concat(out, "\n")
end

return M
