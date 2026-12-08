-- Small vector / transform helpers for Poly 3D. World space is right-handed
-- and Y-up (x right, y up, z towards the viewer = "front"), the same as .obj,
-- so exports need no axis conversion (Unity flips X itself on import).
local M = {}
local sqrt, sin, cos, rad, abs = math.sqrt, math.sin, math.cos, math.rad, math.abs

function M.v(x, y, z) return { x or 0, y or 0, z or 0 } end
function M.add(a, b) return { a[1] + b[1], a[2] + b[2], a[3] + b[3] } end
function M.sub(a, b) return { a[1] - b[1], a[2] - b[2], a[3] - b[3] } end
function M.mul(a, s) return { a[1] * s, a[2] * s, a[3] * s } end
function M.dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
function M.cross(a, b)
  return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end
function M.len(a) return sqrt(a[1] * a[1] + a[2] * a[2] + a[3] * a[3]) end
function M.norm(a)
  local l = M.len(a)
  if l < 1e-12 then return { 0, 1, 0 } end
  return { a[1] / l, a[2] / l, a[3] / l }
end
function M.lerp(a, b, t) return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t } end
function M.copy(a) return { a[1], a[2], a[3] } end
function M.eq(a, b, eps)
  eps = eps or 1e-6
  return abs(a[1] - b[1]) < eps and abs(a[2] - b[2]) < eps and abs(a[3] - b[3]) < eps
end

-- Rotation matrix (3x3, row-major) from Euler degrees, applied X then Y then Z.
function M.rotMatrix(r)
  local x, y, z = rad(r[1] or 0), rad(r[2] or 0), rad(r[3] or 0)
  local cx, sx, cy, sy, cz, sz = cos(x), sin(x), cos(y), sin(y), cos(z), sin(z)
  -- Rz * Ry * Rx
  return {
    cz * cy, cz * sy * sx - sz * cx, cz * sy * cx + sz * sx,
    sz * cy, sz * sy * sx + cz * cx, sz * sy * cx - cz * sx,
    -sy,     cy * sx,                cy * cx,
  }
end

function M.mulMat(m, p)
  return {
    m[1] * p[1] + m[2] * p[2] + m[3] * p[3],
    m[4] * p[1] + m[5] * p[2] + m[6] * p[3],
    m[7] * p[1] + m[8] * p[2] + m[9] * p[3],
  }
end

-- Rotate p around axis (unit vector) by angle (radians) – Rodrigues.
function M.rotateAxis(p, axis, ang)
  local c, s = cos(ang), sin(ang)
  local d = M.dot(axis, p)
  local cr = M.cross(axis, p)
  return {
    p[1] * c + cr[1] * s + axis[1] * d * (1 - c),
    p[2] * c + cr[2] * s + axis[2] * d * (1 - c),
    p[3] * c + cr[3] * s + axis[3] * d * (1 - c),
  }
end

function M.round(v, step)
  step = step or 1
  return math.floor(v / step + 0.5) * step
end

-- Newell normal of a polygon given as list of points.
function M.polyNormal(pts)
  local nx, ny, nz = 0, 0, 0
  local n = #pts
  for i = 1, n do
    local a, b = pts[i], pts[i % n + 1]
    nx = nx + (a[2] - b[2]) * (a[3] + b[3])
    ny = ny + (a[3] - b[3]) * (a[1] + b[1])
    nz = nz + (a[1] - b[1]) * (a[2] + b[2])
  end
  return M.norm({ nx, ny, nz })
end

function M.centroid(pts)
  local c = { 0, 0, 0 }
  for _, p in ipairs(pts) do c[1], c[2], c[3] = c[1] + p[1], c[2] + p[2], c[3] + p[3] end
  local n = math.max(1, #pts)
  return { c[1] / n, c[2] / n, c[3] / n }
end

-- Ray / triangle (Möller–Trumbore). Returns t, u, v or nil.
function M.rayTri(o, d, a, b, c)
  local e1 = { b[1] - a[1], b[2] - a[2], b[3] - a[3] }
  local e2 = { c[1] - a[1], c[2] - a[2], c[3] - a[3] }
  local p = M.cross(d, e2)
  local det = M.dot(e1, p)
  if abs(det) < 1e-12 then return nil end
  local inv = 1 / det
  local s = { o[1] - a[1], o[2] - a[2], o[3] - a[3] }
  local u = M.dot(s, p) * inv
  if u < -1e-6 or u > 1 + 1e-6 then return nil end
  local q = M.cross(s, e1)
  local v = M.dot(d, q) * inv
  if v < -1e-6 or u + v > 1 + 1e-6 then return nil end
  local t = M.dot(e2, q) * inv
  if t <= 1e-6 then return nil end
  return t, u, v
end

return M
