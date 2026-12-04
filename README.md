# Legal Case Management for WebOS

Open **Management → Client Services → Legal Case Management** to organize clients, matters, appointments, and documents. Record time, expenses, billing, and account entries in the browser.

Signed in, use **Save**, **Save as** and **Open** inside Legal Case Management. PostgreSQL keeps your workspace’s accepted matter, time and billing records. **Download** exports an editable `.legalcase` with its exact attachments. **Import** opens a portable project as a draft. Existing `.legalcase` entries in **My files** still open in the app. **Team projects** uses current WebOS business membership and project grants. In Anon, use temporary **My files** for the life of your guest session.

With Node 24.22.3, run `npm ci`, `npm test -- --maxWorkers=2`, and `npm run build`. The JavaScript editor uses the WebOS Desktop document host. [Integration and physical phone replay](WEBOS.md)

[Original HeyPuter source revision](https://github.com/HeyPuter/everything/tree/4942b165249ac1bec4109063cee242824877309e/src/legal) · [MIT license](LICENSE) · [Third-party notices](public/legal)

Name the default office and add offices in the office bar. One editable project carries each office’s case records, schedules, timer, currency, and document bytes. The office report keeps logged work and billing in their original currencies. Save the project to retain the records and timer.
