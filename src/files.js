/** Browser-local document bytes saved with the editable case project. */
import { newId } from './core/ids.js';

export const MAX_BYTES = 50 * 1024 * 1024;
let memory = new Map(); // project path -> Blob
const urlCache = new Map(); // path -> object URL

function safeName(name) {
  return (
    String(name || 'file')
      .replace(/[^\w.\- ]+/g, '_')
      .replace(/\.{2,}/g, '.')
      .slice(-100) || 'file'
  );
}

/** Store one Blob or File; resolves the file reference. */
export function currentProjectFiles() {
  return memory;
}

export async function saveFile(file, { folder = 'firm', name, files = memory } = {}) {
  const fileName = name || file.name || 'document';
  if (file.size > MAX_BYTES) throw new Error(`${fileName} is larger than 50 MB.`);
  const path = `docs/${safeName(folder)}/${newId()}-${safeName(fileName)}`;
  const type = file.type || guessType(fileName);
  files.set(path, file);
  return { path, name: fileName, type, size: file.size };
}

export async function readFile(ref) {
  let blob = memory.get(ref.path);
  if (!blob && typeof ref.demoText === 'string') blob = new Blob([ref.demoText], { type: 'text/plain' });
  if (!blob) throw new Error('Document bytes are unavailable.');
  if (ref.type && blob.type !== ref.type) blob = new Blob([blob], { type: ref.type });
  return blob;
}

// Object URLs share the app's origin, so opening one as a page (in a frame or
// a new tab) runs its scripts with the project's browser origin. Only passive
// types keep their type; SVG becomes a data: URL, which has no origin.
const PASSIVE_TYPES = /^(image\/(png|jpeg|gif|webp|avif)|application\/pdf)$/i;

/** URL for viewing a file. Cached for the session. */
export async function fileUrl(ref) {
  if (urlCache.has(ref.path)) return urlCache.get(ref.path);
  const scope = memory;
  let blob = await readFile(ref);
  let url;
  if (/^image\/svg\+xml$/i.test(blob.type)) url = `data:image/svg+xml;base64,${await toBase64(blob)}`;
  else {
    if (!PASSIVE_TYPES.test(blob.type)) blob = new Blob([blob], { type: 'application/octet-stream' });
    url = URL.createObjectURL(blob);
  }
  if (scope === memory) urlCache.set(ref.path, url);
  else if (url.startsWith('blob:')) URL.revokeObjectURL(url);
  return url;
}

export async function deleteFile(ref) {
  memory.delete(ref.path);
  const url = urlCache.get(ref.path);
  if (url?.startsWith('blob:')) URL.revokeObjectURL(url);
  urlCache.delete(ref.path);

}

export function isPreviewable(type) {
  return /^(image\/(png|jpe?g|gif|webp|svg\+xml)|application\/pdf|text\/(plain|html|csv|markdown))$/i.test(type || '');
}

export function guessType(name) {
  const ext = String(name).split('.').pop().toLowerCase();
  return (
    {
      pdf: 'application/pdf',
      doc: 'application/msword',
      docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      xls: 'application/vnd.ms-excel',
      xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      txt: 'text/plain',
      md: 'text/markdown',
      csv: 'text/csv',
      html: 'text/html',
      htm: 'text/html',
      png: 'image/png',
      jpg: 'image/jpeg',
      jpeg: 'image/jpeg',
      gif: 'image/gif',
      webp: 'image/webp',
      eml: 'message/rfc822',
    }[ext] || 'application/octet-stream'
  );
}

/** Icon name for a file type. */
export function fileIcon(type, name = '') {
  if (/^image\//.test(type)) return 'image';
  if (/pdf/.test(type)) return 'file';
  if (/sheet|excel|csv/.test(type) || /\.(xlsx?|csv)$/i.test(name)) return 'file-spreadsheet';
  return 'file-blank';
}

async function toBase64(blob) {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let bin = '';
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}

export function replaceProjectFiles(files) {
  for(const url of urlCache.values()) URL.revokeObjectURL(url);
  urlCache.clear();
  memory = files;
}
export function projectFile(path, files = memory) { return files.get(path); }
