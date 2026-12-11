# ADR 0004: CRM core, import/export and upload security

- Status: Accepted (Phase 2)
- Date: 2026-12-12

## Context

Phase 2 adds customers (full field set), contacts, activities, tasks, search, and CSV/XLSX import and export. Import takes untrusted files from users; export is the easiest way to exfiltrate a company's whole customer base. Both need explicit limits.

## Decisions

### Visibility
- `customers.read` means "customers I own"; `customers.read_all` means the whole company. Contacts, activities and tasks inherit the visibility of their customer, enforced in SQL joins, not in application code.
- A record the caller may not see returns 404, never 403, so existence is not disclosed.
- Row-level security (ADR 0002) remains the backstop for every new table. Composite foreign keys `(tenant_id, id)` stop a row from pointing at another tenant's parent.

### Concurrency and offline safety
- Every mutable table has `version`. Updates must send the version they read; a mismatch returns 409 with the current copy.
- `Idempotency-Key` on customer creation makes a retried request return the original result. The key row commits in the same transaction as the change; a transaction-scoped advisory lock serialises concurrent requests with the same key. Reusing a key with a different body returns 422. `idempotency_keys` has no UPDATE grant by design.

### Duplicates
- Create returns 409 `possible_duplicates` when the normalised phone or email matches, the website domain matches, or the name is similar (trigram 0.8 anywhere, 0.6 in the same city). `?force=true` overrides and is audited.
- A rep who cannot see the matching customer learns only that a match exists (`hidden: true`).
- The thresholds are heuristics and will need tuning on real data.

### Search
- `GET /search?q=` over customers and contacts. Ranking: exact phone/e-mail, then name similarity, then substring and full-text. Minimum 2 characters, 20 results per type, `LIKE` wildcards escaped.
- Index usage at realistic data volume is not yet verified (the test table is too small for the planner to choose the trigram indexes); that belongs to load testing in Phase 8.

### Import
- Two steps: `POST /v1/customers/import/preview` validates and stages rows (`import_jobs.staged_rows`, under RLS, visible only to the uploader), then `POST .../:jobId/commit` writes them in one transaction (all-or-nothing). Previews expire after one hour; expired staged data is wiped.
- The file is sent as the raw request body with `?filename=`. This avoids a multipart parser dependency. Body parser limit: **5 MB** (413 beyond it).
- Only `.csv` and `.xlsx`. The extension must match the content: `.xlsx` must start with the zip signature; `.csv` must be NUL-free, not a zip, and valid UTF-8. `.xls` and `.xlsm` are rejected.
- Limits: 5,000 data rows, 30 columns, 10,000 characters per cell, 20 s parse timeout.
- The tenant and owner never come from the file. Imported customers are owned by the importer.
- Row errors report row numbers and rule messages only, never cell contents. Duplicates (against existing data and inside the file) are flagged in the preview and skipped at commit unless `include_duplicates` is sent.
- Audit entries carry counts only, no personal data.
- Permission `customers.import` (admin, manager). Reps have no import or export by default.

### XLSX libraries and zip-bomb guard
- Maintained libraries rather than custom parsing: `read-excel-file` 9.3.26 (read), `write-excel-file` 4.1.13 (write), `csv-parse` 7.0.3 (CSV). Exact pins. Neither XLSX library evaluates formulas.
- We import `write-excel-file/universal-single-thread` (fflate-based) instead of `/node`, which would load `archiver-node`. That avoids two ESM-only dependencies and a `minimatch` advisory. `archiver-node` is still installed, so the two moderate `minimatch` advisories it pulls in (GHSA-g3hv-75wg-m249, GHSA-c859-jr93-m5j4) are resolved with scoped pnpm overrides in the root `package.json` (`archiver-node>minimatch` and `readdir-glob>minimatch` pinned to 11.0.12). The overrides are scoped to those paths so other tools keep their own `minimatch`. `pnpm audit --prod` reported no known vulnerabilities after the change.
- `common/zip-guard.ts` reads only fixed-width size fields of the zip central directory and rejects archives declaring more than 200 entries, 25 MB per entry, 50 MB in total or a 200:1 ratio, before any library inflates them. This is a bounds-checked size check, not a parser of file contents.
- Tested with a crafted bomb (about 600 MB declared, under 1 MB uploaded): rejected in about 12 ms with about 1 MB memory growth. A bomb whose headers lie about sizes was also tested: the library rejected it with about 39 MB growth. Without the guard the honest bomb grew process memory by about 1 GB, which is why the guard exists.

### Export
- `GET /v1/customers/export?format=csv|xlsx` plus filters. Needs `customers.export`, returns only customers the caller can see, capped at 20,000 rows, and writes an audit entry (format, row count, number of filters).
- **Formula injection:** any cell beginning with `=`, `+`, `-`, `@`, tab or CR is prefixed with `'` in both CSV and XLSX. Import removes that prefix again so an export round-trips. Effect: exported phone numbers beginning with `+` appear as `'+971...` in spreadsheets; this is deliberate.
- CSV is UTF-8 with a BOM so Excel shows Arabic correctly.

## Consequences and known limits
- The client must send raw bodies for uploads; a multipart form will be rejected.
- A preview does not lock the data: a customer created between preview and commit is not re-checked for duplication.
- The zip guard trusts declared sizes only as an early filter; lying headers are handled by the library, not by us. If either library is later found vulnerable, `pnpm audit` and CI must catch it; there is no antivirus scanning of uploads.
- Not verified: behaviour under load, very large legitimate workbooks near the limits, exotic Excel features (merged cells, multiple sheets: only the first sheet is read).
