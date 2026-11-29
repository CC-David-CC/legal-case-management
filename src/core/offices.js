import { officeClock } from './dates.js';
import { activityAmount, billTotals, billPaid } from './finance.js';
import { newId } from './ids.js';
import { centsStep } from './money.js';

function officeDetails({ name, zone }) {
  if (typeof name !== 'string' || !name.trim() || name.trim().length > 80) {
    throw new Error('Enter an office name of up to 80 characters.');
  }
  if (typeof zone !== 'string' || (zone !== 'UTC' && !/^[a-z_]+(?:\/[a-z0-9_+.-]+)+$/i.test(zone))) {
    throw new Error('Enter an IANA time zone such as America/Los_Angeles or Asia/Tokyo.');
  }
  try { officeClock(zone); }
  catch { throw new Error('That time zone is not recognized.'); }
  return { name: name.trim(), zone };
}

export function availableOfficeProfile(offices, current, fields) {
  const profile = officeDetails({ ...fields, zone: current?.profile?.zone ?? fields.zone });
  if (offices.some((office) => office !== current && office.profile?.name.toLowerCase() === profile.name.toLowerCase())) {
    throw new Error('An office with that name already exists.');
  }
  return { id: current?.profile?.id ?? newId(), ...profile };
}

export function officeDocuments(doc) {
  if (!doc) return [{ profile: null, document: null }];
  const nested = doc.offices === undefined ? [] : doc.offices;
  if (!Array.isArray(nested) || (nested.length && !doc.office)) throw new Error('Invalid Legal Case Management office list.');
  const ids = new Set();
  const names = new Set();
  function readProfile(value) {
    if (!value || typeof value.id !== 'string' || !value.id || ids.has(value.id)) {
      throw new Error('An office identifier is missing or duplicated.');
    }
    const profile = officeDetails(value);
    const name = profile.name.toLowerCase();
    if (names.has(name)) throw new Error('An office name is duplicated.');
    names.add(name);
    ids.add(value.id);
    return { id: value.id, ...profile };
  }
  return [
    { profile: doc.office === undefined ? null : readProfile(doc.office), document: doc },
    ...nested.map((entry) => {
      const profile = readProfile(entry?.office);
      if (!entry.document || entry.document.offices !== undefined || entry.document.office !== undefined) {
        throw new Error('Invalid nested Legal Case Management office.');
      }
      return { profile, document: entry.document };
    }),
  ];
}

export function readOfficeTimer(timer, store) {
  if (timer == null) return null;
  const strings = ['matterId', 'description', 'categoryId'];
  if (typeof timer !== 'object' || typeof timer.running !== 'boolean' ||
      ![timer.startedAt, timer.accumulated].every((n) => Number.isSafeInteger(n) && n >= 0) ||
      strings.some((key) => typeof timer[key] !== 'string') ||
      (timer.matterId && !store.get('matters', timer.matterId))) {
    throw new Error('The office timer is invalid.');
  }
  return {
    running: timer.running, startedAt: timer.startedAt, accumulated: timer.accumulated,
    matterId: timer.matterId, description: timer.description, categoryId: timer.categoryId,
  };
}

export function officeSummary(profile, store, { from, to }, now = new Date()) {
  const within = (date) => date && date >= from && date <= to;
  const currency = store.state.settings.currency;
  const matters = store.all('matters');
  const payments = store.all('payments');
  const endPayments = payments.filter(({ date }) => date && date <= to);
  let minutes = 0, expenses = 0, billed = 0, received = 0, balance = 0;
  for (const activity of store.all('activities')) {
    if (!within(activity.date)) continue;
    if (activity.kind === 'time') minutes += Number(activity.minutes) || 0;
    if (activity.kind === 'expense') expenses += activityAmount(activity, { currency });
  }
  for (const bill of store.all('bills')) {
    if (bill.status !== 'issued' || !bill.issueDate || bill.issueDate > to) continue;
    const { total } = billTotals(bill, { currency });
    if (within(bill.issueDate)) billed += total;
    const due = total - billPaid(bill, endPayments);
    if (due >= centsStep(currency)) balance += due;
  }
  for (const payment of payments) {
    if (within(payment.date)) received += Number(payment.amountCents) || 0;
  }
  return {
    name: profile?.name ?? 'Default office',
    zone: profile?.zone ?? Intl.DateTimeFormat().resolvedOptions().timeZone,
    localDate: officeClock(profile?.zone, now).day,
    open: matters.filter(({ status }) => status === 'open').length,
    pending: matters.filter(({ status }) => status === 'pending').length,
    closed: matters.filter(({ status }) => status === 'closed').length,
    minutes, currency, expenses, billed, received, balance,
  };
}
