# Legal Case Management for WebOS

Open **Office → Legal Case Management** to organize clients, matters, appointments, and documents. Record time, expenses, billing, and account entries in the browser.

Save an editable `.legalcase` project, including attachments, in **My files**. Reopen it from Files when you return. Anon projects are temporary within the guest session.

With Node 24.22.3, run `npm ci`, `npm test -- --maxWorkers=2`, and `npm run build`. The JavaScript editor uses the WebOS Desktop document host. [Integration and physical phone replay](WEBOS.md)

[Original HeyPuter source revision](https://github.com/HeyPuter/everything/tree/4942b165249ac1bec4109063cee242824877309e/src/legal) · [MIT license](LICENSE) · [Third-party notices](public/legal)

Name the default office and add offices in the office bar. One editable project carries each office’s case records, schedules, timer, currency, and document bytes. The office report keeps logged work and billing in their original currencies. Save the project in My files to preserve the records and timer.
