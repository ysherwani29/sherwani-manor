// Builds the furnished cutaways the app shows when a floor is chosen: one .deflate file per floor in
// app/SherwaniManor/Resources. Floors, walls, doors and windows come from the plan in
// design/floorplan/build_floorplan.py. The furniture is listed here, room by room.
//
//   node design/house3d/build_interiors.mjs
//
// Coordinates are the plan's: feet, x from the stair-side wall, y from the rear wall, z up from the
// finished floor.
import {D, W, black, brass, cream, createGeometry, espresso, glass, plans, plaster, plum, red, sage, stone, tint, trim, walnut} from './interior_geometry.mjs';

const PI = Math.PI;
const SILL = 0.75;             // the height walls are cut to between the viewer and the room
const DOOR = 7, CASED = 8;     // heads of doorways and cased openings
const HALF = 0.21;             // half a partition
const OUTER = 0.4;             // how much of an outside wall is drawn
const blue = 0x6f8fa6, rug = 0xd9c7ae, linen = 0xf2eadc, leaf = 0x6c8f5f, steel = 0xc9cdd0, tile = 0xdfe6e4;

const FLOORS = [
  {plan: plans.parlor, file: 'Parlor3D', ceiling: 10, window: [2.3, 8.1]},
  {plan: plans.bedroom, file: 'SecondFloor3D', ceiling: 9, window: [2.3, 7.9]},
  {plan: plans.top, file: 'ThirdFloor3D', ceiling: 8.5, window: [2.3, 7.3]},
];

const ROOM_IDS = {
  'Kitchen': 'kitchen', 'Powder Room': 'powder_room', 'Dining Room': 'dining_room', 'Entry Hallway': 'entry_hall',
  'Living Room': 'living_room', 'Vestibule': 'vestibule', 'Guest En-suite': 'bath_2', 'Guest Bedroom': 'guest_bedroom',
  'Hallway': 'hall_2', 'Primary\nEn-suite': 'primary_bath', 'Primary Closet': 'primary_closet',
  'Primary Bedroom': 'primary_bedroom', 'Bathroom': 'bath_3', 'Office': 'office', 'Landing': 'hall_3',
  'Laundry': 'laundry', 'Playroom': 'playroom', 'Studio': 'studio',
  // Spaces the app does not list belong to the hall they open off.
  'Entry Closet': 'entry_hall', 'Hall Closet': 'hall_2', 'Roof Stair': 'hall_3',
};
const TILED = new Set(['powder_room', 'vestibule', 'bath_2', 'primary_bath', 'bath_3', 'laundry']);

// The breakfast nook is a corner of the Kitchen that the app can show by itself.
const NOOK = {x0: 17, y0: 30, x1: W, y1: D};
const KITCHEN = [[10.5, 22], [W, 22], [W, 30], [17, 30], [17, D], [7, D], [7, 26], [10.5, 26]];

// --- Shell ----------------------------------------------------------------------------------

/** The rectangles that fill a polygon whose edges all run along x or y. */
function rectangles(points) {
  const ys = [...new Set(points.map(p => p[1]))].sort((a, b) => a - b);
  const out = [];
  for (let i = 0; i + 1 < ys.length; i++) {
    const mid = (ys[i] + ys[i + 1]) / 2;
    const xs = points.flatMap(([x, y], k) => {
      const [u, v] = points[(k + 1) % points.length];
      return x === u && (y > mid) !== (v > mid) ? [x] : [];
    }).sort((a, b) => a - b);
    for (let k = 0; k + 1 < xs.length; k += 2) out.push([xs[k], ys[i], xs[k + 1], ys[i + 1]]);
  }
  return out;
}

const area = points => points.reduce((sum, [x, y], i) => {
  const [u, v] = points[(i + 1) % points.length];
  return sum + x * v - u * y;
}, 0);

/** A polygon's edges, each with the side of the room it is on. */
function edges(points) {
  const ring = area(points) > 0 ? points : [...points].reverse();
  const n = ring.length;
  const turn = i => {
    const [a, b, c] = [ring[(i + n - 1) % n], ring[i], ring[(i + 1) % n]];
    return (b[0] - a[0]) * (c[1] - b[1]) - (b[1] - a[1]) * (c[0] - b[0]);
  };
  const plain = i => {
    const [[x, y], [u, v]] = [ring[i % n], ring[(i + 1) % n]];
    return y === v ? (u > x ? 'rear' : 'street') : (v > y ? 'far' : 'stairs');
  };
  return ring.map((a, i) => {
    const b = ring[(i + 1) % n];
    let side = plain(i);
    // The walls that meet at an inside corner can hide either wing, so they stand only when both are clear.
    const other = turn(i) < 0 ? plain(i + n - 1) : turn((i + 1) % n) < 0 ? plain(i + 1) : null;
    const pair = other && {rearfar: 'rearFar', farrear: 'rearFar', rearstairs: 'rearStairs', stairsrear: 'rearStairs',
                           streetstairs: 'streetStairs', stairsstreet: 'streetStairs'}[side + other];
    return {a, b, wall: side, side: pair ?? side};
  });
}

/** Doorways and windows on the line `at`, as [from, to, sill, head]. */
function holes(floor, axis, at) {
  const plan = floor.plan, out = [];
  for (const [key, head] of [['doors', DOOR], ['sliders', DOOR], ['openings', DOOR], ['cased', CASED]])
    for (const d of plan[key] ?? [])
      if (d[0] === axis && Math.abs(d[1] - at) < .01) out.push([d[2], d[3], 0, head]);
  if (axis === 'h' && (at === 0 || at === D))
    for (const [side, from, to] of plan.windows)
      if ((side === 'rear') === (at === 0)) out.push([from, to, ...floor.window]);
  return out;
}

function shell(g, floor, room, points, openEdges = []) {
  const paint = TILED.has(room) ? tile : plaster;
  for (const {a, b, wall, side} of edges(points)) {
    const axis = a[0] === b[0] ? 'v' : 'h', at = axis === 'v' ? a[0] : a[1];
    const [lo, hi] = axis === 'v' ? [Math.min(a[1], b[1]), Math.max(a[1], b[1])] : [Math.min(a[0], b[0]), Math.max(a[0], b[0])];
    if (openEdges.some(e => e[0] === axis && e[1] === at && e[2] <= lo && e[3] >= hi)) continue;
    const outside = at === 0 || at === (axis === 'v' ? W : D);
    const outward = wall === 'far' || wall === 'street' ? 1 : -1;
    // An outside wall stands beyond the floor; a partition takes its half of the line between two rooms.
    const [near, far] = outside ? [at, at + outward * OUTER] : [at - outward * HALF, at];
    const piece = (p, q, z0, z1, colour) => {
      if (q - p < .01 || z1 - z0 < .01) return;
      const [u, v] = near < far ? [near, far] : [far, near];
      axis === 'v' ? g.slab(u, p, v, q, z0, z1 - z0, colour) : g.slab(p, u, q, v, z0, z1 - z0, colour);
    };
    const gaps = holes(floor, axis, at).map(([p, q, s, h]) => [Math.max(p, lo), Math.min(q, hi), s, h])
        .filter(([p, q]) => q > p).sort((x, y) => x[0] - y[0]);
    g.bothHeights(side, full => {
      const top = full ? floor.ceiling : SILL;
      let cursor = lo;
      for (const [p, q, sill, head] of gaps) {
        piece(cursor, p, 0, top, paint);
        if (sill) piece(p, q, 0, Math.min(sill, top), paint);
        if (full) piece(p, q, head, top, paint);
        cursor = q;
      }
      piece(cursor, hi, 0, top, paint);
      if (!full) return;
      for (const [p, q, sill, head] of gaps) {
        const mid = (p + q) / 2, width = q - p;
        if (sill) {
          // windowPane's +y side faces the room.
          g.at(mid, at, 0, at === 0 ? 0 : PI, () => g.at(0, 0, sill, 0, () => g.windowPane(0, 0, 0, width, head - sill, 0)));
        } else {
          for (const end of [p, q]) {
            const inner = near - outward * .04;
            axis === 'v' ? g.box(inner, end, 0, .1, .3, head + .15, trim) : g.box(end, inner, 0, .3, .1, head + .15, trim);
          }
          const inner = near - outward * .04;
          axis === 'v' ? g.box(inner, mid, head, .1, width + .3, .3, trim) : g.box(mid, inner, head, width + .3, .1, .3, trim);
        }
      }
    });
  }
}

function floors(g, room, points) {
  g.batch('floor');
  for (const r of rectangles(points)) g.floor(...r, TILED.has(room) ? 1 : 0, 0xb9c2c1, 0xf4f2ec);
}

// --- Furniture ------------------------------------------------------------------------------
// Each piece is drawn around (x, y), turned by `a`; its front faces +y before turning.

function furniture(g) {
  const legs = (w, d, h, colour, r = .09) => {
    for (const x of [-1, 1]) for (const y of [-1, 1]) g.box(x * (w / 2 - .2), y * (d / 2 - .2), 0, r * 2, r * 2, h, colour);
  };
  const place = build => (x, y, a, ...rest) => g.at(x, y, 0, a, () => build(...rest));
  return {
    carpet: (x0, y0, x1, y1, colour = rug) => {
      g.slab(x0, y0, x1, y1, .005, .05, tint(colour, .9));
      g.slab(x0 + .3, y0 + .3, x1 - .3, y1 - .3, .055, .02, colour);
    },
    sofa: place((w = 7, colour = sage) => {
      g.rr(0, 0, .35, w, 3, 1.05, .3, colour, .1);
      g.rr(0, -1.2, .35, w, .75, 2.35, .3, tint(colour, .94), .1);
      for (const s of [-1, 1]) g.rr(s * (w / 2 - .35), 0, .35, .7, 3, 1.75, .3, tint(colour, .97), .1);
      const n = Math.round(w / 2.6);
      for (let i = 0; i < n; i++) g.rr(-w / 2 + .8 + (w - 1.6) * (i + .5) / n, .2, 1.35, (w - 1.7) / n, 2.1, .4, .2, tint(colour, 1.06), .1);
      for (const s of [-1, 1]) g.rr(s * (w / 2 - 1.3), -.6, 1.7, 1.2, .45, 1, .2, cream, .12);
    }),
    armchair: place((colour = plum) => {
      g.rr(0, 0, .45, 2.8, 2.7, .95, .4, colour, .1);
      g.rr(0, -1, .45, 2.8, .7, 2.3, .35, tint(colour, .94), .1);
      for (const s of [-1, 1]) g.rr(s * 1.15, 0, .45, .5, 2.6, 1.5, .25, tint(colour, .97), .1);
    }),
    table: place((w, d, h = 2.45, colour = walnut) => {
      legs(w, d, h, tint(colour, .85));
      g.rr(0, 0, h, w, d, .17, .15, colour, .04);
    }),
    roundTable: place((r, h = 2.45, colour = walnut) => {
      g.disc(0, 0, 0, r * .5, .12, tint(colour, .8));
      g.disc(0, 0, .1, .16, h - .1, tint(colour, .85));
      g.disc(0, 0, h, r, .15, colour, r, 32);
    }),
    chair: place((colour = espresso, seat = cream) => {
      legs(1.5, 1.5, 1.5, colour, .06);
      g.rr(0, 0, 1.45, 1.5, 1.5, .2, .2, seat, .06);
      for (const s of [-1, 1]) g.box(s * .6, -.68, 1.5, .1, .1, 1.5, colour);
      g.rr(0, -.68, 2.35, 1.4, .12, .65, .05, colour);
    }),
    stool: place((h = 2.1, colour = walnut) => {
      for (const x of [-.4, .4]) for (const y of [-.4, .4]) g.rod(x * 1.3, y * 1.3, 0, x, y, h, .05, black);
      g.disc(0, 0, h, .62, .15, colour);
    }),
    bed: place((w, l = 6.7, cover = blue, frame = walnut) => {
      g.rr(0, 0, .45, w + .3, l + .3, .5, .1, frame, .04);
      g.rr(0, -l / 2 - .1, .2, w + .4, .3, 3.5, .1, tint(frame, .92), .05);
      g.rr(0, 0, .95, w, l, .85, .25, linen, .1);
      g.rr(0, .9, 1.3, w + .12, l - 1.7, .58, .25, cover, .12);
      const n = w > 4.5 ? 2 : 1;
      for (let i = 0; i < n; i++) g.rr((i - (n - 1) / 2) * w / 2, -l / 2 + .95, 1.75, w / n - .5, 1.3, .45, .3, 0xffffff, .18);
    }),
    nightstand: place((colour = walnut) => {
      g.rr(0, 0, .1, 1.7, 1.5, 1.9, .06, colour, .03);
      g.ball(0, .8, 1.2, .07, brass);
      g.disc(0, 0, 2, .25, .1, brass);
      g.rod(0, 0, 2.1, 0, 0, 2.7, .04, brass);
      g.disc(0, 0, 2.7, .48, .65, cream, .34);
    }),
    shelves: place((w, h = 7, colour = cream) => {
      g.box(0, -.45, 0, w, .1, h, tint(colour, .9));
      for (const s of [-1, 1]) g.box(s * (w / 2 - .05), 0, 0, .1, 1, h, colour);
      const rows = Math.round(h / 1.35);
      for (let i = 0; i <= rows; i++) g.box(0, 0, (h - .1) * i / rows, w, 1, .1, colour);
      for (let i = 0; i < rows; i++)
        for (let x = -w / 2 + .25; x < w / 2 - .35; x += .16 + .1 * g.random()) {
          if (g.random() < .3) continue;
          const tone = [red, blue, sage, plum, brass, espresso][Math.floor(g.random() * 6)];
          g.box(x, -.05, (h - .1) * i / rows + .1, .13, .62, .75 + .25 * g.random(), tone);
        }
    }),
    desk: place((w = 5, colour = walnut) => {
      legs(w, 2.5, 2.35, black, .06);
      g.rr(0, 0, 2.35, w, 2.5, .14, .08, colour, .03);
      g.rr(0, -.6, 2.5, .8, .5, .06, .04, steel);
      g.box(0, -.65, 2.55, .12, .1, .45, steel);
      g.rr(0, -.6, 2.9, 2.5, .1, 1.35, .05, black);
      g.rr(0, .4, 2.5, 1.4, .5, .05, .05, trim);
    }),
    plant: place((h = 4) => {
      g.disc(0, 0, 0, .42, 1, stone, .55);
      for (let i = 0; i < 9; i++) {
        const t = i * 2.4, r = .35 + .3 * (i % 3) / 2;
        g.rod(0, 0, .9, r * Math.cos(t), r * Math.sin(t), h * (.6 + .1 * (i % 4)), .035, leaf, 5);
        g.ball(r * Math.cos(t), r * Math.sin(t), h * (.6 + .1 * (i % 4)), .42, tint(leaf, .9 + .05 * (i % 4)), .42, .3, 8);
      }
    }),
    wardrobe: (x, y, a, w, h = 7.2, d = 2, colour = cream) => g.cabinet(x, y, a, w, h, d, colour, Math.max(2, Math.round(w / 1.7)), false),
    lamp: place((h = 5.2) => {
      g.disc(0, 0, 0, .5, .08, black);
      g.rod(0, 0, .05, 0, 0, h, .045, black);
      g.disc(0, 0, h - .2, .75, .9, cream, .5);
    }),
    toyBlocks: place(() => {
      for (const [x, y, z, c] of [[0, 0, 0, red], [.6, .1, 0, blue], [.3, .05, .5, brass], [-.6, .4, 0, sage], [.1, .9, 0, plum]])
        g.box(x, y, z + .05, .5, .5, .5, c);
    }),
  };
}

/** A hanging light: a cord from the ceiling and a shade. */
function hanging(g, x, y, z, ceiling, r = .7, colour = brass) {
  g.rod(x, y, z + .6, x, y, ceiling - .05, .03, black, 5);
  g.disc(x, y, ceiling - .12, .28, .1, colour);
  g.disc(x, y, z, r, .6, colour, r * .35);
  g.ball(x, y, z + .05, r * .35, 0xfff3cf);
}

function toilet(g, x, y, a) {
  g.at(x, y, 0, a, () => {
    g.rr(0, .32, 1.2, 1.5, .6, 1.4, .1, trim, .05);
    g.rr(0, 1.2, 0, .8, 1.3, 1.2, .35, trim, .05);
    g.rr(0, 1.3, 1.2, 1.15, 1.6, .2, .5, 0xffffff, .05);
  });
}

function vanity(g, x, y, a, w, basins = 1) {
  g.cabinet(x, y, a, w, 2.8, 1.8, sage, 2 * basins);
  g.at(x, y, 0, a, () => {
    for (let i = 0; i < basins; i++) {
      const u = (i - (basins - 1) / 2) * w / 2;
      g.disc(u, .1, 2.86, .62, .06, 0xffffff);
      g.rod(u, -.6, 2.85, u, -.6, 3.5, .05, brass);
      g.rod(u, -.6, 3.5, u, -.15, 3.45, .05, brass);
    }
  });
}

function shower(g, x0, y0, x1, y1, glassX) {
  g.slab(x0, y0, x1, y1, .005, .2, tint(tile, .92));
  g.slab(glassX - .04, y0, glassX + .04, y1, .2, 2.4, glass);
}

function stairs(g, [x0, y0, x1, y1], from, to, up = true) {
  const n = 14;
  for (let i = 0; i < n; i++) {
    const t = up ? i : n - 1 - i, a = y1 - (y1 - y0) * (i + 1) / n, b = y1 - (y1 - y0) * i / n;
    const h = from + (to - from) * (t + 1) / n;
    g.slab(x0, a, x1, b, Math.min(.01, h), Math.max(.05, h), walnut);
    g.slab(x0 + .5, a, x1 - .5, b + .02, Math.min(.01, h), Math.max(.07, h + .03), plum);
  }
}

// --- The rooms ------------------------------------------------------------------------------

function parlorFloor(g, f, ceiling) {
  // Living Room: a fireplace on the far wall with the TV over it, which lowers on its mount.
  g.selectRoom('living_room');
  g.bothHeights('far', full => {
    const [x0, y0, x1, y1] = [22.9, 3.6, W, 9.4], [, b0, , b1] = [22.9, 5, 23.5, 8];
    const top = full ? ceiling : SILL;
    g.slab(x0, y0, x1, b0, 0, top, plaster);
    g.slab(x0, b1, x1, y1, 0, top, plaster);
    g.slab(23.5, b0, x1, b1, 0, Math.min(2.8, top), black);
    if (full) {
      g.slab(x0, b0, x1, b1, 2.8, top - 2.8, plaster);
      g.slab(22.4, 3.9, 22.9, 9.1, 4.3, .3, stone);
      g.slab(22.7, 4.5, 22.9, 5, 0, 4.3, stone);
      g.slab(22.7, 8, 22.9, 8.5, 0, 4.3, stone);
    }
  });
  g.batch('tv');
  g.rr(22.6, 6.5, 4.95, .22, 4.9, 2.7, .06, black, .03);
  g.batch('furniture');
  f.carpet(11.4, 2.6, 20.6, 10.4);
  f.sofa(12.4, 6.5, -PI / 2, 7.4);
  f.armchair(16.6, 10.9, PI, plum);
  f.armchair(19.6, 2.2, 0, blue);
  f.table(16.6, 6.5, 0, 2.4, 4.2, 1.35);
  f.shelves(.55, 7.2, -PI / 2, 5.4, 3.2);
  f.table(5.2, 5.6, PI / 2, 5, 2.6, 2.4);
  f.chair(3.2, 5.6, -PI / 2);
  f.chair(7.2, 5.6, PI / 2);
  f.plant(1.3, 11.6, 0, 4.6);
  f.lamp(10.8, 11.6, 0);
  g.batch('furniture', 'stairs');
  g.at(.55, 7.2, 3.2, -PI / 2, () => g.box(0, 0, 0, 5.4, 1, 3.6, cream));
  g.batch('pendant');
  hanging(g, 16.6, 6.5, 7.4, ceiling, 1.1);

  g.selectRoom('dining_room');
  g.batch('furniture');
  f.carpet(13.4, 14.8, 22, 20.6, 0xc9b6a0);
  f.table(17.7, 17.7, 0, 6.4, 3.3);
  for (const x of [15.7, 17.7, 19.7]) { f.chair(x, 15.5, 0); f.chair(x, 19.9, PI); }
  g.cabinet(22.9, 17.7, PI / 2, 5, 3, 1.5, walnut, 3);
  g.batch('feeder');     // the cat's automatic feeder, in the corner by the hall
  g.rr(11.0, 20.9, 0, 1.1, 1.1, 1.7, .25, trim, .08);
  g.disc(11.0, 20.0, 0, .45, .2, steel);
  g.batch('pendant');
  hanging(g, 17.7, 17.7, 5.6, ceiling, 1);

  g.selectRoom('kitchen');
  g.batch('fixed');
  g.cabinet(11.6, 34.8, PI, 8.8, 3, 2.1, cream, 5);
  g.rr(12, 34.9, 3.02, 1.7, 1.2, .06, .1, steel);
  g.rod(12, 35.6, 3, 12, 35.6, 4.3, .06, brass);
  g.rod(12, 35.6, 4.3, 12, 34.9, 4.2, .06, brass);
  g.cabinet(22.9, 23.4, PI / 2, 2.1, 3, 2.1, cream, 1);
  g.cabinet(22.9, 28.4, PI / 2, 2.2, 3, 2.1, cream, 1);
  g.rr(22.8, 25.9, 0, 2.3, 2.6, 3.05, .05, steel, .03);
  for (const [x, y] of [[22.4, 25.3], [22.4, 26.5], [23.3, 25.3], [23.3, 26.5]]) g.disc(x, y, 3.06, .36, .05, black);
  g.rr(8.55, 27.6, 0, 2.5, 2.3, 6.3, .05, steel, .03);
  g.rr(15.1, 27.6, 0, 5.6, 2.4, 2.9, .05, sage, .02);
  g.rr(15.1, 27.6, 2.9, 6, 2.9, .17, .08, stone, .03);
  // The robot vacuum's dock, against the closet wall, and the robot in front of it.
  g.rr(10.95, 23.9, 0, .5, 1.2, 1.1, .05, trim, .03);
  g.batch('matic');
  g.rr(11.85, 23.9, .05, 1.1, 1, .7, .2, 0xffffff, .08);
  g.batch('furniture');
  for (const x of [13.4, 15.1, 16.8]) f.stool(x, 29.6, 0);
  g.batch('pendant');
  for (const x of [13.5, 16.7]) hanging(g, x, 27.6, 6, ceiling, .55);

  g.selectRoom('nook');
  g.batch('furniture');
  f.roundTable(20.5, 33, 0, 1.9);
  for (const [dx, dy, a] of [[0, -2.3, 0], [0, 2.2, PI], [-2.3, 0, -PI / 2], [2.3, 0, PI / 2]]) f.chair(20.5 + dx, 33 + dy, a);
  f.plant(23.1, 35.1, 0, 3.6);
  g.batch('pendant');
  hanging(g, 20.5, 33, 5.8, ceiling, .8);

  g.selectRoom('entry_hall');
  g.batch('fixed');
  stairs(g, [.1, 14.8, 3.2, 26.6], 0, 8.2);
  g.slab(3.2, 14.8, 3.35, 26.6, 0, 1, trim);
  g.cabinet(9.85, 24, PI / 2, 3.3, 6.5, 1, cream, 2, false);
  g.batch('furniture');
  f.carpet(4.1, 16.4, 6.3, 28.6, 0x9c5d57);

  g.selectRoom('powder_room');
  g.batch('fixed');
  vanity(g, 10.9, 14.3, PI / 2, 2);
  toilet(g, 11.7, 16.6, PI / 2);

  g.selectRoom('vestibule');
  g.batch('furniture');
  g.rr(.75, 32.5, 0, 1.3, 4.2, 1.5, .05, walnut, .03);
  g.rr(.75, 32.5, 1.5, 1.3, 4.2, .25, .1, sage, .08);
  f.carpet(2.6, 32.4, 5.8, 35.2, 0x77706a);
  // The front door, hung on its left jamb: its own coordinates start at the hinge.
  g.batch('door');
  const [from, to] = frontDoor().slice(2, 4), w = to - from;
  g.slab(0, .02, w, .18, .02, DOOR - .04, espresso);
  for (const [z, h] of [[.5, 2.2], [3.2, 3.2]]) g.slab(.45, -.03, w - .45, .02, z, h, tint(espresso, 1.25));
  g.ball(w - .3, -.14, 3.2, .11, brass);
}

const frontDoor = () => plans.parlor.doors.find(d => d[0] === 'h' && d[1] === D);

function secondFloor(g, f, ceiling) {
  g.selectRoom('primary_bedroom');
  g.batch('furniture');
  f.carpet(1.6, 2.2, 11.4, 10.2);
  f.bed(3.9, 6.2, -PI / 2, 6.3, 6.7, blue);
  f.nightstand(1.2, 1.9, -PI / 2);
  f.nightstand(1.2, 10.5, -PI / 2);
  g.cabinet(13.4, 11.9, PI, 4, 3, 1.6, walnut, 3);
  f.armchair(13.4, 2.6, PI / 4, sage);
  g.batch('ceiling');
  hanging(g, 7.6, 6.2, 6.6, ceiling, 1);

  g.selectRoom('primary_bath');
  g.batch('fixed');
  vanity(g, 18.5, 6.2, PI, 4.2, 2);
  shower(g, 21, 3.6, W, 7.2, 21);
  toilet(g, 23.9, 1.6, PI / 2);

  g.selectRoom('primary_closet');
  g.batch('fixed');
  f.wardrobe(22.9, 10.3, PI / 2, 5);
  g.batch('furniture');
  g.rr(19, 10.3, 0, 1.6, 3, 1.5, .1, cream, .08);

  g.selectRoom('guest_bedroom');
  g.batch('furniture');
  f.carpet(12, 23.5, 22, 32.5, 0xb9c6cc);
  f.bed(20.4, 27.4, PI / 2, 5, 6.7, sage);
  f.nightstand(22.9, 23.8, PI / 2);
  f.nightstand(22.9, 31, PI / 2);
  f.shelves(3.2, 30.8, 0, 4.4, 4);
  f.armchair(3, 33.6, -PI / 2, blue);
  f.desk(12.1, 34.5, PI, 4.6);
  f.chair(12.1, 32.6, 0);
  g.batch('ceiling');
  hanging(g, 14.6, 27.4, 6.6, ceiling, .9);

  g.selectRoom('bath_2');
  g.batch('fixed');
  toilet(g, 14.3, 13.3, 0);
  vanity(g, 17.5, 14.2, 0, 2.6);
  shower(g, 20.6, 13.3, W, 18.7, 20.6);
  g.batch('furniture');
  g.rr(17.6, 17.4, .02, 2.6, 1.5, .09, .2, blue);

  g.selectRoom('hall_2');
  g.batch('fixed');
  stairs(g, [.1, 14.8, 3.2, 26.6], 0, 7.6);
  g.slab(3.2, 14.8, 3.35, 26.6, 0, 1, trim);
  g.cabinet(11.6, 16, PI / 2, 5, 6.5, 1.2, cream, 3, false);
  g.batch('furniture');
  f.carpet(4.4, 15.4, 7.2, 28.6, 0x9c5d57);
  g.cabinet(8.1, 27.3, PI / 2, 2.8, 2.7, 1, walnut, 2);
}

function thirdFloor(g, f, ceiling) {
  g.selectRoom('playroom');
  g.batch('furniture');
  f.carpet(2.6, 3, 10.4, 10, 0xd7c9a3);
  f.roundTable(6.5, 6.4, 0, 1.5, 1.7, cream);
  for (const a of [0, PI / 2, PI, -PI / 2]) f.stool(6.5 + 2.2 * Math.sin(a), 6.4 + 2.2 * Math.cos(a), 0, 1, red);
  f.shelves(.6, 7.4, -PI / 2, 6, 3.4);
  f.toyBlocks(9.8, 9, 0);
  g.batch('ceiling');
  hanging(g, 6.5, 6.4, 6.2, ceiling, .9);

  g.selectRoom('studio');
  g.batch('furniture');
  f.carpet(15.4, 4.6, 22.2, 10.4, 0xb0a79b);
  f.desk(18.6, 1.9, 0, 5.6);
  f.chair(18.6, 4.2, PI);
  f.sofa(22.3, 8, PI / 2, 6, plum);
  f.plant(14.3, 11.8, 0, 4.4);
  g.batch('ceiling');
  hanging(g, 18.5, 7.4, 6.2, ceiling, .8);

  g.selectRoom('laundry');
  g.batch('fixed');
  for (const x of [9.45, 11.65]) {
    g.rr(x, 14.3, 0, 2.05, 2, 3.1, .08, trim, .03);
    g.disc(x, 14.3, 3.1, .5, .04, steel);
  }

  g.selectRoom('bath_3');
  g.batch('fixed');
  vanity(g, 16, 14.2, 0, 2.8);
  toilet(g, 19.4, 13.3, 0);
  shower(g, 20.6, 13.3, W, 18.7, 20.6);

  g.selectRoom('office');
  g.batch('furniture');
  f.carpet(12.4, 22.4, 21.6, 32.6, 0xbfae98);
  f.desk(17, 26.6, 0, 6);
  f.chair(17, 29, PI, black, black);
  f.sofa(4.4, 34.2, PI, 6.4, blue);
  f.table(4.4, 30.8, 0, 3.4, 1.8, 1.4);
  f.plant(23, 35, 0, 4.6);
  f.shelves(23.4, 24.8, PI / 2, 7, 3.2);
  g.batch('furniture', 'far');
  g.at(23.4, 24.8, 3.2, PI / 2, () => g.box(0, 0, 0, 7, 1, 3.8, cream));
  g.batch('ceiling');
  hanging(g, 17, 29, 6.3, ceiling, .8);

  g.selectRoom('hall_3');
  g.batch('fixed');
  g.slab(3.2, 14.8, 3.35, 26.6, 0, 3, trim);                       // the rail round the stair coming up
  g.slab(.1, 14.8, 3.2, 26.6, .005, .05, tint(walnut, .6));
  stairs(g, [8.3, 19.4, 10.3, 26.6], 0, 7.6);
  g.batch('furniture');                                            // the litter robot, by the stair
  g.rr(6.9, 14.4, 0, 1.7, 1.7, .8, .3, trim, .08);
  g.ball(6.9, 14.4, 1.7, 1, steel, .95, 1, 16);
  g.disc(6.9, 15.2, 1.3, .45, .2, black);
}

// --------------------------------------------------------------------------------------------

const ROOMS = {parlor: parlorFloor, bedroom: secondFloor, top: thirdFloor};
for (const floor of FLOORS) {
  const g = createGeometry();
  for (const [name, , points] of floor.plan.rooms) {
    const room = ROOM_IDS[name];
    g.selectRoom(room);
    if (room === 'kitchen') {
      const open = [['h', NOOK.y0, NOOK.x0, NOOK.x1], ['v', NOOK.x0, NOOK.y0, NOOK.y1]];
      const nook = [[NOOK.x0, NOOK.y0], [NOOK.x1, NOOK.y0], [NOOK.x1, NOOK.y1], [NOOK.x0, NOOK.y1]];
      floors(g, room, KITCHEN);
      shell(g, floor, room, KITCHEN, open);
      g.selectRoom('nook');
      floors(g, 'nook', nook);
      shell(g, floor, 'nook', nook, open);
    } else {
      floors(g, room, points);
      shell(g, floor, room, points);
    }
  }
  ROOMS[floor.plan.id](g, furniture(g), floor.ceiling);
  g.save(floor.file, [frontDoor()[2], 0, D]);
}
