import { expect, it } from 'vitest';
import { buildSampleData } from '../src/core/sample.js';
import { buildBackup } from '../src/core/settings-backup.js';
import { readProjectBackup } from '../src/core/project.js';

function backup() {
  return buildBackup({
    settings: { currency: 'USD' },
    collections: {
      contacts: [{ id: 'client' }],
      matters: [{ id: 'first', clientId: 'client' }, { id: 'second', clientId: 'client' }],
      activities: [{ id: 'time', matterId: 'first', kind: 'time', billId: 'bill' },
        { id: 'expense', matterId: 'first', kind: 'expense', billId: 'bill' }, { id: 'admin', matterId: null }],
      bills: [{ id: 'bill', matterId: 'first', clientId: 'client', status: 'issued',
        lines: [{ activityId: 'time' }, { activityId: 'expense' }, { activityId: null }] }],
    },
  });
}

it('preserves valid matter billing links and rejects missing or cross-matter links', () => {
  const doc = backup();
  expect(readProjectBackup(doc).collections).toEqual(doc.collections);
  doc.collections.activities[1].matterId = 'missing';
  expect(() => readProjectBackup(doc)).toThrow(/missing matter/);
  doc.collections.activities[1].matterId = 'second';
  expect(() => readProjectBackup(doc)).toThrow(/unrelated activity/);
  doc.collections.activities[1].matterId = 'first';
  doc.collections.activities[1].billId = 'missing';
  expect(() => readProjectBackup(doc)).toThrow(/inconsistent bill/);
  doc.collections.bills[0].matterId = 'missing';
  expect(() => readProjectBackup(doc)).toThrow(/missing matter/);
});

it('accepts a void bill with preserved historical lines after releasing its activities', () => {
  const doc = backup();
  doc.collections.bills[0].status = 'void';
  doc.collections.activities = doc.collections.activities.slice(1).map((activity) => ({ ...activity, billId: null }));
  expect(() => readProjectBackup(doc)).not.toThrow();
});

it('accepts a removed source entry only after the bill is issued', () => {
  const doc = backup();
  doc.collections.activities = doc.collections.activities.filter(({ id }) => id !== 'expense');
  expect(readProjectBackup(doc).collections.bills[0].lines).toHaveLength(3);
  doc.collections.bills[0].status = 'draft';
  expect(() => readProjectBackup(doc)).toThrow(/activity reference/);
});

it('reads the generated complete firm with time, expenses and invoices', () => {
  const doc = buildBackup(buildSampleData('2026-11-29'));
  expect(readProjectBackup(doc).counts.activities).toBeGreaterThan(100);
  expect(readProjectBackup(doc).counts.bills).toBeGreaterThan(10);
});
