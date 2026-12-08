-- Voxel model + the sprite <-> voxel mapping used by Voxel 3D.
--
-- File convention (also what an agent writes through the Aseprite MCP):
--   * canvas width  = model X (left -> right)
--   * canvas height = model Y (top row = back, bottom row = front), i.e. every
--     slice is a top-down view of one height level
--   * a layer named "z0", "z1", ... (optionally with a suffix: "z3 eyes") is the
--     horizontal slice at that height; z0 is the ground
--   * a (hidden) layer whose name starts with "@3d" holds render settings as
--     key=value pairs, e.g. "@3d view=iso scale=2 outline=dark"
--   * every animation frame of the sprite is one pose of the model
local C = VX.color

local M = {}

local Model = {}
Model.__index = Model

function M.new(w, d, h)
  return setmetatable({ w = w, d = d, h = h, data = {} }, Model)
end

function Model:key(x, y, z) return x + self.w * (y + self.d * z) end
function Model:inside(x, y, z)
  return x >= 0 and y >= 0 and z >= 0 and x < self.w and y < self.d and z < self.h
end
function Model:get(x, y, z)
  if x < 0 or y < 0 or z < 0 or x >= self.w or y >= self.d or z >= self.h then return nil end
  return self.data[x + self.w * (y + self.d * z)]
end
function Model:set(x, y, z, c)
  if x < 0 or y < 0 or z < 0 or x >= self.w or y >= self.d or z >= self.h then return false end
  self.data[x + self.w * (y + self.d * z)] = c
  return true
end
function Model:decode(k)
  local w, d = self.w, self.d
  local x = k % w
  local r = (k - x) // w
  local y = r % d
  return x, y, (r - y) // d
end
-- Iterate solid voxels: fn(x, y, z, colour)
function Model:each(fn)
  local w, d = self.w, self.d
  for k, c in pairs(self.data) do
    local x = k % w
    local r = (k - x) // w
    local y = r % d
    fn(x, y, (r - y) // d, c)
  end
end
function Model:count()
  local n = 0
  for _ in pairs(self.data) do n = n + 1 end
  return n
end
function Model:clone()
  local m = M.new(self.w, self.d, self.h)
  for k, c in pairs(self.data) do m.data[k] = c end
  return m
end
-- Highest used z + 1 (0 when empty).
function Model:usedHeight()
  local top = -1
  self:each(function(_, _, z) if z > top then top = z end end)
  return top + 1
end
function Model:colors()
  local seen, list = {}, {}
  for _, c in pairs(self.data) do
    if not seen[c] then seen[c] = true; list[#list + 1] = c end
  end
  table.sort(list)
  return list
end

M.Model = Model

--------------------------------------------------------------------------------
-- Config layer
--------------------------------------------------------------------------------

M.DEFAULTS = {
  view = "iso",      -- iso | rpg | free | front | back | left | right | top
  yaw = 0,           -- degrees; iso/rpg snap to 90 deg steps
  pitch = 30,        -- degrees, only for free
  scale = 2,         -- pixels per voxel (iso: half diamond width)
  outline = "dark",  -- none | dark | black | selective | #rrggbb
  edges = "on",      -- darken pixels behind a depth edge (inner lines)
  light = "tl",      -- tl | tr | top | front
  ao = "on",         -- per-face ambient occlusion
  hue = "on",        -- hue-shifted shading ramps
  palette = "off",   -- snap render to the sprite palette
  live = "on",       -- keep a "<name>-3d" render sprite up to date
  turntable = 0,     -- >0: render N frames rotating around the model
  dirs = 0,          -- 4 or 8: one tagged frame block per view direction
  bg = "none",       -- none | #rrggbb
  height = 0,        -- editable height in the 3D editor (0 = auto)
  size = 0.0625,     -- metres per voxel for .obj/.gltf export (1/16 = 16 vox per unit)
  export = "",       -- auto-export path (.obj/.gltf/.vox) rewritten on every change
}

local KEY_ORDER = { "view", "yaw", "pitch", "scale", "outline", "edges", "light",
  "ao", "hue", "palette", "live", "turntable", "dirs", "bg", "height", "size", "export" }

local function walkLayers(layers, fn, visible)
  for _, l in ipairs(layers) do
    local vis = visible and l.isVisible
    fn(l, vis)
    if l.isGroup then walkLayers(l.layers, fn, vis) end
  end
end
M.walkLayers = function(sprite, fn) walkLayers(sprite.layers, fn, true) end

function M.findConfigLayer(sprite)
  local found
  walkLayers(sprite.layers, function(l)
    if not found and l.name:sub(1, 3):lower() == "@3d" then found = l end
  end, true)
  return found
end

function M.parseConfig(name)
  local cfg = {}
  for k, v in pairs(M.DEFAULTS) do cfg[k] = v end
  for k, v in (name or ""):gmatch("([%w_]+)%s*=%s*([^%s]+)") do
    k = k:lower()
    if type(M.DEFAULTS[k]) == "number" then cfg[k] = tonumber(v) or M.DEFAULTS[k]
    elseif k == "export" then cfg[k] = v
    else cfg[k] = v:lower() end
  end
  return cfg
end

function M.formatConfig(cfg)
  local parts = { "@3d" }
  for _, k in ipairs(KEY_ORDER) do
    local v = cfg[k]
    if v ~= nil and v ~= "" then parts[#parts + 1] = k .. "=" .. tostring(v) end
  end
  return table.concat(parts, " ")
end

function M.readConfig(sprite)
  local layer = M.findConfigLayer(sprite)
  return M.parseConfig(layer and layer.name), layer
end

function M.writeConfig(sprite, cfg)
  local layer = M.findConfigLayer(sprite)
  local name = M.formatConfig(cfg)
  if layer then
    if layer.name ~= name then layer.name = name end
    return layer
  end
  local prev = app.layer
  layer = sprite:newLayer()
  layer.name = name
  layer.isVisible = false
  layer.stackIndex = #sprite.layers
  if prev and prev.sprite == sprite then app.layer = prev end
  return layer
end

--------------------------------------------------------------------------------
-- Slices
--------------------------------------------------------------------------------

function M.sliceZ(name)
  local z = name:match("^[zZ](%d+)")
  return z and tonumber(z) or nil
end

-- All slice layers bottom-to-top: { layer, z, visible }
function M.sliceLayers(sprite)
  local out = {}
  walkLayers(sprite.layers, function(l, vis)
    if not l.isGroup and not l.isTilemap and not l.isReference then
      local z = M.sliceZ(l.name)
      if z then out[#out + 1] = { layer = l, z = z, visible = vis } end
    end
  end, true)
  return out
end

function M.isVoxelSprite(sprite)
  if M.findConfigLayer(sprite) then return true end
  return #M.sliceLayers(sprite) > 0
end

-- Returns a function converting a raw pixel of this sprite to packed RGBA,
-- or nil for "empty".
local function pixelReader(sprite)
  local mode = sprite.colorMode
  if mode == ColorMode.INDEXED then
    local pal = sprite.palettes[1]
    local transparent = sprite.transparentColor
    local cache = {}
    return function(v)
      if v == transparent then return nil end
      local c = cache[v]
      if c == nil then
        if v < #pal then
          local col = pal:getColor(v)
          c = col.alpha > 0 and C.pack(col.red, col.green, col.blue, 255) or false
        else c = false end
        cache[v] = c
      end
      return c or nil
    end
  elseif mode == ColorMode.GRAY then
    return function(v)
      local g, a = v & 255, (v >> 8) & 255
      if a < 128 then return nil end
      return C.pack(g, g, g, 255)
    end
  else
    return function(v)
      if ((v >> 24) & 255) < 128 then return nil end
      return v | 0xff000000
    end
  end
end

local function pixelWriter(sprite)
  local mode = sprite.colorMode
  if mode == ColorMode.INDEXED then
    local pal = sprite.palettes[1]
    local cache = {}
    return function(c)
      if c == nil then return sprite.transparentColor end
      local hit = cache[c]
      if hit then return hit end
      local r, g, b = C.unpack(c)
      local best, bestD = 0, math.huge
      for i = 0, #pal - 1 do
        if i ~= sprite.transparentColor then
          local col = pal:getColor(i)
          local d = (col.red - r) ^ 2 + (col.green - g) ^ 2 + (col.blue - b) ^ 2
          if d < bestD then best, bestD = i, d end
        end
      end
      cache[c] = best
      return best
    end
  elseif mode == ColorMode.GRAY then
    return function(c)
      if c == nil then return 0 end
      local r, g, b = C.unpack(c)
      local v = math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5)
      return v | (255 << 8)
    end
  else
    return function(c) return c or 0 end
  end
end

local function frameObj(sprite, frame)
  if type(frame) == "number" then return sprite.frames[frame] end
  return frame or sprite.frames[1]
end

-- Build the voxel model for one frame. minHeight lets the editor keep room
-- above the current top slice.
function M.load(sprite, frame, minHeight)
  frame = frameObj(sprite, frame)
  local slices = M.sliceLayers(sprite)
  local cfg = M.readConfig(sprite)
  local h = 0
  for _, s in ipairs(slices) do if s.z + 1 > h then h = s.z + 1 end end
  h = math.max(h, cfg.height or 0, minHeight or 0, 1)
  local m = M.new(sprite.width, sprite.height, h)
  local read = pixelReader(sprite)
  local W, D = sprite.width, sprite.height
  for _, s in ipairs(slices) do
    if s.visible then
      local cel = s.layer:cel(frame)
      if cel then
        local img, pos = cel.image, cel.position
        local ox, oy = pos.x, pos.y
        local zo = W * D * s.z
        for it in img:pixels() do
          local c = read(it())
          if c then
            local x, y = it.x + ox, it.y + oy
            if x >= 0 and y >= 0 and x < W and y < D then
              m.data[x + W * y + zo] = c
            end
          end
        end
      end
    end
  end
  return m
end

local function preserveSite(sprite, fn)
  local spr, layer, frame = app.sprite, app.layer, app.frame
  local ok, err = pcall(fn)
  if spr then
    pcall(function()
      if app.sprite ~= spr then app.sprite = spr end
      if layer and layer.sprite == spr then app.layer = layer end
      if frame then app.frame = frame end
    end)
  end
  if not ok then error(err, 0) end
end
M.preserveSite = preserveSite

-- Group that new slice layers go into: the parent of existing slices.
local function sliceParent(sprite, slices)
  for _, s in ipairs(slices) do
    local p = s.layer.parent
    if p and p ~= sprite then return p end
  end
  return sprite
end

local function createSlice(sprite, z, slices)
  local parent = sliceParent(sprite, slices)
  -- Insert right above the highest slice below z (keeps z0 at the bottom).
  local below, above
  for _, s in ipairs(slices) do
    if s.z < z and (not below or s.z > below.z) then below = s end
    if s.z > z and (not above or s.z < above.z) then above = s end
  end
  local l = sprite:newLayer()
  l.name = "z" .. z
  if parent ~= sprite then l.parent = parent end
  if below and below.layer.parent == l.parent then
    l.stackIndex = below.layer.stackIndex + 1
  elseif above and above.layer.parent == l.parent then
    l.stackIndex = above.layer.stackIndex
  end
  local entry = { layer = l, z = z, visible = true }
  slices[#slices + 1] = entry
  return entry
end

-- Make sure slice layers z0..h-1 exist.
function M.ensureSlices(sprite, h)
  local slices = M.sliceLayers(sprite)
  local have = {}
  for _, s in ipairs(slices) do have[s.z] = true end
  for z = 0, h - 1 do
    if not have[z] then createSlice(sprite, z, slices) end
  end
end

-- Write a list of voxel changes { {x,y,z,c}, ... } (c=nil removes) to the
-- sprite as one undo step. The target sprite must be the active one.
function M.applyChanges(sprite, frame, changes, label)
  if #changes == 0 then return end
  frame = frameObj(sprite, frame)
  local write = pixelWriter(sprite)
  local byZ = {}
  for _, ch in ipairs(changes) do
    local list = byZ[ch[3]]
    if not list then list = {}; byZ[ch[3]] = list end
    list[#list + 1] = ch
  end
  preserveSite(sprite, function()
    if app.sprite ~= sprite then app.sprite = sprite end
    app.transaction(label or "Voxel edit", function()
      local slices = M.sliceLayers(sprite)
      local W, D = sprite.width, sprite.height
      for z, list in pairs(byZ) do
        local same = {}
        for _, s in ipairs(slices) do if s.z == z then same[#same + 1] = s end end
        if #same == 0 then same[1] = createSlice(sprite, z, slices) end
        -- Additions go to the top-most visible layer of this height,
        -- removals clear the voxel from every layer of this height.
        local primary = same[#same]
        for i = #same, 1, -1 do if same[i].visible then primary = same[i]; break end end
        for _, s in ipairs(same) do
          local layer = s.layer
          local cel = layer:cel(frame)
          local touched = false
          local img
          local function ensureImg()
            if img then return img end
            img = Image(sprite.spec)
            if cel then img:drawImage(cel.image, cel.position) end
            return img
          end
          for _, ch in ipairs(list) do
            local x, y, c = ch[1], ch[2], ch[4]
            if x >= 0 and y >= 0 and x < W and y < D then
              if c ~= nil then
                if s == primary then ensureImg():drawPixel(x, y, write(c)); touched = true end
              elseif cel then
                ensureImg():drawPixel(x, y, write(nil)); touched = true
              end
            end
          end
          if touched then sprite:newCel(layer, frame, img, Point(0, 0)) end
        end
      end
    end)
  end)
end

-- Diff two models and write the difference.
function M.diff(old, new)
  local changes = {}
  for k, c in pairs(new.data) do
    if old.data[k] ~= c then
      local x, y, z = new:decode(k)
      changes[#changes + 1] = { x, y, z, c }
    end
  end
  for k in pairs(old.data) do
    if new.data[k] == nil then
      local x, y, z = old:decode(k)
      changes[#changes + 1] = { x, y, z, nil }
    end
  end
  return changes
end

-- Replace the whole frame's voxels with `model` (resizing the canvas and
-- adding slice layers as needed).
function M.writeModel(sprite, frame, model, label)
  frame = frameObj(sprite, frame)
  preserveSite(sprite, function()
    if app.sprite ~= sprite then app.sprite = sprite end
    app.transaction(label or "Voxel edit", function()
      if sprite.width ~= model.w or sprite.height ~= model.d then
        sprite:crop(0, 0, model.w, model.d)
      end
      M.ensureSlices(sprite, model:usedHeight())
      local old = M.load(sprite, frame)
      M.applyChanges(sprite, frame, M.diff(old, model), label)
    end)
  end)
end

-- Create a new voxel document: W x D canvas, z0..h-1 slices in a "voxels"
-- group and a hidden @3d settings layer on top.
function M.newDocument(w, d, h, cfg)
  local spr = Sprite(w, d, ColorMode.RGB)
  app.transaction("New voxel model", function()
    local first = spr.layers[1]
    local group = spr:newGroup()
    group.name = "voxels"
    first.parent = group
    first.name = "z0"
    for z = 1, h - 1 do
      local l = spr:newLayer()
      l.name = "z" .. z
      l.parent = group
      l.stackIndex = z + 1
    end
    local c = {}
    for k, v in pairs(M.DEFAULTS) do c[k] = v end
    for k, v in pairs(cfg or {}) do c[k] = v end
    c.height = h
    M.writeConfig(spr, c)
  end)
  return spr
end

--------------------------------------------------------------------------------
-- Model operations (pure: return a new model)
--------------------------------------------------------------------------------

function M.mirror(m, axis)
  local out = M.new(m.w, m.d, m.h)
  m:each(function(x, y, z, c)
    if axis == "x" then x = m.w - 1 - x
    elseif axis == "y" then y = m.d - 1 - y
    else z = m.h - 1 - z end
    out:set(x, y, z, c)
  end)
  return out
end

-- Rotate 90 degrees around an axis. dir = 1 (counter-clockwise seen from
-- the positive axis) or -1.
function M.rotate(m, axis, dir)
  local out
  if axis == "z" then out = M.new(m.d, m.w, m.h)
  elseif axis == "x" then out = M.new(m.w, m.h, m.d)
  else out = M.new(m.h, m.d, m.w) end
  m:each(function(x, y, z, c)
    local nx, ny, nz
    if axis == "z" then
      if dir > 0 then nx, ny, nz = y, m.w - 1 - x, z else nx, ny, nz = m.d - 1 - y, x, z end
    elseif axis == "x" then
      if dir > 0 then nx, ny, nz = x, z, m.d - 1 - y else nx, ny, nz = x, m.h - 1 - z, y end
    else
      if dir > 0 then nx, ny, nz = m.h - 1 - z, y, x else nx, ny, nz = z, y, m.w - 1 - x end
    end
    out:set(nx, ny, nz, c)
  end)
  return out
end

function M.shift(m, dx, dy, dz, wrap)
  local out = M.new(m.w, m.d, m.h)
  m:each(function(x, y, z, c)
    local nx, ny, nz = x + dx, y + dy, z + dz
    if wrap then nx, ny, nz = nx % m.w, ny % m.d, nz % m.h end
    out:set(nx, ny, nz, c)
  end)
  return out
end

function M.resize(m, w, d, h, ox, oy, oz)
  local out = M.new(w, d, h)
  m:each(function(x, y, z, c) out:set(x + (ox or 0), y + (oy or 0), z + (oz or 0), c) end)
  return out
end

local N6 = { { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }
M.N6 = N6

-- Remove voxels that can't be seen from outside (flood fill air from the
-- border; anything not touching that air is interior).
function M.hollow(m)
  local W, D, H = m.w + 2, m.d + 2, m.h + 2
  local air, stack = {}, { 0 }
  local function key(x, y, z) return x + W * (y + D * z) end
  air[0] = true
  while #stack > 0 do
    local k = table.remove(stack)
    local x = k % W
    local r = (k - x) // W
    local y = r % D
    local z = (r - y) // D
    for _, n in ipairs(N6) do
      local nx, ny, nz = x + n[1], y + n[2], z + n[3]
      if nx >= 0 and ny >= 0 and nz >= 0 and nx < W and ny < D and nz < H then
        local nk = key(nx, ny, nz)
        if not air[nk] and not m:get(nx - 1, ny - 1, nz - 1) then
          air[nk] = true
          stack[#stack + 1] = nk
        end
      end
    end
  end
  local out = M.new(m.w, m.d, m.h)
  m:each(function(x, y, z, c)
    for _, n in ipairs(N6) do
      if air[key(x + 1 + n[1], y + 1 + n[2], z + 1 + n[3])] then out:set(x, y, z, c); return end
    end
  end)
  return out
end

-- Fill enclosed cavities with the colour of a neighbouring voxel.
function M.fillInterior(m, color)
  local out = m:clone()
  local W, D, H = m.w + 2, m.d + 2, m.h + 2
  local air, stack = { [0] = true }, { 0 }
  while #stack > 0 do
    local k = table.remove(stack)
    local x = k % W
    local r = (k - x) // W
    local y = r % D
    local z = (r - y) // D
    for _, n in ipairs(N6) do
      local nx, ny, nz = x + n[1], y + n[2], z + n[3]
      if nx >= 0 and ny >= 0 and nz >= 0 and nx < W and ny < D and nz < H then
        local nk = nx + W * (ny + D * nz)
        if not air[nk] and not m:get(nx - 1, ny - 1, nz - 1) then
          air[nk] = true
          stack[#stack + 1] = nk
        end
      end
    end
  end
  for z = 0, m.h - 1 do for y = 0, m.d - 1 do for x = 0, m.w - 1 do
    if not m:get(x, y, z) and not air[(x + 1) + W * ((y + 1) + D * (z + 1))] then
      out:set(x, y, z, color)
    end
  end end end
  return out
end

-- All voxels 6-connected to (x,y,z) with the same colour.
function M.connectedSameColor(m, x, y, z)
  local c0 = m:get(x, y, z)
  if not c0 then return {} end
  local seen, out, stack = {}, {}, { { x, y, z } }
  seen[m:key(x, y, z)] = true
  while #stack > 0 do
    local p = table.remove(stack)
    out[#out + 1] = p
    for _, n in ipairs(N6) do
      local nx, ny, nz = p[1] + n[1], p[2] + n[2], p[3] + n[3]
      if m:get(nx, ny, nz) == c0 then
        local k = m:key(nx, ny, nz)
        if not seen[k] then seen[k] = true; stack[#stack + 1] = { nx, ny, nz } end
      end
    end
  end
  return out
end

-- Voxels whose face with normal n is exposed and in-plane connected to the
-- face of (x,y,z). sameColor limits it to one colour (MagicaVoxel style).
function M.connectedFaces(m, x, y, z, n, sameColor)
  local c0 = m:get(x, y, z)
  if not c0 then return {} end
  -- two in-plane axes
  local a, b
  if n[1] ~= 0 then a, b = { 0, 1, 0 }, { 0, 0, 1 }
  elseif n[2] ~= 0 then a, b = { 1, 0, 0 }, { 0, 0, 1 }
  else a, b = { 1, 0, 0 }, { 0, 1, 0 } end
  local dirs = { a, b, { -a[1], -a[2], -a[3] }, { -b[1], -b[2], -b[3] } }
  local function ok(px, py, pz)
    local c = m:get(px, py, pz)
    if not c then return false end
    if sameColor and c ~= c0 then return false end
    return m:get(px + n[1], py + n[2], pz + n[3]) == nil
  end
  local seen, out, stack = { [m:key(x, y, z)] = true }, {}, { { x, y, z } }
  while #stack > 0 do
    local p = table.remove(stack)
    out[#out + 1] = p
    for _, d in ipairs(dirs) do
      local nx, ny, nz = p[1] + d[1], p[2] + d[2], p[3] + d[3]
      if m:inside(nx, ny, nz) then
        local k = m:key(nx, ny, nz)
        if not seen[k] and ok(nx, ny, nz) then seen[k] = true; stack[#stack + 1] = { nx, ny, nz } end
      end
    end
  end
  return out
end

-- Primitive shapes. Bounds are inclusive voxel coordinates.
-- kind: box | sphere | cylinder | cone | pyramid | torus | dome
-- mode: "add" (paint colour), "sub" (carve)
function M.shape(m, kind, x0, y0, z0, x1, y1, z1, color, mode, hollow)
  if x0 > x1 then x0, x1 = x1, x0 end
  if y0 > y1 then y0, y1 = y1, y0 end
  if z0 > z1 then z0, z1 = z1, z0 end
  local cx, cy, cz = (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2
  local rx, ry, rz = (x1 - x0 + 1) / 2, (y1 - y0 + 1) / 2, (z1 - z0 + 1) / 2
  local hgt = z1 - z0 + 1
  local function inside(x, y, z)
    local dx, dy, dz = (x - cx) / rx, (y - cy) / ry, (z - cz) / rz
    if kind == "box" then return true
    elseif kind == "sphere" then return dx * dx + dy * dy + dz * dz <= 1
    elseif kind == "dome" then
      local ddz = (z - z0 + 0.5) / hgt
      return dx * dx + dy * dy + ddz * ddz <= 1
    elseif kind == "cylinder" then return dx * dx + dy * dy <= 1
    elseif kind == "cone" then
      local t = 1 - (z - z0 + 0.5) / hgt
      return dx * dx + dy * dy <= t * t
    elseif kind == "pyramid" then
      local t = 1 - (z - z0) / hgt
      return math.abs(dx) <= t and math.abs(dy) <= t
    elseif kind == "torus" then
      local R = 0.65
      local q = math.sqrt(dx * dx + dy * dy) - R
      local tube = 1 - R
      return q * q + dz * dz * tube * tube <= tube * tube
    end
    return false
  end
  local out = m:clone()
  local filled = {}
  for z = z0, z1 do for y = y0, y1 do for x = x0, x1 do
    if inside(x + 0.0, y + 0.0, z + 0.0) then filled[#filled + 1] = { x, y, z } end
  end end end
  local set = {}
  if hollow then
    for _, p in ipairs(filled) do set[p[1] .. "," .. p[2] .. "," .. p[3]] = true end
  end
  for _, p in ipairs(filled) do
    local keep = true
    if hollow then
      keep = false
      for _, n in ipairs(N6) do
        if not set[(p[1] + n[1]) .. "," .. (p[2] + n[2]) .. "," .. (p[3] + n[3])] then keep = true; break end
      end
    end
    if keep then
      if mode == "sub" then out:set(p[1], p[2], p[3], nil) else out:set(p[1], p[2], p[3], color) end
    end
  end
  return out
end

-- Extrude a 2D image into a voxel model (front view = image).
function M.fromImage(img, depth, sprite)
  local w, h = img.width, img.height
  local m = M.new(w, depth, h)
  local read = pixelReader(sprite)
  for it in img:pixels() do
    local c = read(it())
    if c then
      for y = 0, depth - 1 do m:set(it.x, y, h - 1 - it.y, c) end
    end
  end
  return m
end

M.pixelReader = pixelReader
return M
