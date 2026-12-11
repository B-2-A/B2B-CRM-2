import { BadRequestException } from '@nestjs/common';

/** Keyset (cursor) pagination. The timestamp travels as TEXT so PostgreSQL's microsecond precision is not lost. */
export interface Cursor {
  t: string;
  id: string;
}

const TS = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** SQL expression producing the cursor text for a timestamptz column. */
export const tsText = (col: string): string => `to_char(${col} AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`;

export function encodeCursor(c: Cursor): string {
  return Buffer.from(JSON.stringify(c)).toString('base64url');
}

export function decodeCursor(raw?: string): Cursor | undefined {
  if (!raw) return undefined;
  try {
    const o = JSON.parse(Buffer.from(raw, 'base64url').toString('utf8')) as Partial<Cursor>;
    if (typeof o.t === 'string' && typeof o.id === 'string' && TS.test(o.t) && UUID.test(o.id)) return { t: o.t, id: o.id };
  } catch {
    /* fall through */
  }
  throw new BadRequestException('Invalid cursor');
}

export function clampLimit(n: number | undefined, def = 50, max = 200): number {
  if (n === undefined || !Number.isFinite(n)) return def;
  return Math.min(Math.max(Math.trunc(n), 1), max);
}

/** Appends the "rows strictly after the cursor" condition (newest-first ordering) and its parameters. */
export function keysetClause(cursor: Cursor | undefined, params: unknown[], tsCol: string, idCol: string): string {
  if (!cursor) return '';
  params.push(cursor.t, cursor.id);
  return ` AND (${tsCol}, ${idCol}) < ($${params.length - 1}::timestamptz, $${params.length}::uuid)`;
}

/** Rows must be fetched with LIMIT limit+1 and include a `_cur_ts` column built with tsText(). */
export function toPage<T extends { id: string; _cur_ts: string }>(rows: T[], limit: number) {
  const more = rows.length > limit;
  const slice = rows.slice(0, limit);
  const last = slice[slice.length - 1];
  return {
    items: slice.map((r) => {
      const { _cur_ts, ...rest } = r;
      void _cur_ts;
      return rest;
    }),
    next_cursor: more && last ? encodeCursor({ t: last._cur_ts, id: last.id }) : null,
  };
}
