import { describe, expect, it } from 'vitest';
import { ApiError } from '../../src/errors.js';
import { buildPage, decodeCursor, encodeCursor } from '../../src/pagination.js';
import { detectImageContentType } from '../../src/rooms/service.js';
import { generateResetCode } from '../../src/users/service.js';

describe('pagination helpers', () => {
  it('encodes and decodes a valid cursor', () => {
    const encoded = encodeCursor({
      key: 'Asha Example',
      id: '00000000-0000-4000-8000-000000000001',
    });
    expect(decodeCursor(encoded)).toEqual({
      key: 'Asha Example',
      id: '00000000-0000-4000-8000-000000000001',
    });
  });

  it('rejects malformed cursors with 400 invalid_request', () => {
    for (const bad of [
      'not-valid-base64!',
      Buffer.from('not-json').toString('base64url'),
      Buffer.from(JSON.stringify({ key: 'a' })).toString('base64url'),
      Buffer.from(JSON.stringify({ key: 123, id: 'abc' })).toString(
        'base64url',
      ),
      Buffer.from(JSON.stringify({ key: 'a', id: '' })).toString('base64url'),
    ]) {
      expect(() => decodeCursor(bad)).toThrow(ApiError);
    }
  });

  it('builds pages with nextCursor only when limit + 1 rows are returned', () => {
    const rows = [
      { id: '1', name: 'A' },
      { id: '2', name: 'B' },
      { id: '3', name: 'C' },
    ];
    const page1 = buildPage(rows, 2, (r) => ({ key: r.name, id: r.id }));
    expect(page1.items).toHaveLength(2);
    expect(page1.nextCursor).not.toBeNull();

    const page2 = buildPage(rows.slice(0, 2), 2, (r) => ({
      key: r.name,
      id: r.id,
    }));
    expect(page2.items).toHaveLength(2);
    expect(page2.nextCursor).toBeNull();
  });
});

describe('detectImageContentType', () => {
  it('detects PNG, JPEG, and WebP from magic bytes', () => {
    expect(
      detectImageContentType(
        Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00]),
      ),
    ).toBe('image/png');
    expect(
      detectImageContentType(Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00])),
    ).toBe('image/jpeg');
    expect(
      detectImageContentType(
        Buffer.concat([
          Buffer.from('RIFF', 'ascii'),
          Buffer.from([0, 0, 0, 0]),
          Buffer.from('WEBP', 'ascii'),
        ]),
      ),
    ).toBe('image/webp');
  });

  it('rejects SVG, HTML, and empty buffers', () => {
    expect(
      detectImageContentType(Buffer.from('<svg></svg>', 'utf8')),
    ).toBeNull();
    expect(
      detectImageContentType(
        Buffer.from('<html><body>hi</body></html>', 'utf8'),
      ),
    ).toBeNull();
    expect(detectImageContentType(Buffer.alloc(0))).toBeNull();
  });
});

describe('generateResetCode', () => {
  it('generates 10-character codes without look-alike characters', () => {
    for (let i = 0; i < 20; i++) {
      const code = generateResetCode();
      expect(code).toHaveLength(10);
      expect(code).not.toMatch(/[0O1IL]/);
    }
  });
});
