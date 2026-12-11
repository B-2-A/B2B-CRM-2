/**
 * Normalisation used for duplicate detection. It mirrors the generated columns in migration 0002
 * (normalized_name, normalized_phone) so a value computed here compares equal to the stored one.
 */
export function normName(name: string): string {
  return name.replace(/\s+/g, ' ').trim().toLowerCase();
}

/** Digits only, leading "00" international prefix removed. Returns null when no digits remain. */
export function normPhone(phone?: string | null): string | null {
  if (!phone) return null;
  const digits = phone.replace(/[^0-9]/g, '').replace(/^00/, '');
  return digits === '' ? null : digits;
}

/** "https://www.Example.com/path" -> "example.com". */
export function websiteDomain(website?: string | null): string | null {
  if (!website) return null;
  const host = website.toLowerCase().replace(/^(https?:\/\/)?(www\.)?/, '').split('/')[0];
  return host === '' ? null : host;
}

/** Escapes LIKE/ILIKE wildcards in user input. */
export function escapeLike(s: string): string {
  return s.replace(/[\\%_]/g, (m) => `\\${m}`);
}
