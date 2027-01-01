// Bundles the demo into one self-contained HTML file (dist/preview.html)
// so it can be opened anywhere without a web server.
//   node scripts/build-preview.mjs
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => readFileSync(join(root, p), 'utf8');
const stripModule = (src) => src.replace(/^\s*import .*$/gm, '').replace(/^export (const|function|class) /gm, '$1 ');

const html = read('demo/index.html');
const inline = html.match(/<script type="module">([\s\S]*?)<\/script>/)[1];
const bundle = [
  stripModule(read('home-floorplan-card.js')),
  stripModule(read('demo/demo-config.js')),
  stripModule(read('demo/mock-hass.js')),
  stripModule(inline),
].join('\n');

const out = html.replace(/<script type="module">[\s\S]*?<\/script>/, () => `<script type="module">\n${bundle}\n</script>`);
mkdirSync(join(root, 'dist'), { recursive: true });
writeFileSync(join(root, 'dist/preview.html'), out);
console.log('wrote dist/preview.html');
