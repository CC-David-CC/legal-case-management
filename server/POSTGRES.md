# Legal Case Management PostgreSQL storage

The Files gateway uses the same Legal Case Management codec for account catalog projects and named `.legalcase` entries.

WebOS Files recognizes `.legalcase` and generates the editable document from the exact accepted revision. The PostgreSQL preview validates each office separately, then commits its changed records, original attachment references and Files revision in one transaction. Workspaces use the existing WebOS account and project boundaries.

## Keys and dependencies

- A Files owner and item identify the project. Its ordinal identifies the accepted edition and determines the portable project ID. Within the file, the primary office has a reserved key. Additional offices use their own native IDs, which also determine their timers, reports and time zones.
- The office key and collection identify the scope of each record ID. A position is an independent fact. A bill line uses its bill and line ID, and its position determines the exported order. The three currencies in the rehearsal reuse some native IDs across offices and never share their fiscal facts.
- A field path identifies one property of a record at an accepted revision. Object and array markers keep shape, while members have their own rows. Matter contacts, time entries, notes, deadlines, attachments and bill lines are separate relationships. Adding a note leaves those other facts untouched. The line-to-activity link determines the reverse current bill allocation. An issued line can retain an archived activity identifier when the current work entry was removed. A void bill retains all its original lines and releases the activity link.
- Foreign keys scope live matter, client, billing, payment and account links by owner, item and office. Records must also resolve the applicable links in the accepted edition. The local editor retains the names and IDs of archived participants as portable history. A payment belongs to its issued bill and matter. The lines, currency, issue and due dates of an accepted issued or void bill stay fixed. An issued bill can be marked sent or voided. A voided bill cannot be reissued in place.
- Money fields use PostgreSQL `bigint` with a bound that the existing JavaScript document represents exactly. The carrier claim tests the calculation of an issued line from 75 minutes at 10,000 cents per hour, rounded in the office’s currency. The supplier's separate postage and the unrelated grocery invoice stay outside this bill.
- The office and path identify an attachment use. The server verifies size and hash before storing the original under its SHA-256. Multiple offices can refer to the same original byte sequence. Regenerating a document reconstructs its metadata and original bytes. Routine saves store no serialized project copy.

## Authorization and recovery

The codec runs behind the authenticated Files API. Its runtime role cannot read the app tables directly. Team projects uses existing WebOS project grants. A read grant lets a worker keep a copy. An edit grant lets them submit a saved copy against its accepted source revision. A stale submission and a stale personal save both retain the newer accepted edition and the separate draft. Revocation withdraws access to the shared project and leaves the delivered personal copy in its owner’s account. The mounted editor links the local author record to the immutable WebOS subject. A recycled username cannot take over the previous author record. Files also records the actual session actor on the accepted revision.

The isolated SQL replay in `server/tests/native.py` checks the storage, relationships, financial invariants, stale revisions and account boundary using the carrier-claim ZIP and synthetic regional records. The original bill has no carrier payment. An addressed cross-business evidence exchange uses the existing Records workflow.

### Account retirement

Retirement keeps the exact revisions that recorded an issued or void bill, a sent marker, or a payment or transaction change. Team submissions and addressed exchanges also retain the accepted editions they reference. Team archive access requires current membership and an explicit existing project grant. Other private editions, unused record and office keys, and unreferenced attachment uses are removed. Files reclaims a byte object when its last reference is gone.
