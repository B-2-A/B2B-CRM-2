/**
 * Builds the SET list of a dynamic UPDATE. Column names are always literals from our own code,
 * never from user input; values are always bound parameters.
 */
export class UpdateBuilder {
  readonly params: unknown[];
  readonly sets: string[] = [];
  changed = 0;

  /** `initial` are the fixed parameters ($1..$n) already used by the caller's WHERE clause. */
  constructor(initial: unknown[]) {
    this.params = [...initial];
  }

  set(column: string, value: unknown): void {
    this.params.push(value);
    this.sets.push(`${column} = $${this.params.length}`);
    this.changed++;
  }

  /** Adds the optimistic-locking bookkeeping and returns the final SET clause. */
  finish(): string {
    return [...this.sets, 'updated_at = now()', 'version = version + 1'].join(', ');
  }
}
