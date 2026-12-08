-- Colour helpers for Voxel 3D: packing, HSL, pixel-art style shading.
local C = {}

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

-- Packed pixel values use Aseprite's RGBA layout: r | g<<8 | b<<16 | a<<24.
function C.pack(r, g, b, a)
  a = a or 255
  return (r & 255) | ((g & 255) << 8) | ((b & 255) << 16) | ((a & 255) << 24)
end

function C.unpack(v)
  return v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255
end

function C.toHex(v)
  local r, g, b = C.unpack(v)
  return string.format("#%02x%02x%02x", r, g, b)
end

function C.fromHex(s)
  if type(s) ~= "string" then return nil end
  s = s:gsub("^#", "")
  if #s ~= 6 and #s ~= 8 then return nil end
  local r, g, b = tonumber(s:sub(1, 2), 16), tonumber(s:sub(3, 4), 16), tonumber(s:sub(5, 6), 16)
  local a = #s == 8 and tonumber(s:sub(7, 8), 16) or 255
  if not (r and g and b and a) then return nil end
  return C.pack(r, g, b, a)
end

function C.fromColor(c) return C.pack(c.red, c.green, c.blue, c.alpha) end
function C.toColor(v)
  local r, g, b, a = C.unpack(v)
  return Color { r = r, g = g, b = b, a = a }
end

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
  if s <= 0 then
    local v = floor(l * 255 + 0.5)
    return v, v, v
  end
  local q = l < 0.5 and l * (1 + s) or l + s - l * s
  local p = 2 * l - q
  return floor(hue2rgb(p, q, h + 1 / 3) * 255 + 0.5),
         floor(hue2rgb(p, q, h) * 255 + 0.5),
         floor(hue2rgb(p, q, h - 1 / 3) * 255 + 0.5)
end

C.rgb2hsl, C.hsl2rgb = rgb2hsl, hsl2rgb

local function rotateHue(h, target, deg)
  local diff = ((target - h + 540) % 360) - 180
  if abs(diff) < deg then return target end
  return h + (diff > 0 and deg or -deg)
end

-- Shade a colour by brightness factor k (1 = unchanged). With hueShift the
-- shadows drift toward cool blue-violet and highlights toward warm yellow,
-- the way pixel artists build ramps instead of just mixing in black.
local shadeCache = {}
function C.shade(v, k, hueShift)
  if k == 1 then return v end
  local key = v .. ":" .. k .. (hueShift and "h" or "")
  local hit = shadeCache[key]
  if hit then return hit end
  local r, g, b, a = C.unpack(v)
  local h, s, l = rgb2hsl(r, g, b)
  if k < 1 then
    local t = 1 - k
    l = l * k
    if hueShift and s > 0.05 then
      h = rotateHue(h, 245, t * 28)
      s = min(1, s * (1 + t * 0.2))
    end
  else
    local t = k - 1
    l = l + (1 - l) * t * 0.9
    if hueShift and s > 0.05 then
      h = rotateHue(h, 55, t * 40)
      s = s * (1 - t * 0.15)
    end
  end
  l = max(0, min(1, l))
  local nr, ng, nb = hsl2rgb(h, s, l)
  local out = C.pack(nr, ng, nb, a)
  shadeCache[key] = out
  return out
end

-- Nearest palette colour (redmean distance; cheap and perceptually decent).
function C.nearest(v, list)
  local r, g, b = C.unpack(v)
  local best, bestD = list[1], math.huge
  for i = 1, #list do
    local c = list[i]
    local r2, g2, b2 = C.unpack(c)
    local rm = (r + r2) / 2
    local dr, dg, db = r - r2, g - g2, b - b2
    local d = (2 + rm / 256) * dr * dr + 4 * dg * dg + (2 + (255 - rm) / 256) * db * db
    if d < bestD then best, bestD = c, d end
  end
  return best
end

return C
