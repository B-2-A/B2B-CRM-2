import {
  BadRequestException, Body, Controller, Get, GoneException, HttpCode, Injectable, Module, NotFoundException, Param,
  ParseUUIDPipe, Post, Query, Req, Res, StreamableFile,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { plainToInstance, Transform } from 'class-transformer';
import { IsBoolean, IsIn, IsOptional, IsString, IsUUID, Length, Matches, MaxLength, validateSync } from 'class-validator';
import type { Request, Response } from 'express';
import { parse as parseCsv } from 'csv-parse/sync';
import { readSheet } from 'read-excel-file/node';
// The "universal" build zips with fflate; the "/node" build pulls in archiver-node (ESM-only deps and a
// minimatch advisory), which we do not need.
import writeXlsx from 'write-excel-file/universal-single-thread';
import { AuditService } from '../audit/audit.service';
import type { AuthContext } from '../auth/auth.types';
import { Auth, ClientIp, RequirePermissions } from '../auth/decorators';
import { readsAllCustomers, txCtx } from '../common/access';
import { neutralizeCell, restoreCell, toCsv } from '../common/csv-safe';
import { BusyException, ConcurrencyLimiter } from '../common/concurrency';
import { normName, normPhone } from '../common/normalize';
import { assertSafeZip } from '../common/zip-guard';
import { CreateCustomerDto, findCustomerDuplicates, insertCustomerRow } from '../customers/customers.module';
import { DbService } from '../db/db.service';

/** Hard limits for untrusted uploads. The 5 MB byte limit is enforced by the body parser (app.factory.ts). */
export const IMPORT_LIMITS = { maxBytes: 5 * 1024 * 1024, maxRows: 5000, maxCols: 30, maxCell: 10_000, parseTimeoutMs: 20_000, reportCap: 100 } as const;
const EXPORT_MAX_ROWS = 20_000;
const FIELD_ERROR_CAP = 5;

/** The fixed template. Header matching ignores case, spaces and hyphens; a few friendly aliases are accepted. */
export const COLUMNS = ['name', 'phone', 'email', 'website', 'address_line', 'city', 'country', 'latitude', 'longitude', 'category', 'status', 'source', 'notes', 'tags'] as const;
type Col = (typeof COLUMNS)[number];
const ALIASES: Record<string, Col> = {
  company: 'name', customer: 'name', customer_name: 'name', company_name: 'name', mobile: 'phone', telephone: 'phone',
  address: 'address_line', lat: 'latitude', lng: 'longitude', lon: 'longitude', long: 'longitude', tag: 'tags',
};
const SAMPLE_ROW = ['Al Noor Trading', '+971 4 123 4567', 'info@alnoor.example', 'https://alnoor.example', 'Street 5', 'Dubai', 'AE', '25.2048', '55.2708', 'retail', 'lead', 'trade-show', 'Prefers morning visits', 'vip;dubai'];

const headerKey = (h: string): string => h.trim().toLowerCase().replace(/[\s\-]+/g, '_');

export class PreviewQuery {
  @IsString() @Length(1, 255) @Matches(/\.(csv|xlsx)$/i, { message: 'filename must end with .csv or .xlsx (.xls and .xlsm are not supported)' }) filename!: string;
}
export class FormatQuery {
  @IsOptional() @IsIn(['csv', 'xlsx']) format?: 'csv' | 'xlsx';
}
export class ExportQuery extends FormatQuery {
  @IsOptional() @IsIn(['lead', 'active', 'inactive']) status?: string;
  @IsOptional() @IsString() @MaxLength(80) category?: string;
  @IsOptional() @IsUUID() owner?: string;
  @IsOptional() @Transform(({ value }) => (typeof value === 'string' ? value.trim().toLowerCase() : value)) @IsString() @MaxLength(50) tag?: string;
  @IsOptional() @IsString() @MaxLength(120) city?: string;
  @IsOptional() @Transform(({ value }) => value === 'true' || value === true) @IsBoolean() include_archived?: boolean;
}
export class CommitBody {
  @IsOptional() @IsBoolean() include_duplicates?: boolean;
}

interface StagedRow { row: number; dto: CreateCustomerDto; duplicate: boolean }

function cellText(v: unknown): string {
  if (v === null || v === undefined) return '';
  if (v instanceof Date) return Number.isNaN(v.getTime()) ? '' : v.toISOString().slice(0, 10);
  return String(v).trim();
}

/** Decodes an upload into a grid of strings after content checks. Never evaluates formulas or macros. */
export async function readGrid(buf: Buffer, filename: string): Promise<string[][]> {
  const isXlsx = /\.xlsx$/i.test(filename);
  const isZip = buf.length > 4 && buf[0] === 0x50 && buf[1] === 0x4b && buf[2] === 0x03 && buf[3] === 0x04;
  if (buf.length === 0) throw new BadRequestException('The file is empty');
  let grid: unknown[][];

  if (isXlsx) {
    if (!isZip) throw new BadRequestException('The file content is not a valid .xlsx workbook');
    assertSafeZip(buf); // zip-bomb guard: runs before any library inflates the archive
    try {
      const timeout = new Promise<never>((_, rej) => setTimeout(() => rej(new Error('timeout')), IMPORT_LIMITS.parseTimeoutMs).unref());
      grid = (await Promise.race([readSheet(buf), timeout])) as unknown[][];
    } catch {
      throw new BadRequestException('The .xlsx file could not be read (corrupt, unsupported or too complex)');
    }
  } else {
    if (isZip || buf.subarray(0, 8192).includes(0)) throw new BadRequestException('The file content is not a valid CSV text file');
    let text: string;
    try {
      text = new TextDecoder('utf-8', { fatal: true }).decode(buf);
    } catch {
      throw new BadRequestException('CSV files must be UTF-8 encoded');
    }
    const firstLine = text.replace(/^﻿/, '').split(/\r?\n/, 1)[0] ?? '';
    const count = (ch: string) => firstLine.split(ch).length - 1;
    const delimiter = [',', ';', '\t'].reduce((best, ch) => (count(ch) > count(best) ? ch : best), ',');
    try {
      grid = parseCsv(text, { delimiter, bom: true, skip_empty_lines: true, relax_column_count: true, max_record_size: 200_000 }) as string[][];
    } catch {
      throw new BadRequestException('The CSV file is malformed');
    }
  }

  if (grid.length === 0) throw new BadRequestException('The file has no rows');
  if (grid.length - 1 > IMPORT_LIMITS.maxRows) throw new BadRequestException(`Too many rows (maximum ${IMPORT_LIMITS.maxRows}); split the file`);
  const out = grid.map((r) => (Array.isArray(r) ? r : []).map(cellText));
  if (out.some((r) => r.length > IMPORT_LIMITS.maxCols)) throw new BadRequestException(`Too many columns (maximum ${IMPORT_LIMITS.maxCols})`);
  if (out.some((r) => r.some((c) => c.length > IMPORT_LIMITS.maxCell))) throw new BadRequestException('A cell is too long');
  return out;
}

/** Maps header cells to template columns; returns column index per template column plus ignored headers. */
export function mapHeaders(header: string[]): { index: Map<Col, number>; ignored: string[] } {
  const index = new Map<Col, number>();
  const ignored: string[] = [];
  header.forEach((raw, i) => {
    const k = headerKey(raw);
    if (k === '') return;
    const col = (COLUMNS as readonly string[]).includes(k) ? (k as Col) : ALIASES[k];
    if (col && !index.has(col)) index.set(col, i);
    else ignored.push(raw.slice(0, 50));
  });
  if (!index.has('name')) throw new BadRequestException('The file needs a "name" column');
  return { index, ignored: ignored.slice(0, 20) };
}

function rowToDto(cells: string[], index: Map<Col, number>): { dto?: CreateCustomerDto; errors: string[] } {
  const raw: Record<string, unknown> = {};
  for (const [col, i] of index) {
    const v = restoreCell((cells[i] ?? '').trim());
    if (v === '') continue;
    if (col === 'latitude' || col === 'longitude') raw[col] = Number(v);
    else if (col === 'tags') raw[col] = v.split(/[;,|]/).map((t) => t.trim()).filter(Boolean);
    else if (col === 'status') raw[col] = v.toLowerCase();
    else raw[col] = v;
  }
  const inst = plainToInstance(CreateCustomerDto, raw);
  const errs = validateSync(inst, { whitelist: true, forbidNonWhitelisted: true });
  const errors = errs.flatMap((e) => Object.values(e.constraints ?? {})).slice(0, FIELD_ERROR_CAP);
  if ((inst.latitude === undefined) !== (inst.longitude === undefined)) errors.push('latitude and longitude must be provided together');
  return errors.length ? { errors } : { dto: inst, errors };
}

const EXPORT_SELECT = `c.name, c.phone, c.email, c.website, c.address_line, c.city, c.country,
  ST_Y(c.location::geometry) AS latitude, ST_X(c.location::geometry) AS longitude, c.category, c.status, c.source, c.notes,
  COALESCE((SELECT string_agg(t.tag, ';' ORDER BY t.tag) FROM customer_tags t WHERE t.customer_id = c.id), '') AS tags`;

async function buildFile(rows: unknown[][], format: 'csv' | 'xlsx'): Promise<{ body: Buffer; type: string }> {
  if (format === 'csv') return { body: toCsv(rows), type: 'text/csv; charset=utf-8' };
  const sheet = rows.map((r) => r.map((v) => { const s = neutralizeCell(v); return s === '' ? null : s; }));
  const body = Buffer.from(await writeXlsx(sheet).toArrayBuffer());
  return { body, type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' };
}

/** Upper bound for one import transaction (PostgreSQL 17+); statement_timeout only limits single statements. */
const TX_TIMEOUT_SQL = "SET LOCAL transaction_timeout = '180s'";

@Injectable()
export class ImportExportService {
  /** At most 2 previews/commits at once per process; each holds a database connection for its whole run. */
  private readonly heavy = new ConcurrencyLimiter(2);

  constructor(private readonly db: DbService, private readonly audit: AuditService) {}

  template(format: 'csv' | 'xlsx') { return buildFile([[...COLUMNS], SAMPLE_ROW], format); }

  async preview(a: AuthContext, body: unknown, filename: string, ip?: string) {
    if (!Buffer.isBuffer(body) || body.length === 0) {
      throw new BadRequestException('Send the file as the raw request body (Content-Type: application/octet-stream, text/csv or the .xlsx type)');
    }
    // The spreadsheet parse is CPU and memory heavy, so it runs inside the same cap as the database work.
    return this.heavy.run(async () => {
    const grid = await readGrid(body, filename);
    const { index, ignored } = mapHeaders(grid[0]);
    const dataRows = grid.slice(1).map((cells, i) => ({ row: i + 2, cells })).filter((r) => r.cells.some((c) => c !== ''));
    if (dataRows.length === 0) throw new BadRequestException('The file has a header but no data rows');

    return this.db.tx(txCtx(a), async (c) => {
      await c.query(TX_TIMEOUT_SQL);
      // Drop staged data of expired previews (they hold personal data).
      await c.query("UPDATE import_jobs SET staged_rows = NULL, status = 'expired' WHERE expires_at < now() AND staged_rows IS NOT NULL");

      const staged: StagedRow[] = [];
      const errors: Array<{ row: number; messages: string[] }> = [];
      const duplicates: Array<{ row: number; reasons: string[] }> = [];
      let errorCount = 0;
      let duplicateCount = 0;
      const seen = new Set<string>();

      for (const { row, cells } of dataRows) {
        const { dto, errors: msgs } = rowToDto(cells, index);
        if (!dto) {
          errorCount++;
          if (errors.length < IMPORT_LIMITS.reportCap) errors.push({ row, messages: msgs });
          continue;
        }
        const reasons: string[] = [];
        const keys = [
          normPhone(dto.phone) ? `p:${normPhone(dto.phone)}` : null,
          dto.email ? `e:${dto.email.toLowerCase()}` : null,
          `n:${normName(dto.name)}|${(dto.city ?? '').toLowerCase()}`,
        ].filter((k): k is string => k !== null);
        if (keys.some((k) => seen.has(k))) reasons.push('in_file');
        keys.forEach((k) => seen.add(k));
        for (const d of await findCustomerDuplicates(c, a, dto)) reasons.push(...d.reasons);
        const duplicate = reasons.length > 0;
        if (duplicate) {
          duplicateCount++;
          if (duplicates.length < IMPORT_LIMITS.reportCap) duplicates.push({ row, reasons: [...new Set(reasons)] });
        }
        staged.push({ row, dto, duplicate });
      }

      const job = await c.query(
        `INSERT INTO import_jobs (tenant_id, created_by, kind, file_name, row_count, valid_count, error_count, error_report, staged_rows)
         VALUES ($1, $2, 'customers', $3, $4, $5, $6, $7, $8) RETURNING id, expires_at`,
        [a.tenantId, a.userId, filename.slice(0, 255), dataRows.length, staged.length, errorCount, JSON.stringify(errors), JSON.stringify(staged)],
      );
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'customers.import_previewed', entityType: 'import_job', entityId: job.rows[0].id, ip,
        metadata: { rows: dataRows.length, valid: staged.length, errors: errorCount, duplicates: duplicateCount },
      });
      return {
        job_id: job.rows[0].id as string, file_name: filename, expires_at: job.rows[0].expires_at as string,
        row_count: dataRows.length, valid_count: staged.length, duplicate_count: duplicateCount, error_count: errorCount,
        errors, duplicates, ignored_columns: ignored,
      };
    });
    });
  }

  getJob(a: AuthContext, jobId: string) {
    return this.db.tx(txCtx(a), async (c) => {
      const r = await c.query(
        `SELECT id, file_name, status, row_count, valid_count, error_count, error_report AS errors, expires_at, created_at, committed_at
           FROM import_jobs WHERE id = $1 AND created_by = $2`,
        [jobId, a.userId],
      );
      if (!r.rows[0]) throw new NotFoundException('Import not found');
      return r.rows[0];
    });
  }

  async commit(a: AuthContext, jobId: string, includeDuplicates: boolean, ip?: string) {
    try {
      const result = await this.heavy.run(() => this.db.tx(txCtx(a), async (c) => {
        await c.query(TX_TIMEOUT_SQL);
        const r = await c.query(
          `SELECT status, staged_rows, (expires_at < now()) AS expired FROM import_jobs WHERE id = $1 AND created_by = $2 FOR UPDATE`,
          [jobId, a.userId],
        );
        const job = r.rows[0];
        if (!job) throw new NotFoundException('Import not found');
        if (job.status === 'committed') throw new BadRequestException('This import was already committed');
        if (job.expired || job.status === 'expired' || !job.staged_rows) {
          await c.query("UPDATE import_jobs SET status = 'expired', staged_rows = NULL WHERE id = $1", [jobId]);
          return { expired: true as const };
        }
        if (job.status !== 'previewed') throw new BadRequestException(`This import cannot be committed (status: ${job.status})`);

        let imported = 0;
        let skipped = 0;
        for (const s of job.staged_rows as StagedRow[]) {
          if (s.duplicate && !includeDuplicates) { skipped++; continue; }
          await insertCustomerRow(c, a, plainToInstance(CreateCustomerDto, s.dto));
          imported++;
        }
        await c.query("UPDATE import_jobs SET status = 'committed', staged_rows = NULL, committed_at = now() WHERE id = $1", [jobId]);
        await this.audit.record(c, {
          tenantId: a.tenantId, actorUserId: a.userId, action: 'customers.import_committed', entityType: 'import_job', entityId: jobId, ip,
          metadata: { imported, skipped_duplicates: skipped, included_duplicates: includeDuplicates },
        });
        return { expired: false as const, imported, skipped_duplicates: skipped };
      }));
      if (result.expired) throw new GoneException('This import preview has expired; upload the file again');
      return { job_id: jobId, imported: result.imported, skipped_duplicates: result.skipped_duplicates };
    } catch (e) {
      // All-or-nothing: the transaction above rolled back. Record that this job failed and drop its staged data.
      // Expected rejections (bad request, not found, gone, busy/429) leave the job as it was.
      if (!(e instanceof BadRequestException || e instanceof NotFoundException || e instanceof GoneException || e instanceof BusyException)) {
        await this.db.tx(txCtx(a), (c) =>
          c.query("UPDATE import_jobs SET status = 'failed', staged_rows = NULL WHERE id = $1 AND status = 'previewed'", [jobId]),
        ).catch(() => undefined);
      }
      throw e;
    }
  }

  async export(a: AuthContext, q: ExportQuery, ip?: string) {
    const format = q.format ?? 'csv';
    const rows = await this.db.tx(txCtx(a), async (c) => {
      const params: unknown[] = [readsAllCustomers(a), a.membershipId];
      let where = 'WHERE ($1::boolean OR c.owner_membership_id = $2)';
      if (!q.include_archived) where += ' AND c.archived_at IS NULL';
      const add = (sql: string, v: unknown) => { params.push(v); where += ` AND ${sql.replace('?', `$${params.length}`)}`; };
      if (q.status) add('c.status = ?', q.status);
      if (q.category) add('c.category = ?', q.category);
      if (q.owner) add('c.owner_membership_id = ?', q.owner);
      if (q.city) add('lower(c.city) = lower(?)', q.city);
      if (q.tag) add('EXISTS (SELECT 1 FROM customer_tags t WHERE t.customer_id = c.id AND t.tag = ?)', q.tag);
      params.push(EXPORT_MAX_ROWS + 1);
      const r = await c.query(`SELECT ${EXPORT_SELECT} FROM customers c ${where} ORDER BY c.created_at, c.id LIMIT $${params.length}`, params);
      if (r.rows.length > EXPORT_MAX_ROWS) throw new BadRequestException(`More than ${EXPORT_MAX_ROWS} customers match; narrow the filters`);
      await this.audit.record(c, {
        tenantId: a.tenantId, actorUserId: a.userId, action: 'customers.exported', entityType: 'customer', ip,
        metadata: { format, row_count: r.rows.length, filters_used: [q.status, q.category, q.owner, q.city, q.tag, q.include_archived].filter((x) => x !== undefined).length },
      });
      return r.rows as Array<Record<Col, unknown>>;
    });
    const grid = [[...COLUMNS], ...rows.map((r) => COLUMNS.map((col) => r[col] ?? ''))];
    return { ...(await buildFile(grid, format)), format };
  }
}

const stamp = () => new Date().toISOString().slice(0, 10).replace(/-/g, '');

@ApiTags('import-export')
@ApiBearerAuth()
@Controller('customers')
export class ImportExportController {
  constructor(private readonly svc: ImportExportService) {}

  @RequirePermissions('customers.import') @Get('import/template')
  async template(@Query() q: FormatQuery, @Res({ passthrough: true }) res: Response) {
    const f = q.format ?? 'csv';
    const file = await this.svc.template(f);
    res.set({ 'Content-Type': file.type, 'Content-Disposition': `attachment; filename="customers-template.${f}"` });
    return new StreamableFile(file.body);
  }

  /** Upload the file as the raw request body; the file name (for type detection) goes in ?filename=. */
  @RequirePermissions('customers.import') @HttpCode(200) @Post('import/preview')
  preview(@Auth() a: AuthContext, @Req() req: Request, @Query() q: PreviewQuery, @ClientIp() ip?: string) {
    return this.svc.preview(a, req.body, q.filename, ip);
  }

  @RequirePermissions('customers.import') @Get('import/:jobId')
  job(@Auth() a: AuthContext, @Param('jobId', ParseUUIDPipe) jobId: string) {
    return this.svc.getJob(a, jobId);
  }

  @RequirePermissions('customers.import') @HttpCode(200) @Post('import/:jobId/commit')
  commit(@Auth() a: AuthContext, @Param('jobId', ParseUUIDPipe) jobId: string, @Body() body: CommitBody, @ClientIp() ip?: string) {
    return this.svc.commit(a, jobId, body.include_duplicates === true, ip);
  }

  @RequirePermissions('customers.export') @Get('export')
  async export(@Auth() a: AuthContext, @Query() q: ExportQuery, @Res({ passthrough: true }) res: Response, @ClientIp() ip?: string) {
    const file = await this.svc.export(a, q, ip);
    res.set({ 'Content-Type': file.type, 'Content-Disposition': `attachment; filename="customers-${stamp()}.${file.format}"` });
    return new StreamableFile(file.body);
  }
}

@Module({ controllers: [ImportExportController], providers: [ImportExportService] })
export class ImportExportModule {}
