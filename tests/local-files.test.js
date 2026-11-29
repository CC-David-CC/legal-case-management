// @vitest-environment jsdom
import { describe, it, expect } from 'vitest';
import { Blob as NodeBlob } from 'node:buffer';
import * as files from '../src/files.js';

globalThis.Blob = NodeBlob;

/** Object URLs minted by the app, with the Blob behind each one. */
function captureObjectUrls() {
  const blobs = new Map();
  let n = 0;
  URL.createObjectURL = (blob) => {
    const url = `blob:test/${++n}`;
    blobs.set(url, blob);
    return url;
  };
  URL.revokeObjectURL = (url) => blobs.delete(url);
  return blobs;
}

describe('document files', () => {
  it('never opens an uploaded file as an active page under the app origin', async () => {
    const blobs = captureObjectUrls();
    const html = '<script>alert(localStorage.getItem("test-session-key"))</script>';
    // A colleague's document record can claim any type and any name.
    const ref = await files.saveFile(new Blob([html], { type: 'text/html' }), { name: 'brief.pdf' });
    const url = await files.fileUrl({ ...ref, type: 'text/html' });
    expect(blobs.get(url).type).not.toMatch(/html|xml|svg/i);
    const svg = await files.saveFile(new Blob(['<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>'], { type: 'image/svg+xml' }), { name: 'logo.svg' });
    const svgUrl = await files.fileUrl(svg);
    // SVG can still be shown as an image, but only from an origin-less data: URL.
    expect(svgUrl.startsWith('data:image/svg+xml;base64,')).toBe(true);
    // Plain images and PDFs keep their type so they preview.
    const pdf = await files.saveFile(new Blob(['%PDF-1.4'], { type: 'application/pdf' }), { name: 'a.pdf' });
    expect(blobs.get(await files.fileUrl(pdf)).type).toBe('application/pdf');
    const png = await files.saveFile(new Blob(['x'], { type: 'image/png' }), { name: 'a.png' });
    expect(blobs.get(await files.fileUrl(png)).type).toBe('image/png');
  });
});
