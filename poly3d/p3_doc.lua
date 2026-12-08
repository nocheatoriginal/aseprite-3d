-- Binds a Poly 3D scene to an Aseprite sprite.
--
-- The sprite itself is the texture. The mesh lives in the sprite's user
-- properties (key "p3d") as text, so it is saved inside the .aseprite file
-- and every edit is a normal Aseprite undo step.
local MS = P3.mesh
local D = {}

-- Aseprite stores string properties with a 16-bit length, so a big mesh is
-- split into chunks: p3dN = number of chunks, p3d1, p3d2, ... (each < 60 KB).
-- A single "p3d" property (older files / small models) is still read.
local CHUNK = 60000

function D.text(spr)
  local ok, t = pcall(function()
    local props = spr.properties
    local n = tonumber(props.p3dN)
    if n and n > 0 then
      local parts = {}
      for i = 1, n do parts[i] = props["p3d" .. i] or "" end
      return table.concat(parts)
    end
    return props.p3d
  end)
  if ok and type(t) == "string" then return t end
  return ""
end

function D.hasModel(spr)
  if not spr then return false end
  local ok, has = pcall(function()
    local props = spr.properties
    return (tonumber(props.p3dN) or 0) > 0 or (type(props.p3d) == "string" and props.p3d ~= "")
  end)
  return ok and has
end

local function writeText(spr, text)
  local props = spr.properties
  local old = tonumber(props.p3dN) or 0
  local n = math.max(1, math.ceil(#text / CHUNK))
  for i = 1, n do props["p3d" .. i] = text:sub((i - 1) * CHUNK + 1, i * CHUNK) end
  for i = n + 1, old do props["p3d" .. i] = nil end
  props.p3dN = n
  if props.p3d ~= nil then props.p3d = nil end
end

function D.load(spr)
  return MS.deserialize(D.text(spr))
end

function D.preserveSite(spr, fn)
  local s, l, f = app.sprite, app.layer, app.frame
  local ok, err = pcall(fn)
  pcall(function()
    if s and app.sprite ~= s then app.sprite = s end
    if l and app.layer ~= l and l.sprite == app.sprite then app.layer = l end
    if f and app.frame ~= f then app.frame = f end
  end)
  if not ok then error(err, 0) end
end

-- Write the scene as one undoable step. Returns the stored text.
function D.commit(spr, scene, label, extra)
  local text = MS.serialize(scene)
  D.preserveSite(spr, function()
    if app.sprite ~= spr then app.sprite = spr end
    app.transaction(label or "3D edit", function()
      writeText(spr, text)
      if extra then extra() end
    end)
  end)
  return text
end

-- Image layer the texture painting goes to.
function D.paintLayer(spr)
  local l = app.layer
  if l and l.sprite == spr and l.isImage and not l.isGroup and not l.isTilemap
    and l.name:sub(1, 1) ~= "@" and l.isEditable then
    return l
  end
  local found
  local function walk(layers)
    for _, x in ipairs(layers) do
      if found then return end
      if x.isGroup then walk(x.layers)
      elseif x.isImage and not x.isTilemap and x.name:sub(1, 1) ~= "@" then found = x end
    end
  end
  walk(spr.layers)
  return found
end

function D.findLayer(spr, name)
  local found
  local function walk(layers)
    for _, x in ipairs(layers) do
      if x.name == name then found = x end
      if x.isGroup then walk(x.layers) end
    end
  end
  walk(spr.layers)
  return found
end

return D
