import { HttpException, HttpStatus } from '@nestjs/common';

/** 429 for "the server is busy, retry later". The exception filter turns `retryAfterSeconds` into a Retry-After header. */
export class BusyException extends HttpException {
  constructor(message: string, readonly retryAfterSeconds: number) {
    super(message, HttpStatus.TOO_MANY_REQUESTS);
  }
}

/**
 * Caps how many heavy jobs run at once in this process, so a few large imports cannot take every pooled
 * database connection and starve normal traffic. Excess callers are told to retry instead of queueing
 * (queued work would hold HTTP connections and memory). A slot is released when the job settles, whether it
 * succeeded or threw. A client that disconnects does not cancel the job, so its slot stays taken until the
 * job finishes (jobs are bounded by the per-transaction timeout set by the caller).
 */
export class ConcurrencyLimiter {
  private active = 0;
  constructor(private readonly max: number, private readonly retryAfterSeconds = 30) {}

  async run<T>(fn: () => Promise<T>): Promise<T> {
    if (this.active >= this.max) {
      throw new BusyException('The server is busy with other imports; try again shortly', this.retryAfterSeconds);
    }
    this.active++;
    try {
      return await fn();
    } finally {
      this.active--;
    }
  }
}
