import { COLLECTIONS } from './store.js';
import { parseBackup } from './settings-backup.js';

export function readProjectBackup(backup) {
  const parsed = parseBackup(JSON.stringify(backup));
  const { collections } = parsed;
  for (const name of COLLECTIONS) {
    const rows = collections[name];
    if (!Array.isArray(backup.collections?.[name]) || backup.collections[name].length !== rows.length ||
        rows.length !== new Set(rows.map(({ id }) => id)).size) {
      throw new Error(`Invalid record identifiers in ${name}.`);
    }
  }

  const subjects = collections.users.filter(u => Object.hasOwn(u, 'webosSubject')).map(u => u.webosSubject);
  if (subjects.some(subject => typeof subject !== 'string' || !/^user:[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(subject)) ||
      new Set(subjects).size !== subjects.length) {
    throw new Error('Invalid or duplicate WebOS editor identity.');
  }

  const contacts = new Set(collections.contacts.map(({ id }) => id));
  const matters = new Set(collections.matters.map(({ id }) => id));
  for (const matter of collections.matters) {
    if (matter.clientId && !contacts.has(matter.clientId)) throw new Error('A matter references a missing client.');
  }
  for (const name of ['activities', 'documents', 'bills', 'payments', 'transactions', 'tasks', 'events', 'notes', 'communications']) {
    for (const record of collections[name]) {
      if ((record.matterId || name === 'bills') && !matters.has(record.matterId)) {
        throw new Error(`A record in ${name} references a missing matter.`);
      }
    }
  }

  const activities = new Map(collections.activities.map((activity) => [activity.id, activity]));
  const billedActivities = new Map();
  for (const bill of collections.bills) {
    if (bill.clientId && !contacts.has(bill.clientId)) throw new Error('A bill references a missing client.');
    if (!Array.isArray(bill.lines)) throw new Error('A bill has invalid lines.');
    // Voiding releases the activities for reuse. The void bill retains its original lines.
    if (bill.status === 'void') continue;
    for (const line of bill.lines) {
      if (!line || typeof line !== 'object') throw new Error('A bill has an invalid line.');
      if (!line.activityId) continue; // manual fees and adjustments have no source entry
      const activity = activities.get(line.activityId);
      // Issued bills preserve their lines when an underlying entry is removed.
      if (!activity && bill.status === 'issued') continue;
      if (!activity || activity.matterId !== bill.matterId || billedActivities.has(line.activityId)) {
        throw new Error('A bill line has a missing, duplicate or unrelated activity reference.');
      }
      billedActivities.set(line.activityId, bill.id);
    }
  }
  for (const activity of collections.activities) {
    if ((activity.billId || null) !== (billedActivities.get(activity.id) || null)) {
      throw new Error('A time or expense entry has an inconsistent bill reference.');
    }
  }
  return parsed;
}
