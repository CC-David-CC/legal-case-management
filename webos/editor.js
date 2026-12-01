import '../src/styles/tokens.css';
import '../src/styles/base.css';
import '../src/styles/components.css';
import '../src/styles/shell.css';
import '../src/styles/views.css';
import '../src/styles/print.css';
import { app, registerProjectEditor } from '../src/app.js';
import { createMemoryBackend } from '../src/core/backend.js';
import { setMoneyDefaults } from '../src/core/money.js';
import { availableOfficeProfile, officeDocuments, officeSummary, readOfficeTimer } from '../src/core/offices.js';
import { readProjectBackup } from '../src/core/project.js';
import { buildBackup } from '../src/core/settings-backup.js';
import { createStore, COLLECTIONS } from '../src/core/store.js';
import { replaceProjectFiles, projectFile } from '../src/files.js';
import { officeTools } from '../src/ui/offices.js';
import { buildShell } from '../src/ui/shell.js';
import { initTheme } from '../src/ui/theme.js';
import { startViews } from '../src/ui/viewhost.js';
import { setUpFirm } from '../src/views/onboarding.js';
import { CURRENCIES } from '../src/views/settings-currencies.js';

function attachments(collections) {
  return collections.documents.flatMap((row) => row.file ? [row.file] : []);
}

async function prepareOffice(profile, document, currency, identity) {
  let seed = {};
  let files = new Map();
  if (document) {
    seed = readProjectBackup(document.backup);
    files = window.projectAttachments.unpack(attachments(seed.collections), document.files);
  }
  const store = createStore({ backend: createMemoryBackend(seed) });
  await store.init();
  if (document) registerProjectEditor(store, identity);
  return {
    profile, store, files, currency, needsSetup: !document,
    timer: { state: readOfficeTimer(document?.timer, store), changed: null },
  };
}

async function snapshotOffice(office) {
  const { store } = office;
  const timer = structuredClone(office.timer.state);
  const collections = structuredClone(Object.fromEntries(COLLECTIONS.map((name) => [name, store.all(name)])));
  const backup = buildBackup({ collections, settings: structuredClone(store.state.settings) });
  backup.note = 'Document bytes are in the WebOS project files map.';
  const files = await window.projectAttachments.pack(attachments(collections), (path) => projectFile(path, office.files));
  return { backup, files, ...(timer ? { timer } : {}) };
}

window.mountJsonProject({
  app: 'legal-case-management',
  version: 1,
  async prepare(doc, identity) {
    const offices = [];
    try {
      for (const { profile, document } of officeDocuments(doc)) offices.push(await prepareOffice(profile, document, undefined, identity));
    } catch (error) {
      throw new Error('Invalid Legal Case Management project or document. ' + error.message);
    }
    let active;
    let shell;
    let views;
    let changed;
    const subscriptions = new Map();

    function switchOffice(office) {
      views?.dispose();
      shell?.dispose();
      app.office = office.profile;
      app.store = office.store;
      app.user = { uuid: identity.owner, username: identity.displayName, kind: identity.kind };
      app.timerSession = office.timer;
      office.timer.changed = changed;
      replaceProjectFiles(office.files);
      if (office.needsSetup) {
        setUpFirm({ firmName: office.profile?.name, currency: office.currency,
          name: identity.displayName, role: 'lawyer', rateCents: 0 });
        office.needsSetup = false;
      }
      if (active !== office) history.replaceState({}, '', location.pathname + location.search + '#/contacts');
      active = office;
      initTheme();
      setMoneyDefaults({ currency: office.store.state.settings.currency });
      if (!subscriptions.has(office)) {
        subscriptions.set(office, office.store.subscribe((names) => {
          if (active === office && names.has('settings')) setMoneyDefaults({ currency: office.store.state.settings.currency });
          if ([...names].some((name) => name !== 'sync')) changed();
        }));
      }
      shell = buildShell({ officeTools: officeTools(offices, office, {
        canLeave: () => views.canLeave(), switchOffice, saveOffice, report,
      }) });
      document.querySelector('#app').replaceChildren(shell.root);
      views = startViews(shell.main);
    }

    async function saveOffice(existing, fields) {
      const profile = availableOfficeProfile(offices, existing, fields);
      if (existing) {
        existing.profile = profile;
        changed();
        switchOffice(existing);
        return;
      }
      if (!CURRENCIES.some(([code]) => code === fields.currency)) throw new Error('Choose a supported currency.');
      const office = await prepareOffice(profile, null, fields.currency, identity);
      offices.push(office);
      changed();
      switchOffice(office);
    }

    function report(range) {
      const now = new Date();
      return offices.map(({ profile, store }) => officeSummary(profile, store, range, now));
    }

    return {
      activate(onChange) {
        changed = onChange;
        switchOffice(offices[0]);
      },
      async snapshot() {
        const [primary, ...rest] = await Promise.all(offices.map(async (office) => ({
          office: office.profile, document: await snapshotOffice(office),
        })));
        return {
          ...primary.document,
          ...(primary.office ? { office: primary.office } : {}),
          ...(rest.length ? { offices: rest } : {}),
        };
      },
      dispose() {
        for (const unsubscribe of subscriptions.values()) unsubscribe();
        views.dispose();
        shell.dispose();
      },
    };
  },
});
