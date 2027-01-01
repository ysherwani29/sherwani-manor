// Geometry shared by the native cutaways. Each floor has its own seed, mesh batches
// and transform stack. Plan coordinates are in feet with Z up until packing.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {deflateRawSync} from 'node:zlib';

const path = name => new URL(name, import.meta.url);
export const plans = JSON.parse(execFileSync(
    'python3',
    [
      '-B', '-c',
      'import build_floorplan as fp, json; print(json.dumps(dict(width=fp.W, depth=fp.D, parlor=fp.PARLOR, bedroom=fp.BEDROOM, top=fp.TOP)))'
    ],
    {cwd: fileURLToPath(path('../floorplan/')), encoding: 'utf8'}));
export const {width: W, depth: D} = plans;
const pi = Math.PI, sn = Math.sin, cs = Math.cos, min = Math.min, max = Math.max;
export const tint = (c, k) =>
    (min(255, (c >> 16) * k) << 16) + (min(255, ((c >> 8) & 255) * k) << 8) + (min(255, (c & 255) * k) | 0);
export const plaster = 0xf4ecd9, trim = 0xfff8e6, sage = 0xabb1a4, walnut = 0x75492f, espresso = 0x4c3026,
      brass = 0xd6a357, cream = 0xeee0c5, stone = 0xf4e8d9, black = 0x28232a, glass = 0x8ba5bc, plum = 0x65384f,
      red = 0x8d3036;

export function createGeometry() {
  let seed = 4;
  const reseed = value => { seed = value };
  const random = () => ((seed = (Math.imul(1664525, seed) + 1013904223) >>> 0) / 4294967296);
  // Batch the surfaces that change together. Each batch becomes one native mesh.
  const batches = new Map();
  let room, mesh;
  function batch(kind = 'fixed', side = null) {
    const key = [room, kind, side].join('/');
    if (!batches.has(key)) batches.set(key, {room, kind, side, triangles: []});
    mesh = batches.get(key).triangles;
  }
  function bothHeights(side, build) {
    for (const full of [false, true]) {
      batch(full ? 'wall' : 'cut', side);
      build(full);
    }
  }
  function selectRoom(id) { room = id; mesh = null; }

  // Primitive geometry. Angles are in the floor plane. The local +y side faces the room.
  let tf = [1, 0, 0, 0, 0];
  function at(x, y, z, a, f) {
    const t = tf, [c, s, X, Y, Z] = tf, A = cs(a), B = sn(a);
    tf = [c * A - s * B, s * A + c * B, X + c * x - s * y, Y + s * x + c * y, Z + z];
    f();
    tf = t;
  }
  function P(x, y, z) {
    const [c, s, X, Y, Z] = tf;
    return [X + c * x - s * y, Y + s * x + c * y, Z + z]
  }
  function face(poly, col, k) {
    if (!k) {
      const [a, b, d] = poly, x = b[0] - a[0], y = b[1] - a[1], z = b[2] - a[2], u = d[0] - a[0], v = d[1] - a[1],
                   w = d[2] - a[2];
      const X = y * w - z * v, Y = z * u - x * w, Z = x * v - y * u, L = Math.sqrt(X * X + Y * Y + Z * Z) || 1;
      k = .836 + (.171 * Z - .083 * X - .056 * Y) / L;
    }

    for (let i = 1; i < poly.length - 1; i++) mesh.push([poly[0], poly[i], poly[i + 1], col, k])
  }
  function join(lo, hi, c) {
    for (let i = 0; i < lo.length; i++) {
      const j = (i + 1) % lo.length;
      face([lo[i], lo[j], hi[j], hi[i]], c)
    }
  }
  function box(x, y, z, w, d, h, c) {
    const a = x - w / 2, b = y - d / 2, A = x + w / 2, B = y + d / 2;
    const ring = u => [P(a, b, u), P(A, b, u), P(A, B, u), P(a, B, u)];
    const lo = ring(z), hi = ring(z + h);
    join(lo, hi, c);
    face(hi, c);
    face(lo.reverse(), c)
  }
  function slab(x, y, u, v, z, h, c) {
    box((x + u) / 2, (y + v) / 2, z, u - x, v - y, h, c)
  }
  function rr(x, y, z, w, d, h, r, c, bevel = 0, n = 4) {
    r = min(w / 2 - .001, d / 2 - .001, r);
    let ring = (lev, b) => {
      const arr = [];
      for (let i = 0; i < 4; i++) {
        const X = x + (i === 0 || i === 3 ? 1 : -1) * (w / 2 - r), Y = y + (i < 2 ? 1 : -1) * (d / 2 - r);
        for (let j = 0; j <= n; j++) {
          let a = (i + j / n) * pi / 2;
          arr.push(P(X + (r - b) * cs(a), Y + (r - b) * sn(a), lev))
        }
      }
      return arr
    };
    let e = min(bevel, r * .95, h * .44), lo = ring(z, e), hi = ring(z + h, e);
    if (e) {
      let l = ring(z + e, 0), u = ring(z + h - e, 0);
      join(lo, l, c);
      join(l, u, c);
      join(u, hi, c)
    } else
      join(lo, hi, c);
    face(hi, c);
    face(lo.reverse(), c)
  }
  function disc(x, y, z, r, h, c, r2 = r, n = 20) {
    const ring = (u, R) =>
        Array.from({length: n}, (_, i) => P(x + R * cs(i * 2 * pi / n), y + R * sn(i * 2 * pi / n), u));
    const lo = ring(z, r), hi = ring(z + h, r2);
    join(lo, hi, c);
    face(hi, c);
    face(lo.reverse(), c)
  }
  function rod(x, y, z, X, Y, Z, r, c, n = 7) {
    const u = X - x, v = Y - y, w = Z - z, L = Math.hypot(u, v, w) || 1, M = Math.hypot(u, v);
    const a = M ? -v / M : 1, b = M ? u / M : 0;
    const ring = (p, q, s) => Array.from({length: n}, (_, i) => {
      let A = r * cs(i * pi * 2 / n), B = r * sn(i * pi * 2 / n);
      return P(p + a * A - w * b * B / L, q + b * A + w * a * B / L, s + M * B / L)
    });
    const lo = ring(x, y, z), hi = ring(X, Y, Z);
    join(lo, hi, c);
    face(hi, c);
    face(lo.reverse(), c)
  }
  function ball(x, y, z, r, c, ry = r, rz = r, n = 10) {
    let last;
    for (let i = 0; i <= 6; i++) {
      const a = pi * i / 6 - pi / 2,
            l = Array.from(
                {length: n},
                (_, j) =>
                    P(x + r * cs(a) * cs(j * pi * 2 / n), y + ry * cs(a) * sn(j * pi * 2 / n), z + rz * sn(a)));
      if (last) join(last, l, c);
      last = l
    }
  }
  function rectTrim(x0, x1, y, z0, z1, r, c) {
    for (const x of [x0, x1]) box(x, y, z0, r, .055, z1 - z0, c);
    for (const z of [z0, z1]) box((x0 + x1) / 2, y, z, x1 - x0, .055, r, c)
  }

  function windowPane(x, y, a, w, h, sill, curtains = false, cols = 3, rows = 4) {
    at(x, y, 0, a, () => {
      if (sill > 0) box(0, -.16, 0, w, .32, sill, plaster);
      box(0, -.19, sill, w, .07, h, glass);
      for (let i = 0; i <= cols; i++)
        box(-w / 2 + w * i / cols, -.08, sill, i % cols === 0 ? .145 : .054, .17, h, trim);
      for (let j = 0; j <= rows; j++) box(0, -.06, sill + h * j / rows, w, .15, j % rows === 0 ? .12 : .046, trim);
      box(0, 0, sill, w + .24, .43, .125, trim);
      if (curtains) {
        rod(-w / 2 - .54, .26, h + sill + .3, w / 2 + .54, .26, h + sill + .3, .038, brass);
        for (const k of [-1, 1])
          for (let i = 0; i < 7; i++) {
            const X = (w / 2 - .46 + i * .16) * k;
            rod(X + k * .1, .35 + cs(i * 3) * .038, .1, X, .3 + cs(i * 3) * .045, h + sill + .29, .132,
                tint(0xe1c9a7, .93 + .095 * random()), 9)
          }
      }
    })
  }
  function cabinet(x, y, a, w, h, d = 1.98, wood = cream, n = 2, cap = true) {
    at(x, y, 0, a, () => {
      box(0, 0, 0, w - .14, d - .16, .27, tint(wood, .64));
      box(0, 0, .22, w, d, h - .26, wood);
      for (let k = 0; k < n; k++) {
        let b = w / n, u = -w * .5 + b * (k + .5);
        box(u, d / 2, .27, b - .05, .11, h - .355, tint(wood, 1.04));
        rectTrim(u - b / 2 + .14, u + b / 2 - .14, d / 2 + .069, .43, h - .27, .06, tint(wood, 1.12));
        ball(u + (k % 2 ? -1 : 1) * (b * .5 - .23), d / 2 + .131, min(h - .39, 3.46), .076, brass)
      }
      if (cap) box(0, 0, h - .075, w + .113, d + .198, .143, stone)
    })
  }

  // Clip planks to the room boundary. Split long boards so the baked contact shadows
  // can vary along their length. All the rooms use a common herringbone origin.
  function floor(x0, y0, x1, y1, check = 0, dark = 0x2b262e, light = 0xf9efe2) {
    const cut = (p, i, edge, sign) => {
      const out = [];
      let a = p[p.length - 1];
      if (!a) return out;
      for (const b of p) {
        let l = (a[i] - edge) * sign, h = (b[i] - edge) * sign;
        if (l * h < 0) {
          const f = l / (l - h);
          out.push([a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f])
        }
        if (h >= 0) out.push(b);
        a = b
      }
      return out
    };
    slab(x0, y0, x1, y1, -.54, .535, check ? 0x72635c : 0x9e7656);
    const scale = (check ? check : .45) * Math.SQRT1_2, n = check ? 1 : 6;
    const tile = (u, v, w, h, col) => {
      let A = (u - v) * scale, B = (u + v) * scale;
      if (A > x1 + 3 || A < x0 - 3 || B > y1 || B < y0 - 4) return;
      const s = check ? .006 : .007;

      const count = check ? 1 : 5;
      for (let k = 0; k < count; k++) {
        const x = u + s + (w > 1 ? (w - 2 * s) * k / count : 0), y = v + s + (h > 1 ? (h - 2 * s) * k / count : 0);
        const X = x + (w - 2 * s) / (w > 1 ? count : 1), Y = y + (h - 2 * s) / (h > 1 ? count : 1);
        let p = [[x, y], [X, y], [X, Y], [x, Y]].map(([a, b]) => [(a - b) * scale, (a + b) * scale]);
        for (const [i, v, k] of [[0, x0, 1], [0, x1, -1], [1, y0, 1], [1, y1, -1]]) p = cut(p, i, v, k);
        if (p.length >= 3) face(p.map(t => P(t[0], t[1], 0)), col, 1)
      }
    };
    if (check) {
      for (let i = 0; i < 80; i++)
        for (let j = -32; j < 65; j++) tile(i, j, 1, 1, (i + j) % 2 ? dark : light)
    } else
      for (let a = -12; a < 14; a++)
        for (let b = -64; b < 72; b++) {
          const u = n * a + b, v = n * a - b;
          tile(u, v, n, 1, tint(0xcfa67e, .96 + .12 * random()));
          tile(u + n, v, 1, n, tint(0xc69c75, .93 + .13 * random()))
        }
  }

  // Sample the fraction of the sky occluded by nearby surfaces at each floor vertex.
  // The app can switch to a flat palette when the furnishings are hidden.
  function floorLight() {
    const scale = 14, w = Math.ceil(W * scale) + 1, h = Math.ceil(D * scale) + 1;
    const shadow = new Uint8Array(w * h), total = new Uint8Array(w * h);
    const casts = [...batches.values()].filter(b => ['fixed', 'furniture', 'feeder', 'cut'].includes(b.kind));
    function project([x, y, z], dx, dy) {
      return [(x + dx * z) * scale, (y + dy * z) * scale]
    }
    function stamp([X, Y], [U, V], [A, B]) {
      const u = U - X, v = V - Y, a = A - X, b = B - Y, det = u * b - v * a;
      if (det <= 1e-7) return;
      const x0 = max(0, Math.ceil(min(X, U, A))), x1 = min(w - 1, Math.floor(max(X, U, A)));
      const y0 = max(0, Math.ceil(min(Y, V, B))), y1 = min(h - 1, Math.floor(max(Y, V, B)));
      for (let y = y0; y <= y1; y++) {
        let s = (x0 - X) * b - (y - Y) * a, t = (y - Y) * u - (x0 - X) * v;
        for (let x = x0, i = y * w + x0; x <= x1; x++, i++, s += b, t -= v) {
          if (s >= 0 && t >= 0 && s + t <= det) shadow[i] = 1;
        }
      }
    }
    const samples = 36;
    for (let i = 0; i < samples; i++) {
      const r = .59 * Math.sqrt((i + .5) / samples), dx = cs(i * 2.4) * r, dy = sn(i * 2.4) * r;
      shadow.fill(0);
      for (const group of casts)
        for (const [a, b, c] of group.triangles) {
          if (min(a[2], b[2], c[2]) > 4 || max(a[2], b[2], c[2]) < .01) continue;
          stamp(project(a, dx, dy), project(b, dx, dy), project(c, dx, dy));
        }
      for (let j = 0; j < total.length; j++) total[j] += shadow[j];
    }
    return (x, y) => 1 - .34 * total[Math.round(y * scale) * w + Math.round(x * scale)] / samples;
  }

  function save(name, doorOrigin) {
    const brightness = floorLight();
    const colors = [...new Set([...batches.values()].flatMap(b => b.triangles.map(t => t[3])))].sort((a, b) => a - b);
    const rows = new Map(colors.map((c, i) => [c, (i + .5) / colors.length]));
    const base64 = values => Buffer.from(values.buffer).toString('base64');

    // Float32 position and UV (light level, swatch), UInt16 triangle indices.
    // Switch from the plan's Z-up axes to RealityKit's Y-up axes and reverse winding.
    function pack({room, kind, side, triangles}) {
      const vertices = [], indices = [], seen = new Map(), lo = [Infinity, Infinity, Infinity], hi = lo.map(x => -x);
      function vertex([x, y, z], color, k) {
        if (kind === 'floor' && z === 0) k = brightness(x, y);
        // The foot of a wall and the underside of upholstery receive less skylight.
        if (k < .99 && kind !== 'floor') k *= .87 + .13 * min(1, max(0, z) / 4.5);
        const values = [x, z, y].map(n => Math.round(n * 10000) / 10000);
        const key = [...values, Math.round(255 * min(k, 1)), color].join('/');
        if (seen.has(key)) return seen.get(key);
        for (let i = 0; i < 3; i++) {
          lo[i] = min(lo[i], values[i]);
          hi[i] = max(hi[i], values[i])
        }
        const id = seen.size;
        seen.set(key, id);
        vertices.push(...values, (min(1, k) * 127 + .5) / 128, rows.get(color));
        return id;
      }
      for (const [a, b, c, col, k] of triangles) {
        const i = vertex(a, col, k), j = vertex(c, col, k), l = vertex(b, col, k);
        if (i !== j && i !== l && j !== l) indices.push(i, j, l);
      }
      assert(vertices.every(Number.isFinite) && seen.size <= 65536 && indices.length > 0, room + ' ' + kind);
      const origin = kind === 'door' ? doorOrigin : [0, 0, 0];
      return {
        room,
        kind,
        side,
        origin,
        lo,
        hi,
        vertices: base64(new Float32Array(vertices)),
        indices: base64(new Uint16Array(indices))
      };
    }

    const parts = [...batches.values()].map(pack);
    const output = deflateRawSync(JSON.stringify({colors, parts}), {level: 9});
    writeFileSync(path('../../app/SherwaniManor/Resources/' + name + '.deflate'), output);
    console.log(name, parts.length + ' meshes, ' + colors.length + ' swatches, ' + output.length + ' bytes');
  }

  return {selectRoom, batch, bothHeights, at, P, face, box, slab, rr, disc, rod, ball,
          rectTrim, windowPane, cabinet, random, reseed, floor, save};
}
