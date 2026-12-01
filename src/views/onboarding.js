import { app } from '../app.js';
import { PALETTE } from '../core/format.js';

/** Create the first user and default accounts, and mark the firm set up. */
export function setUpFirm({ firmName, currency, name, role, rateCents }) {
  const store = app.store;
  const username = app.user?.username || '';
  store.put('users', {
    name: name || username || 'Me',
    email: '',
    role: role || 'lawyer',
    rateCents: Number(rateCents) || 0,
    targetHours: role === 'lawyer' ? 120 : 0,
    color: PALETTE[0],
    webosUsername: username,
    ...(app.user?.kind === 'registered' ? { webosSubject: app.user.uuid } : {}),
    active: true,
  });
  if (!store.all('accounts').some((a) => a.type === 'trust'))
    store.put('accounts', { name: 'Client trust account', type: 'trust', institution: '', last4: '', openingBalanceCents: 0, isDefault: true });
  if (!store.all('accounts').some((a) => a.type === 'operating'))
    store.put('accounts', { name: 'Operating account', type: 'operating', institution: '', last4: '', openingBalanceCents: 0, isDefault: true });
  store.saveSettings({ firm: { name: firmName || '' }, currency: currency || store.state.settings.currency, onboarded: true });
}
