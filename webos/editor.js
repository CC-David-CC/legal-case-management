import '../src/styles/tokens.css';
import '../src/styles/base.css';
import '../src/styles/components.css';
import '../src/styles/shell.css';
import '../src/styles/views.css';
import '../src/styles/print.css';
import {app} from '../src/app.js';
import {createStore,COLLECTIONS} from '../src/core/store.js';
import {createMemoryBackend} from '../src/core/backend.js';
import {parseBackup,buildBackup} from '../src/core/settings-backup.js';
import {setUpFirm} from '../src/views/onboarding.js';
import {setMoneyDefaults} from '../src/core/money.js';
import {buildShell} from '../src/ui/shell.js';
import {startViews} from '../src/ui/viewhost.js';
import {initTheme} from '../src/ui/theme.js';
import {replaceProjectFiles,projectFile} from '../src/files.js';

function attachments(collections){
  return collections.documents.flatMap(row=>row.file?[row.file]:[]);
}
window.mountJsonProject({app:'legal-case-management',version:1,async prepare(doc,identity){
  let seed={},files=new Map();
  if(doc){
    try {
      seed=parseBackup(JSON.stringify(doc.backup));
      for(const key of COLLECTIONS){
        const rows=seed.collections[key];
        if(!Array.isArray(doc.backup.collections[key]) || doc.backup.collections[key].length!==rows.length || rows.length!==new Set(rows.map(r=>r.id)).size)throw Error();
      }
      const clients=new Set(seed.collections.contacts.map(c=>c.id)),matters=new Set(seed.collections.matters.map(m=>m.id));
      if(seed.collections.matters.some(m=>m.clientId && !clients.has(m.clientId)) || seed.collections.documents.some(d=>d.matterId && !matters.has(d.matterId)))throw Error();
      files=window.projectAttachments.unpack(attachments(seed.collections),doc.files);
    }catch{throw Error('Invalid Legal Case Management project or document.');}
  }
  const store=createStore({backend:createMemoryBackend(seed)});
  await store.init();
  let shell,views,unsubscribe;
  return {
    activate(changed){
      app.env='webos';app.store=store;app.user={uuid:identity.owner,username:identity.displayName};replaceProjectFiles(files);
      if(!doc)setUpFirm({name:identity.displayName,role:'lawyer',rateCents:0});
      history.replaceState({},'',location.pathname+location.search+'#/contacts');
      initTheme();setMoneyDefaults({currency:store.state.settings.currency});
      shell=buildShell();document.querySelector('#app').replaceChildren(shell.root);views=startViews(shell.main);
      unsubscribe=store.subscribe(names=>{
        if(names.has('settings'))setMoneyDefaults({currency:store.state.settings.currency});
        if([...names].some(n=>n!=='sync'))changed();
      });
    },
    dispose(){unsubscribe();views.dispose();shell.dispose();},
    async snapshot(){
      const collections=structuredClone(Object.fromEntries(COLLECTIONS.map(c=>[c,store.all(c)])));
      const backup=buildBackup({collections,settings:structuredClone(store.state.settings)});
      backup.note='Document bytes are in the WebOS project files map.';
      return {backup,files:await window.projectAttachments.pack(attachments(collections),projectFile)};
    },
  };
}});
