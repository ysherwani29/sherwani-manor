// Card config used by the demo. It mirrors examples/townhouse.yaml.
// Entity IDs are placeholders: swap them for the ones in your Home Assistant.

export const DEMO_CONFIG = {
  type: 'custom:home-floorplan-card',
  title: 'Townhouse',
  default_view: 'plan',
  default_floor: 1,

  // Aqara FP2 zones -> rooms. A room lights up when any listed sensor is on.
  presence: {
    kitchen: 'binary_sensor.fp2_kitchen',
    dining_room: 'binary_sensor.fp2_dining',
    living_room: 'binary_sensor.fp2_living_room',
    primary_bedroom: 'binary_sensor.fp2_primary_bedroom',
    bedroom_2: 'binary_sensor.fp2_bedroom_2',
    office: 'binary_sensor.fp2_office',
    play_room: 'binary_sensor.fp2_play_room',
    studio: 'binary_sensor.fp2_studio',
  },

  // Who is where. `area` is a sensor whose state is a room name (Bermuda, ESPresense, etc.).
  people: [
    { name: 'Alex', entity: 'person.alex', area: 'sensor.alex_area' },
    { name: 'Sam', entity: 'person.sam', area: 'sensor.sam_area' },
    { name: 'Riley', entity: 'person.riley', area: 'sensor.riley_area' },
  ],

  vacuum: {
    entity: 'vacuum.roborock',
    // Roborock segment IDs per room (see README for how to find them).
    segments: { kitchen: 16, dining_room: 17, living_room: 18, hall: 19, foyer: 20 },
  },

  // Devices placed on the plan, in feet from the stair-side wall (x) and rear wall (y).
  devices: [
    // First floor
    { entity: 'lock.front_door', name: 'Front door', floor: 1, x: 4, y: 36 },
    { entity: 'event.front_doorbell', name: 'Doorbell', type: 'doorbell', camera: 'camera.front_doorbell', floor: 1, x: 6, y: 37.8 },
    { entity: 'camera.backyard', name: 'Backyard camera', motion: 'binary_sensor.backyard_motion', floor: 1, x: 18.5, y: -1.8 },
    { entity: 'cover.kitchen_shade', name: 'Kitchen shade', floor: 1, x: 11.75, y: 36 },
    { entity: 'cover.living_shade_left', name: 'Living shade L', floor: 1, x: 5, y: 0 },
    { entity: 'cover.living_shade_right', name: 'Living shade R', floor: 1, x: 10.5, y: 0 },
    { entity: 'light.kitchen', name: 'Kitchen lights', floor: 1, x: 20.5, y: 26 },
    { entity: 'light.dining_room', name: 'Dining lights', floor: 1, x: 21.5, y: 20 },
    { entity: 'light.living_room', name: 'Living lights', floor: 1, x: 20, y: 3.5 },
    { entity: 'light.hall', name: 'Hall light', floor: 1, x: 5.2, y: 16 },
    { entity: 'vacuum.roborock', name: 'Roborock', floor: 1, x: 9, y: 24 },

    // Second floor
    { entity: 'cover.bedroom_2_shade', name: 'Bedroom 2 shade', floor: 2, x: 12, y: 36 },
    { entity: 'light.bedroom_2', name: 'Bedroom 2 lights', floor: 2, x: 21, y: 22.5 },
    { entity: 'light.primary_bathroom', name: 'Primary bath lights', floor: 2, x: 22.3, y: 2 },
    { entity: 'light.primary_bedroom', name: 'Primary bedroom lights', floor: 2, x: 13.5, y: 10.5 },
    { entity: 'cover.primary_bedroom_shades', name: 'Primary bedroom shades', floor: 2, x: 8, y: 0 },

    // Third floor
    { entity: 'cover.office_shade', name: 'Office shade', floor: 3, x: 12, y: 36 },
    { entity: 'light.office', name: 'Office lights', floor: 3, x: 21, y: 32 },
    { entity: 'light.play_room', name: 'Play room lights', floor: 3, x: 3, y: 10.5 },
    { entity: 'light.studio', name: 'Studio lights', floor: 3, x: 21.5, y: 10.5 },
  ],
};
