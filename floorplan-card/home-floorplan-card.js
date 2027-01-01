/*
 * Home Floorplan Card
 * A custom Home Assistant Lovelace card that draws a house's floor plan
 * (all three floors), shows who is in which room, and which devices are active.
 *
 * No build step and no external dependencies: copy this file to
 * /config/www/floorplan/ and register it as a JavaScript module resource.
 */

const CARD_VERSION = '0.1.0';

/* ------------------------------------------------------------------------ */
/* An invented townhouse. Draw your own here, or pass one as `layout`.      */
/* Units are feet. x runs left to right as drawn (0 = stair wall),          */
/* y runs from the rear wall (0) to the street facade (36).                 */
/* ------------------------------------------------------------------------ */

const W = 24; // interior width
const D = 36; // interior depth

export const TOWNHOUSE_LAYOUT = {
  width: W,
  depth: D,
  bounds: { minX: -1, minY: -4.6, maxX: 25, maxY: 41.2 },
  floors: [
    {
      id: 'first',
      name: 'First floor',
      short: '1',
      rooms: [
        { id: 'living_room', name: 'Living', label: [12, 8.5],
          points: [[0, 0], [W, 0], [W, 13], [0, 13]] },
        { id: 'hall', name: 'Hall', label: [5.2, 20],
          points: [[0, 13], [7, 13], [7, 30], [0, 30]] },
        { id: 'powder_room', name: 'Powder', label: [9.5, 15.5],
          points: [[7, 13], [12, 13], [12, 18], [7, 18]] },
        { id: 'dining_room', name: 'Dining', label: [17.5, 17.5],
          points: [[12, 13], [W, 13], [W, 22], [7, 22], [7, 18], [12, 18]] },
        { id: 'kitchen', name: 'Kitchen', label: [15.5, 29],
          points: [[7, 22], [W, 22], [W, D], [7, D]] },
        { id: 'foyer', name: 'Foyer', label: [3.5, 32.6],
          points: [[0, 30], [7, 30], [7, D], [0, D]] },
      ],
      outdoor: [
        { id: 'deck', name: 'Deck', label: [14, -1.8],
          points: [[8, -3.6], [20, -3.6], [20, 0], [8, 0]] },
        { id: 'stoop', name: 'Stoop', label: [4, 39.2],
          points: [[1.5, D], [6.5, D], [6.5, 40.8], [1.5, 40.8]] },
      ],
      stairs: [[0, 14, 3.2, 14]],
      windows: { rear: [[3, 7], [8.5, 12.5]], front: [[10, 13.5], [18, 22]] },
      doors: { rear: [[14.5, 17.5]], front: [[2.5, 5.5]] },
    },
    {
      id: 'second',
      name: 'Second floor',
      short: '2',
      rooms: [
        { id: 'primary_bedroom', name: 'Primary bedroom', label: [8, 6.5],
          points: [[0, 0], [16, 0], [16, 13], [0, 13]] },
        { id: 'primary_bathroom', name: 'Primary bath', label: [20, 3.8],
          points: [[16, 0], [W, 0], [W, 7.5], [16, 7.5]] },
        { id: 'primary_closet', name: 'Closet', label: [20, 10.3],
          points: [[16, 7.5], [W, 7.5], [W, 13], [16, 13]] },
        { id: 'hall_2', name: 'Hall', label: [6.2, 21],
          points: [[0, 13], [12.5, 13], [12.5, 19], [9, 19], [9, 30], [0, 30]] },
        { id: 'bathroom_2', name: 'Bath', label: [18.2, 16],
          points: [[12.5, 13], [W, 13], [W, 19], [12.5, 19]] },
        { id: 'bedroom_2', name: 'Bedroom 2', label: [16.5, 28],
          points: [[9, 19], [W, 19], [W, D], [0, D], [0, 30], [9, 30]] },
      ],
      outdoor: [],
      stairs: [[0, 14, 3.2, 14]],
      windows: { rear: [[3, 6.5], [9.5, 13], [18.5, 21]], front: [[3, 6.5], [10.3, 13.8], [17.5, 21]] },
      doors: { rear: [], front: [] },
    },
    {
      id: 'third',
      name: 'Third floor',
      short: '3',
      rooms: [
        { id: 'play_room', name: 'Play room', label: [6.5, 6.5],
          points: [[0, 0], [13, 0], [13, 13], [0, 13]] },
        { id: 'studio', name: 'Studio', label: [18.5, 6.5],
          points: [[13, 0], [W, 0], [W, 13], [13, 13]] },
        { id: 'hall_3', name: 'Hall', label: [5.7, 20],
          points: [[0, 13], [8, 13], [8, 27], [0, 27]] },
        { id: 'laundry_room', name: 'Laundry', label: [10.5, 16],
          points: [[8, 13], [13, 13], [13, 19], [8, 19]] },
        { id: 'bathroom_3', name: 'Bath', label: [18.5, 16],
          points: [[13, 13], [W, 13], [W, 19], [13, 19]] },
        { id: 'stairwell', name: 'Stair', label: [9.3, 23], minor: true,
          points: [[8, 19], [10.6, 19], [10.6, 27], [8, 27]] },
        { id: 'office', name: 'Office', label: [15, 29],
          points: [[10.6, 19], [W, 19], [W, D], [0, D], [0, 27], [10.6, 27]] },
      ],
      outdoor: [],
      stairs: [[0, 14, 3.2, 11]],
      windows: { rear: [[3, 6.5], [16.5, 20]], front: [[3, 6.5], [10.3, 13.8], [17.5, 21]] },
      doors: { rear: [], front: [] },
    },
  ],
};

/* ------------------------------------------------------------------------ */
/* Icons: simple 24x24 stroke glyphs so the card has no icon dependency.    */
/* ------------------------------------------------------------------------ */

const GLYPHS = {
  light: '<path d="M8.5 14.5a6 6 0 1 1 7 0V17h-7z"/><path d="M9.5 20h5"/>',
  lock: '<rect x="5.5" y="10.5" width="13" height="9.5" rx="2"/><path d="M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5"/>',
  camera: '<rect x="3" y="7.5" width="12.5" height="9" rx="2"/><path d="M15.5 11 21 8v8l-5.5-3z"/>',
  doorbell: '<rect x="7" y="3" width="10" height="18" rx="3.5"/><circle cx="12" cy="15" r="2.3"/><circle cx="12" cy="8" r=".8"/>',
  vacuum: '<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="3"/><path d="M12 3.5v3"/>',
  cover: '<path d="M4.5 4.5h15"/><path d="M6 4.5v11h12v-11"/><path d="M6 9h12M6 12.5h12"/><path d="M12 15.5v4"/>',
  presence: '<circle cx="12" cy="12" r="1.8"/><path d="M8 8a5.6 5.6 0 0 0 0 8M16 8a5.6 5.6 0 0 1 0 8M5 5a10 10 0 0 0 0 14M19 5a10 10 0 0 1 0 14"/>',
  speaker: '<rect x="6.5" y="3" width="11" height="18" rx="2.5"/><circle cx="12" cy="14" r="3"/><circle cx="12" cy="7.5" r=".8"/>',
  climate: '<path d="M10 14.5V5a2 2 0 0 1 4 0v9.5a4 4 0 1 1-4 0z"/>',
  sensor: '<circle cx="12" cy="12" r="7.5"/><path d="M12 8v4l2.5 2"/>',
};
GLYPHS.switch = GLYPHS.light;
GLYPHS.fan = '<circle cx="12" cy="12" r="1.8"/><path d="M12 10.2C11 6 13 3.5 15.5 4.5S15 9.5 12 10.2zM13.8 12c4.2-1 6.7 1 5.7 3.5S14.5 15 13.8 12zM10.2 12C6 13 3.5 11 4.5 8.5S9.5 9 10.2 12z"/>';
GLYPHS.media_player = GLYPHS.speaker;
GLYPHS.binary_sensor = GLYPHS.presence;
GLYPHS.generic = '<circle cx="12" cy="12" r="5"/>';

const DOMAIN_TYPE = {
  light: 'light', switch: 'switch', lock: 'lock', camera: 'camera', vacuum: 'vacuum',
  cover: 'cover', media_player: 'media_player', climate: 'climate', fan: 'fan',
  binary_sensor: 'binary_sensor', event: 'doorbell', sensor: 'sensor',
};

const TOGGLE_TYPES = new Set(['light', 'switch', 'fan']);
const ACTIVE_STATES = new Set(['on', 'open', 'opening', 'unlocked', 'playing', 'cleaning', 'heat', 'cool', 'heating', 'cooling', 'detected', 'recording', 'streaming']);

const norm = (v) => String(v ?? '').trim().toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_|_$/g, '');
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const initials = (name) => String(name || '?').split(/\s+/).filter(Boolean).slice(0, 2).map((s) => s[0].toUpperCase()).join('');
const PALETTE = ['#2f80ed', '#e0558a', '#18a058', '#9b51e0', '#f2994a', '#00a3a3'];

function ago(ts) {
  const s = Math.max(0, Math.round((Date.now() - ts) / 1000));
  if (s < 45) return 'now';
  if (s < 3600) return `${Math.round(s / 60)}m`;
  if (s < 86400) return `${Math.round(s / 3600)}h`;
  return `${Math.round(s / 86400)}d`;
}

/* ------------------------------------------------------------------------ */

class HomeFloorplanCard extends HTMLElement {
  constructor() {
    super();
    this.attachShadow({ mode: 'open' });
    this.shadowRoot.addEventListener('click', (e) => this._onClick(e));
    this._floor = 0;
    this._mode = 'plan';
    this._cleanMode = false;
    this._selected = new Set();
    this._feed = [];
    this._prev = null;
    this._orientation = null;
    this._ro = null;
  }

  static getStubConfig() {
    return { title: 'Home' };
  }

  setConfig(config) {
    if (!config) throw new Error('Invalid configuration');
    this._config = {
      title: 'Home',
      orientation: 'auto',
      default_view: 'plan',
      default_floor: 1,
      show_sidebar: true,
      presence: {},
      people: [],
      devices: [],
      ...config,
    };
    this._layout = config.layout || TOWNHOUSE_LAYOUT;
    this._mode = this._config.default_view === '3d' ? 'stack' : 'plan';
    this._floor = Math.max(0, Math.min(this._layout.floors.length - 1, (this._config.default_floor || 1) - 1));
    this._people = (this._config.people || []).map((p, i) => ({ color: PALETTE[i % PALETTE.length], ...p }));
    this._devices = (this._config.devices || []).map((d) => ({
      ...d,
      type: d.type || DOMAIN_TYPE[String(d.entity).split('.')[0]] || 'generic',
      floorIndex: this._floorIndex(d.floor),
    }));
    this._roomIndex = new Map();
    this._layout.floors.forEach((f, fi) => f.rooms.forEach((r) => this._roomIndex.set(r.id, { ...r, floorIndex: fi })));
    this._built = false;
    if (this._hass) this._build();
  }

  set hass(hass) {
    this._hass = hass;
    if (!this._config) return;
    if (!this._built) this._build();
    this._trackChanges();
    this._update();
  }

  get hass() {
    return this._hass;
  }

  getCardSize() {
    return 14;
  }

  connectedCallback() {
    if (!this._ro && 'ResizeObserver' in window) {
      this._ro = new ResizeObserver(() => this._onResize());
      this._ro.observe(this);
    }
    clearInterval(this._tick);
    this._tick = setInterval(() => this._hass && this._update(), 15000);
  }

  disconnectedCallback() {
    if (this._ro) { this._ro.disconnect(); this._ro = null; }
    clearInterval(this._tick);
  }

  /* ---------------------------- helpers ---------------------------- */

  _floorIndex(floor) {
    if (floor == null) return 0;
    const floors = this._layout.floors;
    if (typeof floor === 'number') return Math.max(0, Math.min(floors.length - 1, floor - 1));
    const i = floors.findIndex((f) => f.id === floor || norm(f.name) === norm(floor) || f.short === String(floor));
    return i < 0 ? 0 : i;
  }

  _state(id) {
    return id && this._hass ? this._hass.states[id] : undefined;
  }

  _isOn(id) {
    const st = this._state(id);
    return !!st && ACTIVE_STATES.has(st.state);
  }

  _wantOrientation() {
    const o = this._config.orientation;
    if (o === 'portrait' || o === 'landscape') return o;
    const w = this.clientWidth || this.getBoundingClientRect().width || 800;
    return w >= 640 ? 'landscape' : 'portrait';
  }

  _onResize() {
    if (!this._built) return;
    if (this._wantOrientation() !== this._orientation) {
      this._build();
      this._update();
    } else {
      this._layoutStack();
    }
  }

  /** Map plan coordinates (feet) to SVG coordinates for the current orientation. */
  _P(x, y) {
    if (this._orientation === 'landscape') return [this._layout.bounds.maxY - y, x];
    return [x, y];
  }

  _viewBox() {
    const b = this._layout.bounds;
    if (this._orientation === 'landscape') return [0, b.minX, b.maxY - b.minY, b.maxX - b.minX];
    return [b.minX, b.minY, b.maxX - b.minX, b.maxY - b.minY];
  }

  _pts(points) {
    return points.map(([x, y]) => this._P(x, y).map((n) => n.toFixed(2)).join(',')).join(' ');
  }

  _box(x, y, w, h) {
    return this._pts([[x, y], [x + w, y], [x + w, y + h], [x, y + h]]);
  }

  /** Which room is a person in, based on their area sensor (Bermuda, ESPresense, etc.). */
  _personRoom(p) {
    const st = this._state(p.entity);
    const home = !st || st.state === 'home' || this._roomFromValue(st.state);
    if (!home) return { status: 'away', label: st ? (st.state === 'not_home' ? 'Away' : st.state) : 'Away' };
    const area = this._state(p.area || p.room_sensor);
    const room = area ? this._roomFromValue(area.state) : (st ? this._roomFromValue(st.state) : null);
    if (room) return { status: 'room', room, label: room.name };
    return { status: 'home', label: 'Home' };
  }

  _roomFromValue(value) {
    const v = norm(value);
    if (!v || v === 'unknown' || v === 'unavailable' || v === 'not_home' || v === 'home') return null;
    for (const r of this._roomIndex.values()) {
      if (norm(r.id) === v || norm(r.name) === v || (r.aliases || []).some((a) => norm(a) === v)) return r;
    }
    const aliases = this._config.room_aliases || {};
    for (const [roomId, list] of Object.entries(aliases)) {
      if ([].concat(list).some((a) => norm(a) === v)) return this._roomIndex.get(roomId) || null;
    }
    return null;
  }

  _presenceOn(roomId) {
    const ents = [].concat(this._config.presence[roomId] || []);
    return ents.some((e) => this._isOn(e));
  }

  _deviceName(d) {
    const st = this._state(d.entity);
    return d.name || (st && st.attributes && st.attributes.friendly_name) || d.entity;
  }

  /** Normalised status of a device: cls drives the colour, text is shown in tooltips and the sidebar. */
  _deviceStatus(d) {
    const st = this._state(d.entity);
    if (!st || st.state === 'unavailable') return { cls: 'unavail', text: 'Unavailable', active: false };
    const v = st.state;
    switch (d.type) {
      case 'lock':
        if (v === 'locked') return { cls: 'ok', text: 'Locked', active: false };
        if (v === 'jammed') return { cls: 'alert', text: 'Jammed', active: true };
        if (v === 'locking' || v === 'unlocking') return { cls: 'busy', text: v[0].toUpperCase() + v.slice(1), active: true };
        return { cls: 'alert', text: 'Unlocked', active: true };
      case 'doorbell': {
        const ts = Date.parse(v);
        const ringing = (v === 'on') || (!Number.isNaN(ts) && Date.now() - ts < (d.ring_seconds || 90) * 1000);
        return ringing ? { cls: 'ring', text: 'Ringing', active: true }
          : { cls: 'idle', text: Number.isNaN(ts) ? 'Idle' : `Last ring ${ago(ts)}`, active: false };
      }
      case 'camera':
        if (d.motion && this._isOn(d.motion)) return { cls: 'motion', text: 'Motion', active: true };
        return { cls: v === 'recording' || v === 'streaming' ? 'cam' : 'idle', text: v[0].toUpperCase() + v.slice(1), active: false };
      case 'cover': {
        const pos = st.attributes && st.attributes.current_position;
        if (v === 'closed') return { cls: 'idle', text: 'Closed', active: false };
        return { cls: 'on', text: pos != null ? `Open ${pos}%` : 'Open', active: true };
      }
      case 'vacuum':
        if (v === 'error') return { cls: 'alert', text: 'Error', active: true };
        if (v === 'cleaning' || v === 'returning') return { cls: 'on', text: v === 'cleaning' ? 'Cleaning' : 'Returning', active: true };
        return { cls: 'idle', text: v[0].toUpperCase() + v.slice(1), active: false };
      default: {
        const on = ACTIVE_STATES.has(v);
        let text = v === 'on' ? 'On' : v === 'off' ? 'Off' : v;
        if (d.type === 'light' && on && st.attributes && st.attributes.brightness != null) {
          text = `On ${Math.round((st.attributes.brightness / 255) * 100)}%`;
        }
        return { cls: on ? 'on' : 'idle', text, active: on };
      }
    }
  }

  /* ---------------------------- build ---------------------------- */

  _build() {
    this._orientation = this._wantOrientation();
    const c = this._config;
    const floors = this._layout.floors;
    const hasVacuum = !!(c.vacuum && c.vacuum.entity);
    this.shadowRoot.innerHTML = `
      <style>${STYLES}</style>
      <ha-card class="${this._orientation}">
        <div class="head">
          <div class="title">${esc(c.title)}</div>
          <div class="controls">
            <div class="seg floors-seg" role="tablist" aria-label="Floor">
              ${floors.map((f, i) => `<button data-floor-tab="${i}" role="tab" title="${esc(f.name)}">${esc(f.short || i + 1)}</button>`).join('')}
            </div>
            <div class="seg" role="tablist" aria-label="View">
              <button data-mode="plan" role="tab">Plan</button>
              <button data-mode="stack" role="tab">3D</button>
            </div>
            ${hasVacuum ? '<button class="pill" data-action="clean-mode" title="Pick rooms for the vacuum">Clean rooms</button>' : ''}
          </div>
        </div>
        <div class="chips"></div>
        <div class="vacbar" hidden>
          <span class="vacmsg">Tap rooms to clean</span>
          <span class="grow"></span>
          <button class="pill" data-action="clean-cancel">Cancel</button>
          <button class="pill primary" data-action="clean-start" disabled>Start</button>
        </div>
        <div class="body ${c.show_sidebar ? 'with-side' : ''}">
          <div class="stage">
            <div class="floors">
              ${floors.map((f, i) => this._floorSvg(f, i)).join('')}
            </div>
          </div>
          ${c.show_sidebar ? `
          <aside class="side">
            <section><h3>People</h3><div class="people-list"></div></section>
            <section><h3>Security</h3><div class="security-list"></div></section>
            <section><h3>Active now</h3><div class="active-list"></div></section>
            <section><h3>Activity</h3><div class="feed"></div></section>
          </aside>` : ''}
        </div>
      </ha-card>`;
    this._built = true;
    this._layoutStack();
  }

  _floorSvg(f, i) {
    const [vx, vy, vw, vh] = this._viewBox();
    const L = this._layout;
    const line = (x1, y1, x2, y2, cls) => {
      const [a, b] = this._P(x1, y1);
      const [c2, d2] = this._P(x2, y2);
      return `<line class="${cls}" x1="${a}" y1="${b}" x2="${c2}" y2="${d2}"/>`;
    };
    const label = (r, cls = '') => {
      const [lx, ly] = this._P(...r.label);
      return `<text class="rlabel ${r.minor ? 'minor' : ''} ${cls}" data-label="${r.id}" x="${lx}" y="${ly}">${esc(r.name)}</text>`;
    };
    const devices = this._devices.map((d, di) => ({ d, di })).filter(({ d }) => d.floorIndex === i);
    return `
      <div class="floor" data-i="${i}" style="--i:${i}">
        <div class="floor-tag">${esc(f.name)}</div>
        <svg viewBox="${vx} ${vy} ${vw} ${vh}" preserveAspectRatio="xMidYMid meet" role="img" aria-label="${esc(f.name)} plan">
          <defs>
            <pattern id="hatch${i}" width="0.7" height="0.7" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
              <line x1="0" y1="0" x2="0" y2="0.7" class="hatch"/>
            </pattern>
          </defs>
          <g class="outdoor">
            ${(f.outdoor || []).map((r) => `<polygon class="out" points="${this._pts(r.points)}"/>${label(r, 'outlabel')}`).join('')}
          </g>
          <polygon class="slab" points="${this._box(-0.5, -0.5, L.width + 1, L.depth + 1)}"/>
          <g class="rooms">
            ${f.rooms.map((r) => `<polygon class="room" data-room="${r.id}" points="${this._pts(r.points)}"><title>${esc(r.name)}</title></polygon>`).join('')}
          </g>
          <g class="stairs">${(f.stairs || []).map((s) => `<polygon class="stair" fill="url(#hatch${i})" points="${this._box(...s)}"/>`).join('')}</g>
          <polygon class="shell" points="${this._box(0, 0, L.width, L.depth)}"/>
          <g class="windows">
            ${(f.windows.rear || []).map(([a, b]) => line(a, 0, b, 0, 'win')).join('')}
            ${(f.windows.front || []).map(([a, b]) => line(a, L.depth, b, L.depth, 'win')).join('')}
            ${(f.doors.rear || []).map(([a, b]) => line(a, 0, b, 0, 'door')).join('')}
            ${(f.doors.front || []).map(([a, b]) => line(a, L.depth, b, L.depth, 'door')).join('')}
          </g>
          <g class="labels">${f.rooms.map((r) => label(r)).join('')}</g>
          <g class="anon">
            ${f.rooms.map((r) => {
              const [lx, ly] = this._P(...r.label);
              return `<g class="anon-dot" data-anon="${r.id}" transform="translate(${lx} ${ly + 1.9})"><circle r="0.95"/><text y="0.05">?</text><title>Someone (unidentified)</title></g>`;
            }).join('')}
          </g>
          <g class="devices">
            ${devices.map(({ d, di }) => {
              const [x, y] = this._P(d.x, d.y);
              return `<g class="dev" data-dev="${di}" transform="translate(${x} ${y})" tabindex="0" role="button">
                <circle class="halo" r="1.6"/>
                <circle class="bg" r="0.88"/>
                <g class="glyph" transform="scale(0.06) translate(-12 -12)">${GLYPHS[d.type] || GLYPHS.generic}</g>
                <title></title>
              </g>`;
            }).join('')}
          </g>
          <g class="people">
            ${this._people.map((p, pi) => `<g class="person" data-person="${pi}">
                <circle r="1.0" style="fill:${esc(p.color)}"/>
                <text y="0.05">${esc(initials(p.name || p.entity))}</text>
                <title>${esc(p.name || p.entity)}</title>
              </g>`).join('')}
          </g>
        </svg>
      </div>`;
  }

  /** Size the 3D stacked view so all floors fit in the card. */
  _layoutStack() {
    const stage = this.shadowRoot.querySelector('.stage');
    const floorsEl = this.shadowRoot.querySelector('.floors');
    if (!stage || !floorsEl) return;
    if (this._mode !== 'stack') {
      stage.style.height = '';
      floorsEl.style.cssText = '';
      return;
    }
    const [, , vw, vh] = this._viewBox();
    const land = this._orientation === 'landscape';
    const sw = stage.clientWidth || 600;
    const w = sw * (land ? 0.74 : 0.6);
    const h = (w * vh) / vw;
    const gap = land ? w * 0.27 : w * 0.62;
    floorsEl.style.width = `${w}px`;
    floorsEl.style.height = `${h}px`;
    floorsEl.style.left = `${(sw - w) / 2}px`;
    floorsEl.style.top = '0px';
    floorsEl.style.setProperty('--gap', `${gap}px`);
    stage.style.height = `${h}px`;
    // Measure where the transformed floors actually land, then fit the stage around them.
    const s = stage.getBoundingClientRect();
    let minY = Infinity, maxY = -Infinity, minX = Infinity, maxX = -Infinity;
    stage.querySelectorAll('.floor svg').forEach((el) => {
      const r = el.getBoundingClientRect();
      minY = Math.min(minY, r.top); maxY = Math.max(maxY, r.bottom);
      minX = Math.min(minX, r.left); maxX = Math.max(maxX, r.right);
    });
    if (!Number.isFinite(minY)) return;
    const pad = 16;
    const labelRoom = 70; // floor names sit to the left of each slab
    const dx = (sw + labelRoom) / 2 - ((minX + maxX) / 2 - s.left);
    floorsEl.style.left = `${(sw - w) / 2 + dx}px`;
    floorsEl.style.top = `${pad - (minY - s.top)}px`;
    stage.style.height = `${Math.round(maxY - minY + pad * 2)}px`;
  }

  /* ---------------------------- live update ---------------------------- */

  _update() {
    const root = this.shadowRoot;
    if (!root || !this._built) return;
    const card = root.querySelector('ha-card');
    card.dataset.view = this._mode;
    card.classList.toggle('cleaning-pick', this._cleanMode);
    root.querySelectorAll('[data-floor-tab]').forEach((b) => b.classList.toggle('on', Number(b.dataset.floorTab) === this._floor));
    root.querySelectorAll('[data-mode]').forEach((b) => b.classList.toggle('on', b.dataset.mode === this._mode));
    root.querySelectorAll('.floor').forEach((el) => el.classList.toggle('active', Number(el.dataset.i) === this._floor));

    // Where is everybody?
    const locs = this._people.map((p) => this._personRoom(p));
    const byRoom = new Map();
    locs.forEach((l, pi) => {
      if (l.status !== 'room') return;
      if (!byRoom.has(l.room.id)) byRoom.set(l.room.id, []);
      byRoom.get(l.room.id).push(pi);
    });

    // Rooms
    const segments = (this._config.vacuum && this._config.vacuum.segments) || {};
    root.querySelectorAll('.room').forEach((el) => {
      const id = el.dataset.room;
      const sensed = this._presenceOn(id);
      const known = byRoom.has(id);
      el.classList.toggle('occ', sensed || known);
      el.classList.toggle('cleanable', this._cleanMode && segments[id] != null);
      el.classList.toggle('sel', this._cleanMode && this._selected.has(id));
      const anon = root.querySelector(`[data-anon="${id}"]`);
      if (anon) anon.classList.toggle('show', sensed && !known);
    });

    // People markers: each person has one marker per floor; show the one on their floor.
    const land = this._orientation === 'landscape';
    root.querySelectorAll('.person').forEach((el) => {
      const pi = Number(el.dataset.person);
      const loc = locs[pi];
      const fi = Number(el.closest('.floor').dataset.i);
      if (loc.status !== 'room' || loc.room.floorIndex !== fi) {
        el.classList.remove('show');
        return;
      }
      const group = byRoom.get(loc.room.id);
      const k = group.indexOf(pi);
      const [lx, ly] = this._P(...loc.room.label);
      const step = 2.5;
      const x = lx + (k - (group.length - 1) / 2) * step;
      const y = ly + (land ? 2.1 : 2.2);
      el.style.transform = `translate(${x}px, ${y}px)`;
      el.classList.add('show');
    });

    // Devices
    const statuses = this._devices.map((d) => this._deviceStatus(d));
    root.querySelectorAll('.dev').forEach((el) => {
      const di = Number(el.dataset.dev);
      const d = this._devices[di];
      const s = statuses[di];
      el.setAttribute('class', `dev t-${d.type} s-${s.cls} ${s.active ? 'active' : ''}`);
      el.querySelector('title').textContent = `${this._deviceName(d)}: ${s.text}`;
      el.setAttribute('aria-label', `${this._deviceName(d)}: ${s.text}`);
    });

    this._renderChips(locs, statuses);
    this._renderSide(locs, statuses);
    this._renderVacbar();
  }

  _renderChips(locs, statuses) {
    const el = this.shadowRoot.querySelector('.chips');
    const home = locs.filter((l) => l.status !== 'away').length;
    const occupied = [...this._roomIndex.keys()].filter((id) => this._presenceOn(id) || locs.some((l) => l.room && l.room.id === id)).length;
    const chips = [];
    if (this._people.length) chips.push(`<span class="chip"><b>${home}</b> of ${this._people.length} home</span>`);
    chips.push(`<span class="chip"><b>${occupied}</b> room${occupied === 1 ? '' : 's'} occupied</span>`);
    const locks = this._devices.map((d, i) => [d, statuses[i]]).filter(([d]) => d.type === 'lock');
    const open = locks.filter(([, s]) => s.cls !== 'ok');
    if (locks.length) {
      chips.push(open.length
        ? `<span class="chip warn">${esc(open.map(([d]) => this._deviceName(d)).join(', '))} unlocked</span>`
        : `<span class="chip good">All doors locked</span>`);
    }
    const lights = this._devices.filter((d, i) => (d.type === 'light' || d.type === 'switch') && statuses[i].active).length;
    chips.push(`<span class="chip"><b>${lights}</b> light${lights === 1 ? '' : 's'} on</span>`);
    const ring = this._devices.find((d, i) => d.type === 'doorbell' && statuses[i].cls === 'ring');
    if (ring) chips.push(`<span class="chip ring">${esc(this._deviceName(ring))} ringing</span>`);
    el.innerHTML = chips.join('');
  }

  _renderSide(locs, statuses) {
    const root = this.shadowRoot;
    const pl = root.querySelector('.people-list');
    if (!pl) return;
    pl.innerHTML = this._people.length ? this._people.map((p, pi) => {
      const l = locs[pi];
      const where = l.status === 'room' ? `${esc(l.room.name)} · ${esc(this._layout.floors[l.room.floorIndex].name)}` : esc(l.label);
      return `<button class="row person-row ${l.status}" data-goto-person="${pi}">
        <span class="avatar" style="background:${esc(p.color)}">${esc(initials(p.name || p.entity))}</span>
        <span class="rtext"><span class="name">${esc(p.name || p.entity)}</span><span class="sub">${where}</span></span>
      </button>`;
    }).join('') : '<div class="empty">Add people in the card config</div>';

    const sec = this._devices.map((d, i) => ({ d, i, s: statuses[i] })).filter(({ d }) => ['lock', 'doorbell', 'camera'].includes(d.type));
    root.querySelector('.security-list').innerHTML = sec.length ? sec.map(({ d, i, s }) => `
      <button class="row" data-dev-row="${i}">
        <span class="dot s-${s.cls}"></span>
        <span class="rtext"><span class="name">${esc(this._deviceName(d))}</span><span class="sub">${esc(s.text)}</span></span>
      </button>`).join('') : '<div class="empty">No locks or cameras configured</div>';

    const act = this._devices.map((d, i) => ({ d, i, s: statuses[i] }))
      .filter(({ d, s }) => s.active && !['lock', 'doorbell', 'camera'].includes(d.type));
    root.querySelector('.active-list').innerHTML = act.length ? act.map(({ d, i, s }) => `
      <button class="row" data-dev-row="${i}">
        <span class="dot s-${s.cls}"></span>
        <span class="rtext"><span class="name">${esc(this._deviceName(d))}</span><span class="sub">${esc(s.text)} · ${esc(this._layout.floors[d.floorIndex].name)}</span></span>
      </button>`).join('') : '<div class="empty">Everything is off</div>';

    root.querySelector('.feed').innerHTML = this._feed.length ? this._feed.map((f) => `
      <div class="feed-row"><span class="when">${ago(f.ts)}</span><span>${esc(f.text)}</span></div>`).join('')
      : '<div class="empty">Changes will show up here</div>';
  }

  _renderVacbar() {
    const bar = this.shadowRoot.querySelector('.vacbar');
    if (!bar) return;
    bar.hidden = !this._cleanMode;
    const btn = this.shadowRoot.querySelector('[data-action="clean-start"]');
    const n = this._selected.size;
    if (btn) {
      btn.disabled = n === 0;
      btn.textContent = n ? `Clean ${n} room${n === 1 ? '' : 's'}` : 'Start';
    }
  }

  /** Build a small activity feed by diffing the states we care about. */
  _trackChanges() {
    const watch = new Map();
    this._devices.forEach((d) => watch.set(d.entity, { kind: 'device', d }));
    this._people.forEach((p) => {
      watch.set(p.entity, { kind: 'person', p });
      if (p.area) watch.set(p.area, { kind: 'area', p });
    });
    const now = {};
    for (const id of watch.keys()) now[id] = this._state(id) ? this._state(id).state : undefined;
    if (this._prev) {
      for (const [id, info] of watch) {
        const before = this._prev[id];
        const after = now[id];
        if (before === undefined || before === after) continue;
        const text = this._describeChange(info, before, after);
        if (text) this._feed.unshift({ ts: Date.now(), text });
      }
      this._feed = this._feed.slice(0, this._config.feed_size || 8);
    }
    this._prev = now;
  }

  _describeChange(info, before, after) {
    if (info.kind === 'person') {
      const name = info.p.name || info.p.entity;
      if (after === 'home') return `${name} arrived home`;
      if (before === 'home') return `${name} left`;
      return null;
    }
    if (info.kind === 'area') {
      const room = this._roomFromValue(after);
      return room ? `${info.p.name || info.p.entity} moved to ${room.name}` : null;
    }
    const d = info.d;
    const name = this._deviceName(d);
    switch (d.type) {
      case 'lock': return `${name} ${after}`;
      case 'doorbell': return Number.isNaN(Date.parse(after)) && after !== 'on' ? null : `${name} rang`;
      case 'vacuum': return `Vacuum ${after}`;
      case 'cover': return after === 'open' || after === 'closed' ? `${name} ${after}` : null;
      case 'camera': return null;
      default: return after === 'on' || after === 'off' ? `${name} turned ${after}` : null;
    }
  }

  /* ---------------------------- interaction ---------------------------- */

  _onClick(e) {
    const path = e.composedPath();
    const find = (pred) => path.find((n) => n instanceof Element && pred(n));

    const action = find((n) => n.dataset && n.dataset.action);
    if (action) return this._doAction(action.dataset.action);

    const tab = find((n) => n.dataset && n.dataset.floorTab != null);
    if (tab) { this._floor = Number(tab.dataset.floorTab); this._mode = 'plan'; this._layoutStack(); return this._update(); }

    const mode = find((n) => n.dataset && n.dataset.mode);
    if (mode) { this._mode = mode.dataset.mode; this._layoutStack(); return this._update(); }

    const dev = find((n) => n.dataset && (n.dataset.dev != null || n.dataset.devRow != null));
    if (dev) return this._tapDevice(this._devices[Number(dev.dataset.dev ?? dev.dataset.devRow)]);

    const person = find((n) => n.dataset && n.dataset.gotoPerson != null);
    if (person) {
      const l = this._personRoom(this._people[Number(person.dataset.gotoPerson)]);
      if (l.status === 'room') { this._floor = l.room.floorIndex; this._mode = 'plan'; this._layoutStack(); this._update(); }
      else this._moreInfo(this._people[Number(person.dataset.gotoPerson)].entity);
      return;
    }

    const room = find((n) => n.dataset && n.dataset.room);
    if (room && this._cleanMode) {
      const id = room.dataset.room;
      const segs = (this._config.vacuum && this._config.vacuum.segments) || {};
      if (segs[id] == null) return;
      if (this._selected.has(id)) this._selected.delete(id); else this._selected.add(id);
      return this._update();
    }

    if (this._mode === 'stack') {
      const floor = find((n) => n.classList && n.classList.contains('floor'));
      if (floor) { this._floor = Number(floor.dataset.i); this._mode = 'plan'; this._layoutStack(); this._update(); }
    }
  }

  _doAction(action) {
    if (action === 'clean-mode') {
      this._cleanMode = !this._cleanMode;
      this._selected.clear();
      if (this._cleanMode) {
        const segs = this._config.vacuum.segments || {};
        const first = Object.keys(segs).map((id) => this._roomIndex.get(id)).find(Boolean);
        if (first) this._floor = first.floorIndex;
        this._mode = 'plan';
        this._layoutStack();
      }
    } else if (action === 'clean-cancel') {
      this._cleanMode = false;
      this._selected.clear();
    } else if (action === 'clean-start') {
      const segs = this._config.vacuum.segments || {};
      const ids = [...this._selected].map((id) => segs[id]).filter((s) => s != null);
      if (ids.length) {
        this._hass.callService('vacuum', 'send_command', {
          entity_id: this._config.vacuum.entity,
          command: 'app_segment_clean',
          params: [{ segments: ids, repeat: this._config.vacuum.repeat || 1 }],
        });
      }
      this._cleanMode = false;
      this._selected.clear();
    }
    this._update();
  }

  _tapDevice(d) {
    if (!d) return;
    const tap = d.tap_action || (TOGGLE_TYPES.has(d.type) ? 'toggle' : 'more-info');
    if (tap === 'toggle') {
      this._hass.callService('homeassistant', 'toggle', { entity_id: d.entity });
    } else if (tap === 'none') {
      // nothing
    } else {
      this._moreInfo(d.type === 'doorbell' && d.camera ? d.camera : d.entity);
    }
  }

  _moreInfo(entityId) {
    this.dispatchEvent(new CustomEvent('hass-more-info', { detail: { entityId }, bubbles: true, composed: true }));
  }
}

/* ------------------------------------------------------------------------ */

const STYLES = `
  :host {
    --fp-text: var(--primary-text-color, #1d2230);
    --fp-muted: var(--secondary-text-color, #6b7280);
    --fp-bg: var(--ha-card-background, var(--card-background-color, #ffffff));
    --fp-floor: var(--secondary-background-color, #f3f4f6);
    --fp-line: var(--divider-color, rgba(0,0,0,.12));
    --fp-wall: var(--fp-wall-color, #3b4252);
    --fp-accent: var(--primary-color, #2f80ed);
    --fp-occ: var(--fp-occupied-color, rgba(47,128,237,.22));
    --fp-occ-edge: var(--fp-occupied-edge, rgba(47,128,237,.75));
    --fp-on: #f5a524;
    --fp-ok: #16a34a;
    --fp-alert: #e5484d;
    --fp-ring: #8b5cf6;
    --fp-idle: #8a93a6;
    display: block;
  }
  * { box-sizing: border-box; }
  ha-card {
    display: block; overflow: hidden; container-type: inline-size;
    background: var(--fp-bg); color: var(--fp-text);
    border-radius: var(--ha-card-border-radius, 14px);
    font-family: var(--paper-font-body1_-_font-family, var(--primary-font-family, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif));
  }
  .head { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; justify-content: space-between; padding: 14px 16px 6px; }
  .title { font-size: 1.25rem; font-weight: 600; letter-spacing: -.01em; }
  .controls { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; }
  .seg { display: inline-flex; background: var(--fp-floor); border-radius: 999px; padding: 3px; }
  .seg button, .pill {
    font: inherit; font-size: .85rem; border: 0; cursor: pointer; color: var(--fp-text);
    background: transparent; border-radius: 999px; padding: 5px 12px; min-width: 34px;
  }
  .seg button.on { background: var(--fp-bg); box-shadow: 0 1px 3px rgba(0,0,0,.15); font-weight: 600; }
  .pill { background: var(--fp-floor); }
  .pill.primary { background: var(--fp-accent); color: #fff; font-weight: 600; }
  .pill:disabled { opacity: .5; cursor: default; }
  ha-card.cleaning-pick [data-action="clean-mode"] { background: var(--fp-accent); color: #fff; }

  .chips { display: flex; flex-wrap: wrap; gap: 6px; padding: 4px 16px 10px; }
  .chip { font-size: .8rem; padding: 4px 10px; border-radius: 999px; background: var(--fp-floor); color: var(--fp-muted); }
  .chip b { color: var(--fp-text); }
  .chip.good { color: var(--fp-ok); }
  .chip.warn { color: #fff; background: var(--fp-alert); }
  .chip.ring { color: #fff; background: var(--fp-ring); animation: blink 1.2s ease-in-out infinite; }

  .vacbar { display: flex; gap: 8px; align-items: center; margin: 0 16px 10px; padding: 8px 10px 8px 14px; border-radius: 12px; background: var(--fp-floor); font-size: .9rem; }
  .vacbar[hidden] { display: none; }
  .grow { flex: 1; }

  .body { display: grid; grid-template-columns: 1fr; gap: 8px; padding: 0 12px 14px; }
  @container (min-width: 980px) {
    .body.with-side { grid-template-columns: minmax(0, 1fr) 270px; }
  }

  /* ---------- stage ---------- */
  .stage { position: relative; }
  .floors { position: relative; }
  .floor { display: none; position: relative; }
  .floor svg { display: block; width: 100%; height: auto; max-height: 78vh; }
  ha-card[data-view="plan"] .floor.active { display: block; animation: fade .35s ease; }
  .floor-tag { display: none; }

  /* 3D stacked view */
  ha-card[data-view="stack"] .stage { perspective: 2200px; perspective-origin: 50% 0%; overflow: hidden; }
  ha-card[data-view="stack"] .floors { position: absolute; transform-style: preserve-3d; transform: rotateX(58deg) rotateZ(-22deg); }
  ha-card.portrait[data-view="stack"] .floors { transform: rotateX(56deg) rotateZ(-34deg); }
  ha-card[data-view="stack"] .floor {
    display: block; position: absolute; inset: 0; cursor: pointer;
    transform: translateZ(calc(var(--i) * var(--gap, 120px)));
    transition: transform .35s ease, filter .35s ease;
  }
  ha-card[data-view="stack"] .floor svg { max-height: none; width: 100%; height: 100%; }
  ha-card[data-view="stack"] .floor:hover { transform: translateZ(calc(var(--i) * var(--gap, 120px) + 14px)); }
  ha-card[data-view="stack"] .floor .slab { fill: var(--fp-bg); fill-opacity: .78; stroke: var(--fp-line); stroke-width: .3; }
  ha-card[data-view="stack"] .floor .outdoor,
  ha-card[data-view="stack"] .floor .labels text.minor { display: none; }
  ha-card[data-view="stack"] .floor-tag {
    display: block; position: absolute; left: -6px; top: 50%; transform: translate(-100%, -50%);
    font-size: .8rem; font-weight: 600; color: var(--fp-muted); white-space: nowrap;
  }
  ha-card[data-view="stack"] .floor.active .floor-tag { color: var(--fp-accent); }

  /* ---------- plan drawing ---------- */
  .slab { fill: none; }
  .out { fill: none; stroke: var(--fp-idle); stroke-width: .12; stroke-dasharray: .5 .4; }
  .room { fill: var(--fp-floor); stroke: var(--fp-wall); stroke-width: .16; stroke-linejoin: round; transition: fill .6s ease; }
  .room.occ { fill: var(--fp-occ); animation: breathe 3.2s ease-in-out infinite; }
  .room.cleanable { stroke: var(--fp-accent); stroke-dasharray: .6 .4; stroke-width: .22; cursor: pointer; }
  .room.sel { fill: rgba(47,128,237,.35); stroke-dasharray: none; stroke-width: .35; }
  .stair { stroke: var(--fp-wall); stroke-width: .08; opacity: .55; }
  .hatch { stroke: var(--fp-wall); stroke-width: .08; }
  .shell { fill: none; stroke: var(--fp-wall); stroke-width: .55; stroke-linejoin: round; }
  .win { stroke: #6cc4f5; stroke-width: .55; stroke-linecap: butt; }
  .door { stroke: var(--fp-bg); stroke-width: .7; }
  .rlabel { font-size: .95px; font-weight: 600; fill: var(--fp-text); text-anchor: middle; dominant-baseline: middle; pointer-events: none; opacity: .85; }
  .rlabel.minor { font-size: .75px; opacity: .6; }
  .rlabel.outlabel { fill: var(--fp-muted); font-weight: 500; font-size: .75px; }

  .anon-dot { display: none; pointer-events: none; }
  .anon-dot.show { display: inline; }
  .anon-dot circle { fill: var(--fp-idle); stroke: var(--fp-bg); stroke-width: .2; }
  .anon-dot text { font-size: 1.1px; font-weight: 700; fill: #fff; text-anchor: middle; dominant-baseline: middle; }

  .person { opacity: 0; transition: transform 1.1s cubic-bezier(.4,.1,.2,1), opacity .5s ease; pointer-events: none; }
  .person.show { opacity: 1; }
  .person circle { stroke: var(--fp-bg); stroke-width: .25; filter: drop-shadow(0 .15px .3px rgba(0,0,0,.35)); }
  .person text { font-size: .82px; font-weight: 700; fill: #fff; text-anchor: middle; dominant-baseline: middle; }

  .dev { cursor: pointer; outline: none; }
  .dev .bg { fill: var(--fp-idle); stroke: var(--fp-bg); stroke-width: .18; transition: fill .3s ease; }
  .dev .glyph { fill: none; stroke: #fff; stroke-width: 2; stroke-linecap: round; stroke-linejoin: round; }
  .dev .halo { fill: none; opacity: 0; }
  .dev:hover .bg, .dev:focus-visible .bg { stroke: var(--fp-accent); stroke-width: .3; }
  .dev.s-on .bg { fill: var(--fp-on); }
  .dev.s-ok .bg { fill: var(--fp-ok); }
  .dev.s-alert .bg { fill: var(--fp-alert); }
  .dev.s-busy .bg { fill: var(--fp-on); }
  .dev.s-cam .bg { fill: #475569; }
  .dev.s-motion .bg, .dev.s-ring .bg { fill: var(--fp-ring); }
  .dev.s-unavail .bg { fill: var(--fp-idle); opacity: .45; }
  .dev.t-light.s-on .halo { fill: var(--fp-on); opacity: .22; }
  .dev.s-alert .halo, .dev.s-ring .halo, .dev.s-motion .halo, .dev.t-vacuum.s-on .halo {
    fill: currentColor; animation: pulse 1.6s ease-out infinite; transform-box: fill-box; transform-origin: center;
  }
  .dev.s-alert { color: var(--fp-alert); }
  .dev.s-ring, .dev.s-motion { color: var(--fp-ring); }
  .dev.t-vacuum.s-on { color: var(--fp-on); }

  /* ---------- sidebar ---------- */
  .side { display: grid; gap: 14px; align-content: start; padding: 4px; }
  @container (max-width: 979px) { .side { grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); padding: 8px 4px 0; } }
  .side h3 { margin: 0 0 6px; font-size: .72rem; text-transform: uppercase; letter-spacing: .08em; color: var(--fp-muted); font-weight: 600; }
  .row {
    display: flex; gap: 10px; align-items: center; width: 100%; text-align: left;
    font: inherit; color: inherit; background: none; border: 0; padding: 6px 6px; border-radius: 10px; cursor: pointer;
  }
  .row:hover { background: var(--fp-floor); }
  .rtext { display: flex; flex-direction: column; min-width: 0; }
  .name { font-size: .9rem; font-weight: 500; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .sub { font-size: .78rem; color: var(--fp-muted); }
  .avatar { flex: none; width: 30px; height: 30px; border-radius: 50%; color: #fff; font-size: .75rem; font-weight: 700; display: grid; place-items: center; }
  .person-row.away .avatar { filter: grayscale(1); opacity: .55; }
  .dot { flex: none; width: 10px; height: 10px; border-radius: 50%; margin: 0 4px; background: var(--fp-idle); }
  .dot.s-on, .dot.s-busy { background: var(--fp-on); }
  .dot.s-ok { background: var(--fp-ok); }
  .dot.s-alert { background: var(--fp-alert); }
  .dot.s-ring, .dot.s-motion { background: var(--fp-ring); }
  .dot.s-cam { background: #475569; }
  .feed-row { display: flex; gap: 10px; font-size: .84rem; padding: 3px 6px; }
  .when { flex: none; width: 30px; color: var(--fp-muted); font-variant-numeric: tabular-nums; }
  .empty { font-size: .84rem; color: var(--fp-muted); padding: 2px 6px; }

  @keyframes breathe { 0%,100% { fill-opacity: 1; } 50% { fill-opacity: .6; } }
  @keyframes pulse { 0% { opacity: .55; transform: scale(.55); } 100% { opacity: 0; transform: scale(1.6); } }
  @keyframes blink { 0%,100% { opacity: 1; } 50% { opacity: .65; } }
  @keyframes fade { from { opacity: 0; } to { opacity: 1; } }
  @media (prefers-reduced-motion: reduce) {
    .room.occ, .dev .halo, .chip.ring { animation: none !important; }
    .person { transition: none; }
  }
`;

if (!customElements.get('home-floorplan-card')) {
  customElements.define('home-floorplan-card', HomeFloorplanCard);
  window.customCards = window.customCards || [];
  window.customCards.push({
    type: 'home-floorplan-card',
    name: 'Home Floorplan Card',
    description: 'Live floor plan with presence, people and device status.',
    preview: false,
  });
  console.info(`%c HOME-FLOORPLAN-CARD %c v${CARD_VERSION} `, 'background:#2f80ed;color:#fff;font-weight:700', 'background:#e5e7eb;color:#111');
}
