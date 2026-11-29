import { expect, it } from 'vitest';
import { officeDocuments, officeSummary, readOfficeTimer } from '../src/core/offices.js';
import { officeClock } from '../src/core/dates.js';
import { setMoneyDefaults } from '../src/core/money.js';

it('uses each office’s calendar and rounds its bills in its own currency', () => {
  setMoneyDefaults({ currency: 'USD' });
  const instant = new Date('2026-11-30T00:30:00Z');
  const west = { name: 'West', zone: 'America/Los_Angeles' };
  const east = { name: 'Tokyo', zone: 'Asia/Tokyo' };
  expect(officeClock(west.zone, instant)).toEqual({ day: '2026-11-29', time: '16:30' });
  expect(officeClock(east.zone, instant)).toEqual({ day: '2026-11-30', time: '09:30' });
  const dates = { from: '2026-11-29', to: '2026-11-30' };
  const book = (currency, date) => {
    const rows = {
      matters: [{ status: 'closed' }],
      activities: [{ date, kind: 'time', minutes: 6 }, { date, kind: 'expense', priceCents: 10050, qty: 1 }],
      bills: [{ id: 'bill', issueDate: date, status: 'issued',
        lines: [{ kind: 'time', minutes: 6, rateCents: 10100 }], taxRate: 5 }],
      payments: [{ date, billId: 'bill', amountCents: 500 }],
    };
    return { all: (name) => rows[name], state: { settings: { currency } } };
  };
  expect(officeSummary(west, book('USD', '2026-11-29'), dates, instant))
    .toMatchObject({ localDate: '2026-11-29', closed: 1, minutes: 6, expenses: 10050, billed: 1061, received: 500, balance: 561 });
  expect(officeSummary(east, book('JPY', '2026-11-30'), dates, instant))
    .toMatchObject({ localDate: '2026-11-30', closed: 1, minutes: 6, expenses: 10100, billed: 1100, received: 500, balance: 600 });
});

it('rejects duplicate offices and timers attached to another office’s matter', () => {
  const office = { id: 'west', name: 'West', zone: 'America/Los_Angeles' };
  expect(() => officeDocuments({ office, offices: [{ office, document: {} }] })).toThrow(/duplicated/);
  const timer = { running: false, startedAt: 0, accumulated: 1200, matterId: 'matter',
    categoryId: '', description: 'Fixture timer' };
  expect(readOfficeTimer(timer, { get: () => ({}) })).toEqual(timer);
  expect(() => readOfficeTimer(timer, { get: () => null })).toThrow(/invalid/);
});
