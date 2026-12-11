import { BadRequestException } from '@nestjs/common';

export const ZIP_LIMITS = { maxEntries: 200, maxTotalUncompressed: 50 * 1024 * 1024, maxEntryUncompressed: 25 * 1024 * 1024, maxRatio: 200 } as const;

/**
 * Defensive pre-check for .xlsx uploads (an .xlsx is a zip): reads ONLY the fixed-width size fields of the zip
 * central directory and rejects archives that declare a decompressed size, entry count or compression ratio
 * beyond our limits, BEFORE any library inflates them. It does not interpret file contents.
 * Anything it cannot read with certainty is rejected.
 */
export function assertSafeZip(buf: Buffer): void {
  const bad = () => new BadRequestException('The .xlsx file is not acceptable (unsupported or oversized archive)');
  // End-of-central-directory record: last 22 bytes + up to 64 KiB comment.
  let eocd = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 65_535); i--) {
    if (buf.readUInt32LE(i) === 0x06054b50) { eocd = i; break; }
  }
  if (eocd < 0) throw bad();
  const entries = buf.readUInt16LE(eocd + 10);
  const cdSize = buf.readUInt32LE(eocd + 12);
  const cdOffset = buf.readUInt32LE(eocd + 16);
  if (entries === 0 || entries > ZIP_LIMITS.maxEntries || entries === 0xffff || cdOffset === 0xffffffff || cdOffset + cdSize > buf.length) throw bad();

  let pos = cdOffset;
  let total = 0;
  for (let n = 0; n < entries; n++) {
    if (pos + 46 > buf.length || buf.readUInt32LE(pos) !== 0x02014b50) throw bad();
    const usize = buf.readUInt32LE(pos + 24);
    if (usize === 0xffffffff || usize > ZIP_LIMITS.maxEntryUncompressed) throw bad(); // zip64 or oversized entry
    total += usize;
    if (total > ZIP_LIMITS.maxTotalUncompressed) throw bad();
    pos += 46 + buf.readUInt16LE(pos + 28) + buf.readUInt16LE(pos + 30) + buf.readUInt16LE(pos + 32);
  }
  if (total / Math.max(1, buf.length) > ZIP_LIMITS.maxRatio) throw bad();
}
