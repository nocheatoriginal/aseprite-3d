-- Binary glTF (.glb) export for Poly 3D – for three.js / web, Godot, Blender
-- and Unity (glTFast). One named node per object (so every object stays
-- clickable/animatable on a website), texture embedded with NEAREST
-- sampling, glowing objects use KHR_materials_unlit.
local V, MS, R = P3.math, P3.mesh, P3.render
local G = {}
local floor, sin, cos, rad, min, max = math.floor, math.sin, math.cos, math.rad, math.min, math.max

local function quatFromEuler(r)
  -- rotation = Rz * Ry * Rx  ->  q = qz * qy * qx
  local hx, hy, hz = rad(r[1] or 0) / 2, rad(r[2] or 0) / 2, rad(r[3] or 0) / 2
  local cx, sx, cy, sy, cz, sz = cos(hx), sin(hx), cos(hy), sin(hy), cos(hz), sin(hz)
  -- qy * qx
  local w1, x1, y1, z1 = cy * cx, cy * sx, sy * cx, -sy * sx
  -- qz * (qy * qx)
  return {
    cz * x1 - sz * y1,
    cz * y1 + sz * x1,
    cz * z1 + sz * w1,
    cz * w1 - sz * z1,
  }
end
G.quatFromEuler = quatFromEuler

local function num(v)
  if v ~= v or v == math.huge or v == -math.huge then return "0" end
  local s = string.format("%.6g", v)
  return s
end

local function jsonStr(s)
  return '"' .. tostring(s):gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
end

local function pad4(s, ch)
  local r = #s % 4
  if r == 0 then return s end
  return s .. string.rep(ch, 4 - r)
end

-- objects: list of mesh objects (scene.objects); pngBytes: texture file
-- contents; texW/texH: texture size. Returns the .glb as a string.
function G.build(objects, pngBytes, texW, texH, opts)
  opts = opts or {}
  local bin = {}
  local binLen = 0
  local views, accessors = {}, {}
  local function addView(data, target)
    local offset = binLen
    local padded = pad4(data, "\0")
    bin[#bin + 1] = padded
    binLen = binLen + #padded
    views[#views + 1] = string.format('{"buffer":0,"byteOffset":%d,"byteLength":%d%s}', offset, #data,
      target and (',"target":' .. target) or "")
    return #views - 1
  end
  local function addAccessor(view, compType, count, typ, mn, mxv)
    local extra = ""
    if mn then
      extra = string.format(',"min":[%s,%s,%s],"max":[%s,%s,%s]', num(mn[1]), num(mn[2]), num(mn[3]), num(mxv[1]), num(mxv[2]), num(mxv[3]))
    end
    accessors[#accessors + 1] = string.format('{"bufferView":%d,"componentType":%d,"count":%d,"type":"%s"%s}',
      view, compType, count, typ, extra)
    return #accessors - 1
  end

  local nodes, meshes = {}, {}
  local anyUnlit = false
  for _, o in ipairs(objects) do
    if not o.hidden and #o.faces > 0 then
      local pos, nrm, uv, idx = {}, {}, {}, {}
      local count = 0
      local mn = { math.huge, math.huge, math.huge }
      local mxv = { -math.huge, -math.huge, -math.huge }
      for _, f in ipairs(o.faces) do
        local pts = MS.facePoints(o, f)
        local n = V.polyNormal(pts)
        local base = count
        for k, p in ipairs(pts) do
          pos[#pos + 1] = string.pack("<fff", p[1], p[2], p[3])
          for a = 1, 3 do mn[a] = min(mn[a], p[a]); mxv[a] = max(mxv[a], p[a]) end
          nrm[#nrm + 1] = string.pack("<fff", n[1], n[2], n[3])
          local t = f.uv and f.uv[k] or { texW / 2, texH / 2 }
          -- glTF UV origin is top-left, like Aseprite: no flip
          uv[#uv + 1] = string.pack("<ff", t[1] / texW, t[2] / texH)
          count = count + 1
        end
        for k = 2, #pts - 1 do
          idx[#idx + 1] = string.pack("<I4I4I4", base, base + k - 1, base + k)
        end
      end
      local aPos = addAccessor(addView(table.concat(pos), 34962), 5126, count, "VEC3", mn, mxv)
      local aNrm = addAccessor(addView(table.concat(nrm), 34962), 5126, count, "VEC3")
      local aUv = addAccessor(addView(table.concat(uv), 34962), 5126, count, "VEC2")
      local aIdx = addAccessor(addView(table.concat(idx), 34963), 5125, #idx * 3, "SCALAR")
      local mat = o.unlit and 1 or 0
      if o.unlit then anyUnlit = true end
      meshes[#meshes + 1] = string.format(
        '{"name":%s,"primitives":[{"attributes":{"POSITION":%d,"NORMAL":%d,"TEXCOORD_0":%d},"indices":%d,"material":%d}]}',
        jsonStr(o.name), aPos, aNrm, aUv, aIdx, mat)
      local q = quatFromEuler(o.rot)
      local extras = o.unlit and ',"extras":{"glow":true}' or ""
      nodes[#nodes + 1] = string.format(
        '{"name":%s,"mesh":%d,"translation":[%s,%s,%s],"rotation":[%s,%s,%s,%s],"scale":[%s,%s,%s]%s}',
        jsonStr(o.name), #meshes - 1, num(o.pos[1]), num(o.pos[2]), num(o.pos[3]),
        num(q[1]), num(q[2]), num(q[3]), num(q[4]), num(o.scl[1]), num(o.scl[2]), num(o.scl[3]), extras)
    end
  end
  local imgView = addView(pngBytes)
  local rootChildren = {}
  for i = 1, #nodes do rootChildren[i] = tostring(i - 1) end
  local sceneName = jsonStr(opts.name or "Poly3D")
  local json = table.concat({
    '{"asset":{"version":"2.0","generator":"Poly 3D for Aseprite"},',
    anyUnlit and '"extensionsUsed":["KHR_materials_unlit"],' or "",
    '"scene":0,"scenes":[{"name":', sceneName, ',"nodes":[', table.concat(rootChildren, ","), ']}],',
    '"nodes":[', table.concat(nodes, ","), '],',
    '"meshes":[', table.concat(meshes, ","), '],',
    '"materials":[',
    '{"name":"texture","pbrMetallicRoughness":{"baseColorTexture":{"index":0},"metallicFactor":0,"roughnessFactor":1}},',
    '{"name":"glow","pbrMetallicRoughness":{"baseColorTexture":{"index":0},"metallicFactor":0,"roughnessFactor":1},',
    '"emissiveTexture":{"index":0},"emissiveFactor":[1,1,1],"extensions":{"KHR_materials_unlit":{}}}],',
    '"samplers":[{"magFilter":9728,"minFilter":9728,"wrapS":33071,"wrapT":33071}],',
    '"images":[{"bufferView":', tostring(imgView), ',"mimeType":"image/png"}],',
    '"textures":[{"sampler":0,"source":0}],',
    '"buffers":[{"byteLength":', tostring(binLen), '}],',
    '"bufferViews":[', table.concat(views, ","), '],',
    '"accessors":[', table.concat(accessors, ","), ']}',
  })
  json = pad4(json, " ")
  local binData = table.concat(bin)
  local total = 12 + 8 + #json + 8 + #binData
  return "glTF" .. string.pack("<I4I4", 2, total)
    .. string.pack("<I4", #json) .. "JSON" .. json
    .. string.pack("<I4", #binData) .. "BIN\0" .. binData
end

return G
