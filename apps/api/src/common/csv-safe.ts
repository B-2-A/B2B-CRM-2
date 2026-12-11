/**
 * Spreadsheet-injection (CSV/formula injection) defence for exports.
 * A cell whose text starts with = + - @ TAB or CR is interpreted as a formula by Excel / LibreOffice /
 * Google Sheets, so on export we prefix such cells with a single quote, which forces plain text.
 * On import the quote is removed again, so an exported file round-trips unchanged.
 */
const DANGEROUS = /^[=+\-@\t\r]/;

export function neutralizeCell(v: unknown): string {
  const s = v === null || v === undefined ? '' : String(v);
  return DANGEROUS.test(s) ? `'${s}` : s;
}

/** Reverses neutralizeCell for text that came from one of our own exports. */
export function restoreCell(s: string): string {
  return /^'[=+\-@\t\r]/.test(s) ? s.slice(1) : s;
}

/** RFC 4180 field quoting. Input must already be neutralised. */
export function csvField(s: string): string {
  return /[",\r\n;]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

/** Builds a CSV document (CRLF rows) with a UTF-8 BOM so Excel opens Arabic text correctly. */
export function toCsv(rows: unknown[][]): Buffer {
  const body = rows.map((r) => r.map((v) => csvField(neutralizeCell(v))).join(',')).join('\r\n') + '\r\n';
  return Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from(body, 'utf8')]);
}
