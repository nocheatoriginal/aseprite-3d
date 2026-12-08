// Small texture-painting helpers that emit Aseprite MCP `draw` ops.
export function hash(x, y, s = 1) {
  let h = (x * 374761393 + y * 668265263 + s * 144665) | 0;
  h = Math.imul(h ^ (h >>> 13), 1274126177);
  return ((h ^ (h >>> 16)) >>> 0) / 4294967295;
}
export const rect = (r, color, inset = 0) => r && r.w - 2 * inset > 0 && r.h - 2 * inset > 0
  ? [{ kind: "rect", color, fill: color, rect: { x: r.x + inset, y: r.y + inset, width: r.w - 2 * inset, height: r.h - 2 * inset } }] : [];
export const box = (x, y, w, h, color, fill) => w > 0 && h > 0
  ? [{ kind: "rect", color, ...(fill !== false ? { fill: fill || color } : {}), rect: { x, y, width: w, height: h } }] : [];
export const line = (x0, y0, x1, y1, color) => [{ kind: "line", color, from: { x: x0, y: y0 }, to: { x: x1, y: y1 } }];
export const border = (r, color) => r ? [{ kind: "rect", color, rect: { x: r.x, y: r.y, width: r.w, height: r.h } }] : [];
// random speckles of `colors` covering `density` of the rect
export function speckle(r, colors, density = 0.15, seed = 1) {
  if (!r) return [];
  const pts = [];
  for (let y = r.y; y < r.y + r.h; y++) for (let x = r.x; x < r.x + r.w; x++) {
    const h = hash(x, y, seed);
    if (h < density) pts.push({ x, y, color: colors[Math.floor(hash(y, x, seed + 7) * colors.length)] });
  }
  return pts.length ? [{ kind: "pixels", points: pts }] : [];
}
// horizontal lines every `step` px
export function hlines(r, color, step, offset = 0) {
  if (!r) return [];
  const out = [];
  for (let y = r.y + offset; y < r.y + r.h; y += step) out.push(...line(r.x, y, r.x + r.w - 1, y, color));
  return out;
}
export function vlines(r, color, step, offset = 0) {
  if (!r) return [];
  const out = [];
  for (let x = r.x + offset; x < r.x + r.w; x += step) out.push(...line(x, r.y, x, r.y + r.h - 1, color));
  return out;
}
// brick / tile pattern
export function bricks(r, mortar, bw = 4, bh = 2) {
  if (!r) return [];
  const pts = [];
  for (let y = r.y; y < r.y + r.h; y++) {
    const row = Math.floor((y - r.y) / (bh + 1));
    const isMortar = (y - r.y) % (bh + 1) === bh;
    for (let x = r.x; x < r.x + r.w; x++) {
      const off = row % 2 ? Math.floor(bw / 2) : 0;
      if (isMortar || (x - r.x + off) % (bw + 1) === bw) pts.push({ x, y, color: mortar });
    }
  }
  return pts.length ? [{ kind: "pixels", points: pts }] : [];
}
export const center = r => ({ x: r.x + Math.floor(r.w / 2), y: r.y + Math.floor(r.h / 2) });
