-- Import / export for Voxel 3D: MagicaVoxel .vox, Wavefront .obj (+.mtl +
-- palette texture; imports straight into Unity, Blender, Godot) and glTF 2.0.
local C = VX.color

local IO = {}

local function readAll(path)
  local f, err = io.open(path, "rb")
  if not f then error("Cannot open " .. tostring(path) .. ": " .. tostring(err)) end
  local s = f:read("a")
  f:close()
  return s
end

local function writeAll(path, data)
  local f, err = io.open(path, "wb")
  if not f then error("Cannot write " .. tostring(path) .. ": " .. tostring(err)) end
  f:write(data)
  f:close()
end
IO.writeAll = writeAll

--------------------------------------------------------------------------------
-- Palette for export: up to `limit` colours, most used first, extra colours
-- folded onto their nearest neighbour.
--------------------------------------------------------------------------------
function IO.buildPalette(models, limit)
  local freq = {}
  for _, m in ipairs(models) do
    for _, c in pairs(m.data) do freq[c] = (freq[c] or 0) + 1 end
  end
  local list = {}
  for c in pairs(freq) do list[#list + 1] = c end
  table.sort(list, function(a, b)
    if freq[a] ~= freq[b] then return freq[a] > freq[b] end
    return a < b
  end)
  local keep = {}
  for i = 1, math.min(limit, #list) do keep[i] = list[i] end
  local index = {}
  for i, c in ipairs(keep) do index[c] = i end
  for i = limit + 1, #list do index[list[i]] = index[C.nearest(list[i], keep)] end
  return keep, index
end

--------------------------------------------------------------------------------
-- MagicaVoxel .vox
--   vox x = our x, vox y = back->front flipped (MagicaVoxel's -y faces the
--   default camera), vox z = our z.
--------------------------------------------------------------------------------
local function chunk(id, content, children)
  children = children or ""
  return id .. string.pack("<I4I4", #content, #children) .. content .. children
end

function IO.exportVox(path, models)
  local pal, index = IO.buildPalette(models, 255)
  local body = {}
  if #models > 1 then body[#body + 1] = chunk("PACK", string.pack("<I4", #models)) end
  for _, m in ipairs(models) do
    if m.w > 256 or m.d > 256 or m.h > 256 then error(".vox models are limited to 256^3") end
    body[#body + 1] = chunk("SIZE", string.pack("<I4I4I4", m.w, m.d, m.h))
    local xyzi, n = {}, 0
    m:each(function(x, y, z, c)
      n = n + 1
      xyzi[n] = string.pack("BBBB", x, m.d - 1 - y, z, index[c])
    end)
    body[#body + 1] = chunk("XYZI", string.pack("<I4", n) .. table.concat(xyzi))
  end
  local rgba = {}
  for i = 1, 256 do
    local c = pal[i] or C.pack(0, 0, 0, 255)
    local r, g, b = C.unpack(c)
    rgba[i] = string.pack("BBBB", r, g, b, 255)
  end
  body[#body + 1] = chunk("RGBA", table.concat(rgba))
  writeAll(path, "VOX " .. string.pack("<I4", 150) .. chunk("MAIN", "", table.concat(body)))
end

local function defaultVoxPalette()
  -- Not MagicaVoxel's exact default (only used for files without RGBA):
  -- a 6x6x6 cube + greys, which keeps old files readable.
  local pal = {}
  local steps = { 255, 204, 153, 102, 51, 0 }
  for _, r in ipairs(steps) do for _, g in ipairs(steps) do for _, b in ipairs(steps) do
    pal[#pal + 1] = C.pack(r, g, b, 255)
  end end end
  for i = #pal + 1, 256 do
    local v = math.floor((256 - i) / 40 * 255)
    pal[i] = C.pack(v, v, v, 255)
  end
  return pal
end

-- Returns a list of models (one per vox model) with packed colours.
function IO.importVox(path)
  local s = readAll(path)
  if s:sub(1, 4) ~= "VOX " then error("Not a MagicaVoxel file") end
  local pos = 9
  local sizes, voxels, palette = {}, {}, nil
  local function walk(stop)
    while pos < stop do
      local id = s:sub(pos, pos + 3)
      local n, m = string.unpack("<I4I4", s, pos + 4)
      local cs = pos + 12
      if id == "SIZE" then
        sizes[#sizes + 1] = { string.unpack("<I4I4I4", s, cs) }
      elseif id == "XYZI" then
        local count = string.unpack("<I4", s, cs)
        local list = {}
        local p = cs + 4
        for i = 1, count do
          local x, y, z, ci = string.unpack("BBBB", s, p)
          list[i] = { x, y, z, ci }
          p = p + 4
        end
        voxels[#voxels + 1] = list
      elseif id == "RGBA" then
        palette = {}
        for i = 1, 256 do
          local r, g, b, a = string.unpack("BBBB", s, cs + (i - 1) * 4)
          palette[i] = C.pack(r, g, b, 255)
          _ = a
        end
      end
      pos = cs + n
      if m > 0 then walk(pos + m) end
    end
  end
  local mainSize, mainChildren = string.unpack("<I4I4", s, 13)
  pos = 21 + mainSize
  walk(pos + mainChildren)
  palette = palette or defaultVoxPalette()
  local out = {}
  for i, sz in ipairs(sizes) do
    local w, d, h = sz[1], sz[2], sz[3]
    local m = VX.model.new(w, d, h)
    for _, v in ipairs(voxels[i] or {}) do
      local c = palette[v[4]] or palette[1]
      m:set(v[1], d - 1 - v[2], v[3], c)
    end
    out[#out + 1] = m
  end
  if #out == 0 then error("No models in file") end
  return out
end

--------------------------------------------------------------------------------
-- Greedy meshing: merges coplanar same-colour faces into rectangles.
-- Calls emit(normalIndex, corners[4] (voxel space), colour).
--------------------------------------------------------------------------------
local DIRS = {
  { axis = 1, sign = 1 }, { axis = 1, sign = -1 },
  { axis = 2, sign = 1 }, { axis = 2, sign = -1 },
  { axis = 3, sign = 1 }, { axis = 3, sign = -1 },
}

function IO.greedy(m, emit)
  local dims = { m.w, m.d, m.h }
  for di, dir in ipairs(DIRS) do
    local a = dir.axis
    local u = a % 3 + 1
    local v = (a + 1) % 3 + 1
    local nu, nv = dims[u], dims[v]
    for i = 0, dims[a] - 1 do
      local mask = {}
      local p = { 0, 0, 0 }
      for jv = 0, nv - 1 do
        for ju = 0, nu - 1 do
          p[a], p[u], p[v] = i, ju, jv
          local c = m:get(p[1], p[2], p[3])
          if c then
            p[a] = i + dir.sign
            if not m:get(p[1], p[2], p[3]) then mask[ju + jv * nu] = c end
          end
        end
      end
      local plane = i + (dir.sign > 0 and 1 or 0)
      for jv = 0, nv - 1 do
        local ju = 0
        while ju < nu do
          local c = mask[ju + jv * nu]
          if c then
            local wdt = 1
            while ju + wdt < nu and mask[ju + wdt + jv * nu] == c do wdt = wdt + 1 end
            local hgt = 1
            local grow = true
            while grow and jv + hgt < nv do
              for k = 0, wdt - 1 do
                if mask[ju + k + (jv + hgt) * nu] ~= c then grow = false; break end
              end
              if grow then hgt = hgt + 1 end
            end
            for y2 = 0, hgt - 1 do for k = 0, wdt - 1 do mask[ju + k + (jv + y2) * nu] = nil end end
            local function corner(cu, cv)
              local q = { 0, 0, 0 }
              q[a], q[u], q[v] = plane, cu, cv
              return q
            end
            emit(di, {
              corner(ju, jv), corner(ju + wdt, jv), corner(ju + wdt, jv + hgt), corner(ju, jv + hgt),
            }, c, wdt, hgt)
            ju = ju + wdt
          else
            ju = ju + 1
          end
        end
      end
    end
  end
end

-- voxel space (x right, y front, z up) -> Y-up mesh space (X right, Y up,
-- Z front), pivot at the bottom centre.
local function toMesh(m, q, size)
  return (q[1] - m.w / 2) * size, q[3] * size, (q[2] - m.d / 2) * size
end

local NORMALS = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, 1, 0 }, { 0, -1, 0 } }

-- Order the 4 corners counter-clockwise when seen from outside.
local function orient(verts, n)
  local a, b, c = verts[1], verts[2], verts[3]
  local ux, uy, uz = b[1] - a[1], b[2] - a[2], b[3] - a[3]
  local vx, vy, vz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
  local cx, cy, cz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
  if cx * n[1] + cy * n[2] + cz * n[3] < 0 then
    return { verts[1], verts[4], verts[3], verts[2] }
  end
  return verts
end

local function baseName(path)
  return (path:match("([^/\\]+)$") or path):gsub("%.[^.]*$", "")
end

-- Palette texture: one texel per colour (Unity: set Filter Mode = Point).
local function writePaletteTexture(path, pal)
  local n = math.max(1, #pal)
  local img = Image(n, 1, ColorMode.RGB)
  for i, c in ipairs(pal) do img:drawPixel(i - 1, 0, c) end
  img:saveAs(path)
end

-- OBJ + MTL + PNG. opts.size = metres per voxel.
function IO.exportObj(path, m, opts)
  opts = opts or {}
  local size = opts.size or 0.0625
  local name = baseName(path)
  local dir = path:match("^(.*)[/\\][^/\\]*$") or "."
  local pal, index = IO.buildPalette({ m }, 4096)
  local texName = name .. "_palette.png"
  writePaletteTexture(dir .. "/" .. texName, pal)
  writeAll(dir .. "/" .. name .. ".mtl", table.concat({
    "# Voxel 3D for Aseprite",
    "newmtl " .. name,
    "Ka 1.000 1.000 1.000",
    "Kd 1.000 1.000 1.000",
    "Ks 0.000 0.000 0.000",
    "d 1.0",
    "illum 1",
    "map_Kd " .. texName,
    "",
  }, "\n"))

  local out = { "# Voxel 3D for Aseprite", "mtllib " .. name .. ".mtl", "o " .. name }
  for _, n in ipairs(NORMALS) do out[#out + 1] = string.format("vn %d %d %d", n[1], n[2], n[3]) end
  local np = #pal
  for i = 1, np do out[#out + 1] = string.format("vt %.6f 0.5", (i - 0.5) / np) end
  out[#out + 1] = "usemtl " .. name
  out[#out + 1] = "s off"
  local vcount, faces = 0, {}
  IO.greedy(m, function(di, corners, c)
    local verts = {}
    for i, q in ipairs(corners) do verts[i] = { toMesh(m, q, size) } end
    verts = orient(verts, NORMALS[di])
    for _, p in ipairs(verts) do
      out[#out + 1] = string.format("v %.5f %.5f %.5f", p[1], p[2], p[3])
    end
    local t = index[c]
    local b = vcount
    faces[#faces + 1] = string.format("f %d/%d/%d %d/%d/%d %d/%d/%d %d/%d/%d",
      b + 1, t, di, b + 2, t, di, b + 3, t, di, b + 4, t, di)
    vcount = vcount + 4
  end)
  for _, f in ipairs(faces) do out[#out + 1] = f end
  out[#out + 1] = ""
  writeAll(path, table.concat(out, "\n"))
  return { quads = #faces, vertices = vcount, colors = np }
end

--------------------------------------------------------------------------------
-- glTF 2.0 (single .gltf, buffer embedded, vertex colours)
--------------------------------------------------------------------------------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(data)
  local out = {}
  for i = 1, #data, 3 do
    local a, b, c = data:byte(i, i + 2)
    local n = (a << 16) | ((b or 0) << 8) | (c or 0)
    local c1 = (n >> 18) & 63
    local c2 = (n >> 12) & 63
    local c3 = (n >> 6) & 63
    local c4 = n & 63
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
      .. (b and B64:sub(c3 + 1, c3 + 1) or "=") .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end

local function srgbToLinear(v)
  v = v / 255
  if v <= 0.04045 then return v / 12.92 end
  return ((v + 0.055) / 1.055) ^ 2.4
end

function IO.exportGltf(path, m, opts)
  opts = opts or {}
  local size = opts.size or 0.0625
  local pos, nrm, col, idx = {}, {}, {}, {}
  local vcount = 0
  local mn = { math.huge, math.huge, math.huge }
  local mx = { -math.huge, -math.huge, -math.huge }
  IO.greedy(m, function(di, corners, c)
    local verts = {}
    for i, q in ipairs(corners) do verts[i] = { toMesh(m, q, size) } end
    local n = NORMALS[di]
    verts = orient(verts, n)
    local r, g, b = C.unpack(c)
    r, g, b = srgbToLinear(r), srgbToLinear(g), srgbToLinear(b)
    for _, p in ipairs(verts) do
      pos[#pos + 1] = string.pack("<fff", p[1], p[2], p[3])
      for k = 1, 3 do mn[k] = math.min(mn[k], p[k]); mx[k] = math.max(mx[k], p[k]) end
      nrm[#nrm + 1] = string.pack("<fff", n[1], n[2], n[3])
      col[#col + 1] = string.pack("<fff", r, g, b)
    end
    local base = vcount
    for _, k in ipairs({ 0, 1, 2, 0, 2, 3 }) do idx[#idx + 1] = string.pack("<I4", base + k) end
    vcount = vcount + 4
  end)
  if vcount == 0 then error("Model is empty") end
  local P, N, Cc, I = table.concat(pos), table.concat(nrm), table.concat(col), table.concat(idx)
  local buffer = P .. N .. Cc .. I
  local function fmt(v) return string.format("%.6f", v) end
  local json = table.concat({
    '{"asset":{"version":"2.0","generator":"Voxel 3D for Aseprite"},',
    '"scene":0,"scenes":[{"nodes":[0]}],',
    '"nodes":[{"name":"', baseName(path), '","mesh":0}],',
    '"meshes":[{"primitives":[{"attributes":{"POSITION":0,"NORMAL":1,"COLOR_0":2},"indices":3,"material":0}]}],',
    '"materials":[{"name":"voxel","pbrMetallicRoughness":{"baseColorFactor":[1,1,1,1],"metallicFactor":0,"roughnessFactor":1}}],',
    '"buffers":[{"byteLength":', #buffer, ',"uri":"data:application/octet-stream;base64,', base64(buffer), '"}],',
    '"bufferViews":[',
    '{"buffer":0,"byteOffset":0,"byteLength":', #P, ',"target":34962},',
    '{"buffer":0,"byteOffset":', #P, ',"byteLength":', #N, ',"target":34962},',
    '{"buffer":0,"byteOffset":', #P + #N, ',"byteLength":', #Cc, ',"target":34962},',
    '{"buffer":0,"byteOffset":', #P + #N + #Cc, ',"byteLength":', #I, ',"target":34963}],',
    '"accessors":[',
    '{"bufferView":0,"componentType":5126,"count":', vcount, ',"type":"VEC3","min":[',
    fmt(mn[1]), ',', fmt(mn[2]), ',', fmt(mn[3]), '],"max":[', fmt(mx[1]), ',', fmt(mx[2]), ',', fmt(mx[3]), ']},',
    '{"bufferView":1,"componentType":5126,"count":', vcount, ',"type":"VEC3"},',
    '{"bufferView":2,"componentType":5126,"count":', vcount, ',"type":"VEC3"},',
    '{"bufferView":3,"componentType":5125,"count":', #idx, ',"type":"SCALAR"}]}',
  })
  writeAll(path, json)
  return { vertices = vcount, triangles = #idx // 3 }
end

return IO
