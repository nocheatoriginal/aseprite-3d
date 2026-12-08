// Tiny voxel sketching helper for model scripts (x right, y back->front, z up).
export class Voxels {
  constructor(w, d, h) { this.w = w; this.d = d; this.h = h; this.m = new Map(); }
  key(x, y, z) { return x + this.w * (y + this.d * z); }
  inside(x, y, z) { return x >= 0 && y >= 0 && z >= 0 && x < this.w && y < this.d && z < this.h; }
  set(x, y, z, c) { if (this.inside(x, y, z)) { if (c) this.m.set(this.key(x, y, z), c); else this.m.delete(this.key(x, y, z)); } }
  get(x, y, z) { return this.inside(x, y, z) ? this.m.get(this.key(x, y, z)) : undefined; }
  del(x, y, z) { this.set(x, y, z, null); }
  each(fn) { for (const [k, c] of this.m) { const x = k % this.w, r = (k - x) / this.w, y = r % this.d, z = (r - y) / this.d; fn(x, y, z, c); } }
  colors() { return [...new Set(this.m.values())].sort(); }
  usedHeight() { let t = -1; this.each((x, y, z) => { if (z > t) t = z; }); return t + 1; }
  // inclusive boxes; c may be a function (x,y,z) => colour|null
  box(x0, y0, z0, x1, y1, z1, c) {
    for (let z = Math.min(z0, z1); z <= Math.max(z0, z1); z++)
      for (let y = Math.min(y0, y1); y <= Math.max(y0, y1); y++)
        for (let x = Math.min(x0, x1); x <= Math.max(x0, x1); x++)
          this.set(x, y, z, typeof c === "function" ? c(x, y, z) : c);
  }
  // ellipsoid centred at (cx,cy,cz) with radii
  ellipsoid(cx, cy, cz, rx, ry, rz, c) {
    for (let z = Math.floor(cz - rz); z <= Math.ceil(cz + rz); z++)
      for (let y = Math.floor(cy - ry); y <= Math.ceil(cy + ry); y++)
        for (let x = Math.floor(cx - rx); x <= Math.ceil(cx + rx); x++) {
          const dx = (x - cx) / rx, dy = (y - cy) / ry, dz = (z - cz) / rz;
          if (dx * dx + dy * dy + dz * dz <= 1) this.set(x, y, z, typeof c === "function" ? c(x, y, z) : c);
        }
  }
  sphere(cx, cy, cz, r, c) { this.ellipsoid(cx, cy, cz, r, r, r, c); }
  // vertical cylinder from z0 to z1
  cylinder(cx, cy, r, z0, z1, c, ry = r) {
    for (let z = z0; z <= z1; z++)
      for (let y = Math.floor(cy - ry); y <= Math.ceil(cy + ry); y++)
        for (let x = Math.floor(cx - r); x <= Math.ceil(cx + r); x++) {
          const dx = (x - cx) / r, dy = (y - cy) / ry;
          if (dx * dx + dy * dy <= 1) this.set(x, y, z, typeof c === "function" ? c(x, y, z) : c);
        }
  }
  // cone narrowing upwards from radius r at z0 to 0 at z1
  cone(cx, cy, r, z0, z1, c) {
    for (let z = z0; z <= z1; z++) {
      const rr = r * (1 - (z - z0) / (z1 - z0 + 1));
      this.cylinder(cx, cy, Math.max(0.5, rr), z, z, c);
    }
  }
  // recolour existing voxels
  paint(fn) { const ch = []; this.each((x, y, z, c) => { const n = fn(x, y, z, c); if (n && n !== c) ch.push([x, y, z, n]); }); for (const [x, y, z, n] of ch) this.set(x, y, z, n); }
  mirrorX() { const ch = []; this.each((x, y, z, c) => ch.push([this.w - 1 - x, y, z, c])); for (const [x, y, z, c] of ch) if (!this.get(x, y, z)) this.set(x, y, z, c); }
}

// deterministic noise for texture variation
export function hash(x, y, z, seed = 1) {
  let h = (x * 374761393 + y * 668265263 + z * 2147483647 + seed * 144665) | 0;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967295;
}
