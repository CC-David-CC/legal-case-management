# Legal Case Management on WebOS

The source comes from src/legal at HeyPuter/everything revision 4942b165249ac1bec4109063cee242824877309e. The root MIT license, locked dependencies and third-party notices accompany this checkout. Run npm ci, npm test -- --maxWorkers=2 --testTimeout=30000, then npm run build.

The .legalcase project wraps the versioned upstream legal backup and embeds matter document bytes. webos/index.mjs mounts the WebOS document host and uses the shared project adapter to save accepted revisions through the Files gateway. webos/editor.js uses mountJsonProject and projectAttachments in the host to validate and replace projects, preserve pending changes and encode files. The PostgreSQL preview checks office, client, matter and billing relationships on every accepted save. **Team projects** uses existing WebOS business membership and project grants. Sharing gives the named worker access to the entire project, including every office and its confidential notes. [Storage and grants](server/POSTGRES.md)

The native legal views handle matter history, time and billing locally. Time tracking, invoicing and trust accounting overlap other applications. Firm invitations, external sending and payment services are separate candidates.

## Physical phone replay

1. Sign in, choose Management → Client Services → Legal Case Management and add a test contact. From that contact create a matter with a description and practice area. Open Documents and upload a test file.
2. Save as Legal case review, close and sign in again. Open the project from Legal Case Management, find the matter and check the associated contact and attachment.
3. Edit the matter description. Keep the edit pending while another session accepts a newer revision. Try saving the older revision, then use Save as to keep the draft separately. Download the accepted project and import it as a new draft.
4. In Anon, create a different contact, save the project and reopen it from My files. Open a fresh guest session and check that the saved guest project and account files are absent.
