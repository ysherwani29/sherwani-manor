// A tiny fake Home Assistant: just enough `hass` for the card, plus a
// simulation loop so people wander around, lights follow them, the doorbell
// rings and the vacuum runs.

const ROOMS_BY_PERSON = {
  alex: ['office', 'kitchen', 'living_room', 'primary_bedroom', 'studio', 'dining_room'],
  sam: ['kitchen', 'living_room', 'primary_bedroom', 'dining_room', 'studio', 'laundry_room'],
  riley: ['play_room', 'bedroom_2', 'living_room', 'kitchen', 'play_room'],
};
const ROOM_NAMES = {
  kitchen: 'Kitchen', dining_room: 'Dining', living_room: 'Living', primary_bedroom: 'Primary bedroom',
  bedroom_2: 'Bedroom 2', office: 'Office', play_room: 'Play room', studio: 'Studio', laundry_room: 'Laundry',
};
const LIGHT_FOR_ROOM = {
  kitchen: 'light.kitchen', dining_room: 'light.dining_room', living_room: 'light.living_room',
  primary_bedroom: 'light.primary_bedroom', bedroom_2: 'light.bedroom_2', office: 'light.office',
  play_room: 'light.play_room', studio: 'light.studio',
};
const FP2_FOR_ROOM = {
  kitchen: 'binary_sensor.fp2_kitchen', dining_room: 'binary_sensor.fp2_dining', living_room: 'binary_sensor.fp2_living_room',
  primary_bedroom: 'binary_sensor.fp2_primary_bedroom', bedroom_2: 'binary_sensor.fp2_bedroom_2',
  office: 'binary_sensor.fp2_office', play_room: 'binary_sensor.fp2_play_room', studio: 'binary_sensor.fp2_studio',
};

export function createMockHass(card, { onMoreInfo, onService } = {}) {
  const states = {};
  const set = (id, state, attributes = {}) => {
    const prev = states[id];
    states[id] = {
      entity_id: id,
      state: String(state),
      attributes: { ...(prev ? prev.attributes : {}), ...attributes },
      last_changed: prev && prev.state === String(state) ? prev.last_changed : new Date().toISOString(),
    };
  };

  // Initial state
  const where = { alex: 'office', sam: 'kitchen', riley: 'play_room' };
  const home = { alex: true, sam: true, riley: true };
  let guestIn = null;

  set('lock.front_door', 'locked', { friendly_name: 'Front door' });
  set('event.front_doorbell', new Date(Date.now() - 3 * 3600e3).toISOString(), { friendly_name: 'Doorbell' });
  set('camera.front_doorbell', 'streaming', { friendly_name: 'Front doorbell' });
  set('camera.backyard', 'streaming', { friendly_name: 'Backyard camera' });
  set('binary_sensor.backyard_motion', 'off');
  set('vacuum.roborock', 'docked', { friendly_name: 'Roborock', battery_level: 100 });
  for (const id of ['cover.kitchen_shade', 'cover.living_shade_left', 'cover.living_shade_right', 'cover.bedroom_2_shade', 'cover.primary_bedroom_shades', 'cover.office_shade']) {
    set(id, 'open', { current_position: 100 });
  }
  set('cover.primary_bedroom_shades', 'closed', { current_position: 0 });
  for (const id of [...Object.values(LIGHT_FOR_ROOM), 'light.hall', 'light.primary_bathroom']) set(id, 'off');

  const syncPeople = () => {
    for (const p of Object.keys(where)) {
      set(`person.${p}`, home[p] ? 'home' : 'not_home', { friendly_name: p[0].toUpperCase() + p.slice(1) });
      set(`sensor.${p}_area`, home[p] ? ROOM_NAMES[where[p]] : 'not_home');
    }
    const occupied = new Set(Object.keys(where).filter((p) => home[p]).map((p) => where[p]));
    if (guestIn) occupied.add(guestIn);
    for (const [room, id] of Object.entries(FP2_FOR_ROOM)) set(id, occupied.has(room) ? 'on' : 'off');
    for (const [room, id] of Object.entries(LIGHT_FOR_ROOM)) {
      if (occupied.has(room)) set(id, 'on', { brightness: 120 + Math.round(Math.random() * 135) });
      else if (Math.random() < 0.7) set(id, 'off');
    }
  };

  const push = () => {
    card.hass = {
      states: { ...states },
      user: { name: 'Demo' },
      language: 'en',
      themes: {},
      callService: async (domain, service, data) => {
        if (onService) onService(domain, service, data);
        const ids = [].concat(data.entity_id || []);
        if (domain === 'homeassistant' && service === 'toggle') {
          ids.forEach((id) => set(id, states[id] && states[id].state === 'on' ? 'off' : 'on', { brightness: 200 }));
        }
        if (domain === 'vacuum' && service === 'send_command') {
          set('vacuum.roborock', 'cleaning');
          setTimeout(() => { set('vacuum.roborock', 'returning'); push(); }, 12000);
          setTimeout(() => { set('vacuum.roborock', 'docked'); push(); }, 16000);
        }
        push();
      },
    };
  };

  card.addEventListener('hass-more-info', (e) => onMoreInfo && onMoreInfo(e.detail.entityId));

  syncPeople();
  push();

  // Simulation loop
  let tick = 0;
  const pick = (arr) => arr[Math.floor(Math.random() * arr.length)];
  const timer = setInterval(() => {
    tick += 1;
    const who = pick(Object.keys(where));
    if (tick % 9 === 0 && who !== 'riley') {
      home[who] = !home[who];
    } else if (home[who]) {
      let next = pick(ROOMS_BY_PERSON[who]);
      if (next === where[who]) next = pick(ROOMS_BY_PERSON[who]);
      where[who] = next;
    }
    guestIn = tick % 5 === 0 ? 'dining_room' : (tick % 5 === 1 ? guestIn : null);
    syncPeople();

    set('binary_sensor.backyard_motion', Math.random() < 0.2 ? 'on' : 'off');

    if (tick % 12 === 4) set('event.front_doorbell', new Date().toISOString());
    if (tick % 12 === 6) set('lock.front_door', 'unlocked');
    if (tick % 12 === 8) set('lock.front_door', 'locked');
    if (tick % 16 === 10) set('vacuum.roborock', 'cleaning');
    if (tick % 16 === 14) set('vacuum.roborock', 'docked');
    if (tick % 7 === 3) {
      const shade = pick(['cover.kitchen_shade', 'cover.living_shade_left', 'cover.office_shade']);
      const open = states[shade].state !== 'open';
      set(shade, open ? 'open' : 'closed', { current_position: open ? 100 : 0 });
    }
    push();
  }, 3500);

  return { stop: () => clearInterval(timer), states };
}
