import { INestApplication } from '@nestjs/common';
import { crc32, deflateRawSync } from 'node:zlib';
import { Pool } from 'pg';
import { readSheet } from 'read-excel-file/node';
import writeXlsxRaw from 'write-excel-file/universal-single-thread';

const writeXlsx = (rows: Parameters<typeof writeXlsxRaw>[0]) => ({ toBuffer: async () => Buffer.from(await writeXlsxRaw(rows).toArrayBuffer()) });
import { addMember, appPool, bearer, bootApp, Company, http, registerCompany, uniq } from './helpers';

type Member = Awaited<ReturnType<typeof addMember>>;
const XLSX_TYPE = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
const HEADER = 'name,phone,email,website,address_line,city,country,latitude,longitude,category,status,source,notes,tags';

/** Minimal zip writer used only to craft hostile test files (deflate entries with a declared size). */
function craftZip(entries: Array<{ name: string; data: Buffer; uncompressedSize?: number }>): Buffer {
  const locals: Buffer[] = [];
  const centrals: Buffer[] = [];
  let offset = 0;
  for (const e of entries) {
    const packed = deflateRawSync(e.data);
    const usize = e.uncompressedSize ?? e.data.length;
    const name = Buffer.from(e.name);
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(0, 6); lh.writeUInt16LE(8, 8);
    lh.writeUInt32LE(crc32(e.data) >>> 0, 14); lh.writeUInt32LE(packed.length, 18); lh.writeUInt32LE(usize, 22); lh.writeUInt16LE(name.length, 26);
    const local = Buffer.concat([lh, name, packed]);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt16LE(8, 10);
    ch.writeUInt32LE(crc32(e.data) >>> 0, 16); ch.writeUInt32LE(packed.length, 20); ch.writeUInt32LE(usize, 24); ch.writeUInt16LE(name.length, 28);
    ch.writeUInt32LE(offset, 42);
    centrals.push(Buffer.concat([ch, name]));
    locals.push(local);
    offset += local.length;
  }
  const cd = Buffer.concat(centrals);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, cd, end]);
}

describe('Customer import / export', () => {
  let app: INestApplication;
  let pool: Pool;
  let A: Company;
  let B: Company;
  let manager: Member;
  let rep: Member;

  const upload = (token: string, filename: string, body: Buffer | string, type = 'application/octet-stream') =>
    http(app).post(`/v1/customers/import/preview?filename=${encodeURIComponent(filename)}`).set(bearer(token)).set('Content-Type', type).send(body);
  const commit = (token: string, jobId: string, body: object = {}) => http(app).post(`/v1/customers/import/${jobId}/commit`).set(bearer(token)).send(body);
  const list = async (token: string, q = '') => (await http(app).get(`/v1/customers?limit=200${q}`).set(bearer(token))).body.items as Array<Record<string, any>>;
  const csv = (...rows: string[]) => Buffer.from(`﻿${HEADER}\r\n${rows.join('\r\n')}\r\n`, 'utf8');

  beforeAll(async () => {
    app = await bootApp();
    pool = appPool();
    A = await registerCompany(app, 'ieA');
    B = await registerCompany(app, 'ieB');
    manager = await addMember(app, A.accessToken, 'manager', 'iemgr');
    rep = await addMember(app, A.accessToken, 'rep', 'ierep');
  });
  afterAll(async () => {
    await pool.end();
    await app.close();
  });

  describe('permissions', () => {
    it('reps cannot import, export or download the template; managers can', async () => {
      expect((await upload(rep.accessToken, 'x.csv', csv('Nope'))).status).toBe(403);
      expect((await http(app).get('/v1/customers/export').set(bearer(rep.accessToken))).status).toBe(403);
      expect((await http(app).get('/v1/customers/import/template').set(bearer(rep.accessToken))).status).toBe(403);
      expect((await http(app).get('/v1/customers/export').set(bearer(manager.accessToken))).status).toBe(200);
      expect((await http(app).get('/v1/customers/import/template').set(bearer(manager.accessToken))).status).toBe(200);
      expect((await http(app).get('/v1/customers/export')).status).toBe(401);
    });

    it('serves a CSV and an XLSX template that import cleanly', async () => {
      const t = await http(app).get('/v1/customers/import/template?format=csv').set(bearer(manager.accessToken)).buffer(true).parse((res, cb) => {
        const chunks: Buffer[] = []; res.on('data', (d: Buffer) => chunks.push(d)); res.on('end', () => cb(null, Buffer.concat(chunks)));
      });
      expect(t.headers['content-disposition']).toMatch(/attachment; filename="customers-template\.csv"/);
      const pv = await upload(manager.accessToken, 'template.csv', t.body as Buffer);
      expect(pv.status).toBe(200);
      expect(pv.body).toMatchObject({ row_count: 1, valid_count: 1, error_count: 0 });
    });
  });

  describe('CSV import', () => {
    it('previews, then commits valid rows (Arabic text round-trips), owned by the importer', async () => {
      const tag = uniq('csv').replace('-', '');
      const pv = await upload(manager.accessToken, 'customers.csv', csv(
        `مؤسسة النور ${tag},+971 4 111 0001,noor-${tag}@x.test,https://noor-${tag}.test,شارع 5,دبي,ae,25.2,55.27,تجزئة,active,معرض,"ملاحظة, مع فاصلة",vip;دبي`,
        `Plain Trading ${tag},,,,,,,,,,,,,`,
        `,+971 4 111 0003,,,,,,,,,,,,`, // missing name
        `Bad Email ${tag},,not-an-email,,,,,,,,,,,`,
        `Half Point ${tag},,,,,,,25.2,,,,,,`,
      ));
      expect(pv.status).toBe(200);
      expect(pv.body).toMatchObject({ row_count: 5, valid_count: 2, error_count: 3, duplicate_count: 0 });
      expect(pv.body.errors.map((e: { row: number }) => e.row)).toEqual([4, 5, 6]);
      expect(JSON.stringify(pv.body.errors)).not.toContain(tag); // messages never echo cell contents

      const done = await commit(manager.accessToken, pv.body.job_id);
      expect(done.status).toBe(200);
      expect(done.body).toMatchObject({ imported: 2, skipped_duplicates: 0 });

      const rows = await list(manager.accessToken, `&q=${encodeURIComponent(tag)}`);
      const noor = rows.find((r) => r.name === `مؤسسة النور ${tag}`)!;
      expect(noor).toMatchObject({ city: 'دبي', country: 'AE', status: 'active', notes: 'ملاحظة, مع فاصلة', owner_membership_id: manager.membershipId });
      expect(noor.tags).toEqual(['vip', 'دبي']);
      expect(noor.latitude).toBeCloseTo(25.2);
    });

    it('accepts semicolon-delimited files and friendly header aliases', async () => {
      const tag = uniq('semi').replace('-', '');
      const body = Buffer.from(`Company;Mobile;Lat;Lng\n${`Semi ${tag}`};050 123 4567;24.5;54.4\n`, 'utf8');
      const pv = await upload(manager.accessToken, 'semi.csv', body, 'text/csv');
      expect(pv.body).toMatchObject({ valid_count: 1, error_count: 0 });
    });

    it('reports unknown columns as ignored, not an error', async () => {
      const pv = await upload(manager.accessToken, 'x.csv', Buffer.from(`name,favourite_colour\nIgnored Col ${uniq('i')},blue\n`));
      expect(pv.body.ignored_columns).toEqual(['favourite_colour']);
      expect(pv.body.valid_count).toBe(1);
    });

    it('flags duplicates (against existing data and inside the file); commit skips them unless told otherwise', async () => {
      const tag = uniq('dup').replace('-', '');
      const first = await upload(manager.accessToken, 'a.csv', csv(`Existing ${tag},+971 50 222 0001,,,,,,,,,,,,`));
      await commit(manager.accessToken, first.body.job_id);

      const pv = await upload(manager.accessToken, 'b.csv', csv(
        `Different Name ${tag},00971502220001,,,,,,,,,,,,`, // same phone as existing
        `Fresh One ${tag},,,,,,,,,,,,,`,
        `Fresh One ${tag},,,,,,,,,,,,,`, // repeated in the file
      ));
      expect(pv.body).toMatchObject({ valid_count: 3, duplicate_count: 2 });
      expect(pv.body.duplicates).toEqual([{ row: 2, reasons: ['phone'] }, { row: 4, reasons: ['in_file'] }]);

      const done = await commit(manager.accessToken, pv.body.job_id);
      expect(done.body).toMatchObject({ imported: 1, skipped_duplicates: 2 });

      const pv2 = await upload(manager.accessToken, 'c.csv', csv(`Existing ${tag},+971 50 222 0001,,,,,,,,,,,,`));
      const forced = await commit(manager.accessToken, pv2.body.job_id, { include_duplicates: true });
      expect(forced.body).toMatchObject({ imported: 1, skipped_duplicates: 0 });
    });

    it('cannot be committed twice, and a missing job is 404', async () => {
      const pv = await upload(manager.accessToken, 'x.csv', csv(`Once ${uniq('o')},,,,,,,,,,,,,`));
      expect((await commit(manager.accessToken, pv.body.job_id)).status).toBe(200);
      expect((await commit(manager.accessToken, pv.body.job_id)).status).toBe(400);
      expect((await commit(manager.accessToken, '00000000-0000-4000-8000-000000000000')).status).toBe(404);
    });
  });

  describe('XLSX import and export', () => {
    it('imports an .xlsx workbook (text cells, Arabic) and exports it back as .xlsx', async () => {
      const tag = uniq('x').replace('-', '');
      const wb = await writeXlsx([
        [...HEADER.split(',')],
        [`شركة الخليج ${tag}`, '+971 2 555 0000', `gulf-${tag}@x.test`, null, null, 'أبوظبي', 'AE', '24.45', '54.37', null, 'lead', null, null, 'tag1;tag2'],
      ]).toBuffer();
      const pv = await upload(manager.accessToken, 'book.xlsx', wb, XLSX_TYPE);
      expect(pv.status).toBe(200);
      expect(pv.body).toMatchObject({ row_count: 1, valid_count: 1, error_count: 0 });
      expect((await commit(manager.accessToken, pv.body.job_id)).body.imported).toBe(1);

      const ex = await http(app).get(`/v1/customers/export?format=xlsx&tag=tag1`).set(bearer(manager.accessToken)).buffer(true).parse((res, cb) => {
        const chunks: Buffer[] = []; res.on('data', (d: Buffer) => chunks.push(d)); res.on('end', () => cb(null, Buffer.concat(chunks)));
      });
      expect(ex.status).toBe(200);
      expect(ex.headers['content-type']).toContain('spreadsheetml.sheet');
      const grid = (await readSheet(ex.body as Buffer)) as unknown[][];
      expect(grid[0]).toEqual(HEADER.split(','));
      const row = grid.find((r) => r[0] === `شركة الخليج ${tag}`)!;
      expect(row[5]).toBe('أبوظبي');
      expect(row[13]).toBe('tag1;tag2');
    });

    it('rejects a file that is named .xlsx but is not a workbook, and a zip named .csv', async () => {
      expect((await upload(manager.accessToken, 'fake.xlsx', Buffer.from('name\nhello\n'))).status).toBe(400);
      const wb = await writeXlsx([['name'], ['x']]).toBuffer();
      expect((await upload(manager.accessToken, 'sneaky.csv', wb)).status).toBe(400);
    });

    it('rejects a corrupt workbook with a clean 400', async () => {
      const wb = await writeXlsx([['name'], ['x']]).toBuffer();
      const broken = Buffer.concat([wb.subarray(0, Math.floor(wb.length / 2)), Buffer.alloc(64, 7)]);
      const r = await upload(manager.accessToken, 'broken.xlsx', broken);
      expect(r.status).toBe(400);
      expect(JSON.stringify(r.body)).not.toMatch(/at .*\.js|node_modules/);
    });

    it('survives a zip bomb (about 400 MB of declared content in a ~0.5 MB file) without exhausting memory', async () => {
      const zeros = Buffer.alloc(100 * 1024 * 1024, 0);
      const names = ['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/_rels/workbook.xml.rels', 'xl/worksheets/sheet1.xml', 'xl/sharedStrings.xml'];
      const bomb = craftZip(names.map((name) => ({ name, data: zeros })));
      expect(bomb.length).toBeLessThan(5 * 1024 * 1024);
      (global as { gc?: () => void }).gc?.();
      const before = process.memoryUsage().rss;
      const started = Date.now();
      const r = await upload(manager.accessToken, 'bomb.xlsx', bomb, XLSX_TYPE);
      const grewMb = (process.memoryUsage().rss - before) / 1024 / 1024;
      // eslint-disable-next-line no-console
      console.log(`zip bomb (honest sizes): status ${r.status}, ${Date.now() - started} ms, rss growth ${grewMb.toFixed(0)} MB`);
      expect(r.status).toBe(400);
      expect(grewMb).toBeLessThan(150); // rejected from the central directory, nothing inflated
    }, 120_000);

    it('also survives a zip bomb whose headers LIE about the uncompressed size', async () => {
      const zeros = Buffer.alloc(100 * 1024 * 1024, 0);
      const names = ['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/_rels/workbook.xml.rels', 'xl/worksheets/sheet1.xml', 'xl/sharedStrings.xml'];
      const bomb = craftZip(names.map((name) => ({ name, data: zeros, uncompressedSize: 500 })));
      const before = process.memoryUsage().rss;
      const started = Date.now();
      const r = await upload(manager.accessToken, 'lying-bomb.xlsx', bomb, XLSX_TYPE);
      const grewMb = (process.memoryUsage().rss - before) / 1024 / 1024;
      // eslint-disable-next-line no-console
      console.log(`zip bomb (lying sizes): status ${r.status}, ${Date.now() - started} ms, rss growth ${grewMb.toFixed(0)} MB`);
      expect(r.status).toBe(400);
      expect(grewMb).toBeLessThan(700);
    }, 120_000);
  });

  describe('upload limits', () => {
    it.each([
      ['missing body', 'x.csv', Buffer.alloc(0)],
      ['header only', 'x.csv', Buffer.from(`${HEADER}\n`)],
      ['no name column', 'x.csv', Buffer.from('phone\n123456\n')],
      ['binary content', 'x.csv', Buffer.from([0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 1])],
      ['not UTF-8', 'x.csv', Buffer.from([0x6e, 0x61, 0x6d, 0x65, 0x0a, 0xff, 0xfe, 0x41, 0x0a])],
    ])('rejects %s with 400', async (_l, filename, body) => {
      expect((await upload(manager.accessToken, filename, body)).status).toBe(400);
    });

    it.each(['macro.xlsm', 'old.xls', 'notes.txt', 'noext'])('rejects the file name %s', async (filename) => {
      expect((await upload(manager.accessToken, filename, csv('Name only'))).status).toBe(400);
    });

    it('rejects more than 5,000 data rows', async () => {
      const rows = Array.from({ length: 5001 }, (_, i) => `R${i}`).join('\n');
      expect((await upload(manager.accessToken, 'big.csv', Buffer.from(`name\n${rows}\n`))).status).toBe(400);
    });

    it('rejects an upload larger than 5 MB', async () => {
      const r = await upload(manager.accessToken, 'huge.csv', Buffer.alloc(5 * 1024 * 1024 + 1024, 0x61));
      expect(r.status).toBe(413);
    });

    it('rejects a cell longer than the limit and too many columns', async () => {
      expect((await upload(manager.accessToken, 'x.csv', Buffer.from(`name\n${'a'.repeat(10_001)}\n`))).status).toBe(400);
      const wide = Array.from({ length: 31 }, (_, i) => `c${i}`).join(',');
      expect((await upload(manager.accessToken, 'x.csv', Buffer.from(`name,${wide}\nA,${wide}\n`))).status).toBe(400);
    });
  });

  describe('spreadsheet-formula injection', () => {
    const payloads = ['=HYPERLINK("http://evil.test","x")', '+SUM(1+1)', '-2+3', '@SUM(A1)', '\tTabbed'];

    it('neutralises dangerous leading characters on CSV and XLSX export, and restores them on re-import', async () => {
      const tag = uniq('inj').replace('-', '');
      const rows = payloads.map((p, i) => `"${(`${p} ${tag}${i}`).replace(/"/g, '""')}"`);
      const pv = await upload(manager.accessToken, 'inj.csv', Buffer.from(`name\n${rows.join('\n')}\n`));
      expect(pv.body).toMatchObject({ valid_count: 5, error_count: 0 });
      await commit(manager.accessToken, pv.body.job_id, { include_duplicates: true });

      const bin = (res: any, cb: any) => { const c: Buffer[] = []; res.on('data', (d: Buffer) => c.push(d)); res.on('end', () => cb(null, Buffer.concat(c))); };
      const csvRes = await http(app).get('/v1/customers/export?format=csv').set(bearer(manager.accessToken)).buffer(true).parse(bin);
      const text = (csvRes.body as Buffer).toString('utf8');
      expect(text.charCodeAt(0)).toBe(0xfeff); // BOM for Excel
      const lines = text.split('\r\n').filter((l) => l.includes(tag));
      expect(lines).toHaveLength(5);
      // The first field (name) of every exported row is safe; the four formula-looking payloads carry the quote prefix.
      // (The tab payload loses its leading tab on import because input is trimmed, so it is already harmless.)
      for (const l of lines) expect(/^"?[=+\-@\t\r]/.test(l)).toBe(false);
      expect(lines.filter((l) => /^"?'[=+\-@]/.test(l))).toHaveLength(4);

      const xlsxRes = await http(app).get('/v1/customers/export?format=xlsx').set(bearer(manager.accessToken)).buffer(true).parse(bin);
      const grid = (await readSheet(xlsxRes.body as Buffer)) as unknown[][];
      const mine = grid.filter((r) => String(r[0]).includes(tag));
      expect(mine).toHaveLength(5);
      expect(mine.filter((r) => /^'[=+\-@]/.test(String(r[0])))).toHaveLength(4);
      // Every name cell in the whole workbook is safe, not just ours.
      for (const r of grid.slice(1)) expect(/^[=+\-@\t\r]/.test(String(r[0] ?? ''))).toBe(false);

      // Round trip: re-importing the export restores the original text.
      const re = await upload(manager.accessToken, 'round.csv', csvRes.body as Buffer);
      expect(re.body.error_count).toBe(0);
      const stored = (await list(manager.accessToken, `&q=${tag}`)).map((c) => c.name);
      expect(stored.some((n: string) => n.startsWith('=HYPERLINK'))).toBe(true); // stored verbatim; neutralised only when leaving the system
    });
  });

  describe('export scope', () => {
    it('exports only what the caller may see, applies filters, and audits counts only', async () => {
      const tag = uniq('scope').replace('-', '');
      const mine = await http(app).post('/v1/customers?force=true').set(bearer(manager.accessToken)).send({ name: `ExpMine ${tag}`, status: 'active', phone: '+971 50 909 0909' });
      expect(mine.status).toBe(201);
      await http(app).post('/v1/customers?force=true').set(bearer(rep.accessToken)).send({ name: `ExpRep ${tag}`, status: 'lead' });

      const all = await http(app).get('/v1/customers/export?status=active').set(bearer(A.accessToken));
      expect(all.status).toBe(200);
      expect(all.text).toContain(`ExpMine ${tag}`);
      expect(all.text).not.toContain(`ExpRep ${tag}`);

      const bExport = await http(app).get('/v1/customers/export').set(bearer(B.accessToken));
      expect(bExport.text).not.toContain(tag);

      const log = await http(app).get('/v1/audit?limit=200').set(bearer(A.accessToken));
      const serialised = JSON.stringify(log.body);
      expect(log.body.map((r: { action: string }) => r.action)).toEqual(expect.arrayContaining(['customers.exported', 'customers.import_previewed', 'customers.import_committed']));
      expect(serialised).not.toContain(tag);
      expect(serialised).not.toContain('909 0909');
      expect((await http(app).get('/v1/audit/verify').set(bearer(A.accessToken))).body.valid).toBe(true);
    });
  });

  describe('isolation and job lifecycle', () => {
    it('another company, or another user in the same company, cannot read or commit an import job', async () => {
      const pv = await upload(manager.accessToken, 'x.csv', csv(`Private Job ${uniq('p')},,,,,,,,,,,,,`));
      const id = pv.body.job_id;
      expect((await http(app).get(`/v1/customers/import/${id}`).set(bearer(manager.accessToken))).status).toBe(200);
      for (const t of [B.accessToken, A.accessToken]) {
        expect((await http(app).get(`/v1/customers/import/${id}`).set(bearer(t))).status).toBe(404);
        expect((await commit(t, id)).status).toBe(404);
      }
      expect((await commit(manager.accessToken, id)).status).toBe(200);
    });

    it('an expired preview cannot be committed (410) and its staged data is wiped', async () => {
      const pv = await upload(manager.accessToken, 'x.csv', csv(`Expiring ${uniq('e')},,,,,,,,,,,,,`));
      const c = await pool.connect();
      try {
        await c.query('BEGIN');
        await c.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [A.tenantId, A.userId]);
        await c.query("UPDATE import_jobs SET expires_at = now() - interval '1 minute' WHERE id = $1", [pv.body.job_id]);
        await c.query('COMMIT');
      } finally { c.release(); }
      expect((await commit(manager.accessToken, pv.body.job_id)).status).toBe(410);
      const job = await http(app).get(`/v1/customers/import/${pv.body.job_id}`).set(bearer(manager.accessToken));
      expect(job.body.status).toBe('expired');
    });

    it('a failure during commit rolls back every row of the job (all-or-nothing)', async () => {
      const tag = uniq('atom').replace('-', '');
      const pv = await upload(manager.accessToken, 'x.csv', csv(`Atomic1 ${tag},,,,,,,,,,,,,`, `Atomic2 ${tag},,,,,,,,,,,,,`, `Atomic3 ${tag},,,,,,,,,,,,,`));
      // Corrupt the staged data directly (as the application role) so the 3rd row violates a database CHECK.
      const c = await pool.connect();
      try {
        await c.query('BEGIN');
        await c.query("SELECT set_config('app.tenant_id', $1, true), set_config('app.user_id', $2, true)", [A.tenantId, A.userId]);
        await c.query(
          `UPDATE import_jobs SET staged_rows = jsonb_set(staged_rows, '{2,dto,country}', '"ZZZZ"') WHERE id = $1`,
          [pv.body.job_id],
        );
        await c.query('COMMIT');
      } finally { c.release(); }

      const r = await commit(manager.accessToken, pv.body.job_id);
      expect(r.status).toBeGreaterThanOrEqual(400);
      expect((await list(manager.accessToken, `&q=${tag}`)).filter((x) => String(x.name).includes(tag))).toHaveLength(0);
      const job = await http(app).get(`/v1/customers/import/${pv.body.job_id}`).set(bearer(manager.accessToken));
      expect(job.body.status).toBe('failed');
    });
  });
});
