import { app } from '../app.js';
import { downloadCsv } from '../core/csv.js';
import { addDays } from '../core/dates.js';
import { formatHoursDecimal } from '../core/duration.js';
import { formatMoney } from '../core/money.js';
import { CURRENCIES } from '../views/settings-currencies.js';
import { h } from './dom.js';
import { openDialog } from './dialog.js';

export function officeTools(offices, active, { canLeave, switchOffice, saveOffice, report }) {
  const index = String(offices.indexOf(active));
  const picker = h('select.select', { 'aria-label': 'Legal Case Management office' },
    offices.map((office, i) => h('option', { value: String(i) }, office.profile?.name ?? 'Default register')));
  picker.value = index;
  picker.addEventListener('change', async () => {
    const target = offices[Number(picker.value)];
    picker.value = index;
    if (target && target !== active && await canLeave()) switchOffice(target);
  });
  async function chooseEditor(existing) {
    if (await canLeave()) openOfficeEditor(existing, active, saveOffice);
  }
  return h('div.office-toolbar', { 'aria-label': 'Legal Case Management offices' },
    picker,
    active.profile ? h('span.subtle.small', `${active.profile.zone} · ${active.store.state.settings.currency}`) : null,
    h('button.btn.sm', { type: 'button', onClick: () => chooseEditor(active) },
      active.profile ? 'Rename office' : 'Name office'),
    offices[0].profile
      ? h('button.btn.sm', { type: 'button', onClick: () => chooseEditor(null) }, 'Add office') : null,
    offices.length > 1
      ? h('button.btn.sm', { type: 'button', onClick: () => openOfficeReport(report) }, 'Office report') : null,
  );
}

function field(label, control) {
  return h('label.office-field', h('span', label), control);
}

function openOfficeEditor(existing, active, saveOffice) {
  const profile = existing?.profile;
  const name = h('input.input', { name: 'office-name', type: 'text', maxlength: 80, value: profile?.name ?? '' });
  const zone = h('input.input', {
    name: 'office-zone', type: 'text', readonly: Boolean(profile),
    value: profile?.zone ?? Intl.DateTimeFormat().resolvedOptions().timeZone,
  });
  const currentCurrency = active.store.state.settings.currency;
  const currency = h('select.select', { name: 'office-currency' },
    CURRENCIES.map(([code]) => h('option', { value: code }, code)));
  currency.value = CURRENCIES.some(([code]) => code === currentCurrency) ? currentCurrency : 'USD';
  const error = h('p.notice.warning', { role: 'alert', hidden: true });
  const save = h('button.btn.primary', { type: 'button' }, 'Save office');
  const { close } = openDialog({
    title: profile ? 'Rename office' : existing ? 'Name the default office' : 'Add office',
    body: h('div.stack', field('Office name', name), field('Time zone', zone),
      existing ? h('p.subtle', `Office currency: ${currentCurrency}.`) : field('Currency', currency),
      profile ? null : h('p.subtle', 'The office calendar and currency stay fixed after setup.'), error),
    footer: save,
  });
  save.addEventListener('click', async () => {
    save.disabled = true;
    try {
      await saveOffice(existing, { name: name.value, zone: zone.value, currency: currency.value });
      close();
    } catch (failure) {
      error.hidden = false;
      error.textContent = failure.message;
      save.disabled = false;
    }
  });
}

function openOfficeReport(report) {
  const today = app.today();
  const from = h('input.input', { type: 'date', value: addDays(today, -29), 'aria-label': 'From' });
  const to = h('input.input', { type: 'date', value: today, 'aria-label': 'Until' });
  const view = h('div.office-report-table');
  const exportButton = h('button.btn.primary', { type: 'button', disabled: true }, 'Download office CSV');
  const columns = ['Office', 'Time zone', 'Local date', 'Open matters', 'Pending matters', 'Closed matters',
    'Hours logged', 'Currency', 'Expenses logged', 'Bills issued', 'Payments recorded', 'Outstanding through end'];
  let rows = [];
  const values = (row, money) => [row.name, row.zone, row.localDate, row.open, row.pending,
    row.closed, formatHoursDecimal(row.minutes), row.currency,
    ...[row.expenses, row.billed, row.received, row.balance].map((amount) => money(amount, row.currency))];
  function render() {
    exportButton.disabled = true;
    const range = { from: from.value, to: to.value };
    if (!range.from || !range.to || range.to < range.from) {
      view.textContent = 'Choose the start and end dates.';
      return;
    }
    try {
      rows = report(range);
      view.replaceChildren(h('table',
        h('thead', h('tr', columns.map((column) => h('th', { scope: 'col' }, column)))),
        h('tbody', rows.map((row) => {
          const [name, ...cells] = values(row, formatMoney);
          return h('tr', h('th', { scope: 'row' }, name), cells.map((cell) => h('td', String(cell))));
        })),
      ));
      exportButton.disabled = false;
    } catch (failure) {
      view.textContent = failure.message;
    }
  }
  from.addEventListener('change', render);
  to.addEventListener('change', render);
  exportButton.addEventListener('click', () => downloadCsv(
    `legal-offices-${from.value}_${to.value}.csv`,
    [['From', 'Until', ...columns],
      ...rows.map((row) => [from.value, to.value, ...values(row, (amount) => (amount / 100).toFixed(2))])],
  ));
  render();
  openDialog({
    title: 'Office report', size: 'wide',
    body: h('div.stack',
      h('p', 'Dates apply in each office’s calendar. Matter counts show current status. Billing amounts stay in the office’s currency.'),
      h('div.row.gap-4', field('From', from), field('Until', to)), view),
    footer: exportButton,
  });
}
