import { readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('.', import.meta.url));
const crmRoot = resolve(root, 'escaparate-rapport-docker/rapport');
const crmPages = readdirSync(crmRoot)
  .filter(file => file.endsWith('.html'))
  .map(file => resolve(crmRoot, file));
const classicAppJs = readFileSync(resolve(crmRoot, 'assets/js/app.js'), 'utf8');

export default {
  appType: 'mpa',
  plugins: [{
    name: 'preserve-classic-crm-script',
    generateBundle() {
      this.emitFile({
        type: 'asset',
        fileName: 'escaparate-rapport-docker/rapport/assets/js/app.js',
        source: classicAppJs
      });
    }
  }],
  build: {
    rollupOptions: {
      input: {
        main: resolve(root, 'index.html'),
        ...Object.fromEntries(crmPages.map(page => [
          `crm-${page.split(/[\\/]/).pop().replace(/\.html$/, '')}`,
          page
        ]))
      }
    }
  }
};
