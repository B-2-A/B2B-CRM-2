import { ArgumentsHost, Catch, ExceptionFilter, HttpException, Logger } from '@nestjs/common';
import type { Response } from 'express';
import { BusyException } from './concurrency';

interface PgError {
  code?: string;
}

/** Central error translation: never leaks internals, maps database errors to safe HTTP responses. */
@Catch()
export class AllExceptionsFilter implements ExceptionFilter {
  private readonly log = new Logger('Exceptions');

  catch(exception: unknown, host: ArgumentsHost): void {
    const res = host.switchToHttp().getResponse<Response>();

    if (exception instanceof HttpException) {
      const status = exception.getStatus();
      const body = exception.getResponse();
      const payload = typeof body === 'string' ? { message: body } : (body as Record<string, unknown>);
      if (exception instanceof BusyException) res.setHeader('Retry-After', String(exception.retryAfterSeconds));
      res.status(status).json({ statusCode: status, ...payload });
      return;
    }

    // Request-body parser failures (body-parser errors carry a `type`), e.g. an upload over the size limit.
    const bodyErr = (exception as { type?: string })?.type;
    if (bodyErr === 'entity.too.large') {
      res.status(413).json({ statusCode: 413, message: 'Request body is too large' });
      return;
    }
    if (bodyErr === 'entity.parse.failed' || bodyErr === 'encoding.unsupported' || bodyErr === 'request.aborted') {
      res.status(400).json({ statusCode: 400, message: 'Malformed request body' });
      return;
    }

    const code = (exception as PgError)?.code;

    // Connection-level PostgreSQL failures. The mapping is by exact SQLSTATE, never by timing or message text.
    //  * 25P04 transaction_timeout: PostgreSQL raises it only when transaction_timeout expires, and it has its own
    //    code (idle_in_transaction_session_timeout is 25P03, a restart or pg_terminate_backend is 57P01; tests pin
    //    this). The only place the application sets transaction_timeout is the import transaction's SET LOCAL
    //    (tests also pin that no role or database default exists), so this is a request-scoped timeout: 504, no
    //    Retry-After (retrying the identical oversized request would time out again). If an operator ever set a
    //    server-wide default, a 25P04 would still be a genuine timeout, so 504 stays truthful; it is never 503.
    //  * 57P01 / 57P02 / 57P03 (admin shutdown or terminated backend, crash recovery, starting up): the database
    //    itself went away mid-request. 503 with a short Retry-After is meaningful because the pool reconnects.
    //  * Everything else (including 25P03, which means a handler left a transaction idle: a bug, not an outage)
    //    stays an unclassified 500. Unrelated database errors are never turned into 503/504.
    if (code === '25P04') {
      res.status(504).json({ statusCode: 504, message: 'The operation took too long and was stopped' });
      return;
    }
    if (code === '57P01' || code === '57P02' || code === '57P03') {
      res.setHeader('Retry-After', '5');
      res.status(503).json({ statusCode: 503, message: 'The service is temporarily unavailable; try again shortly' });
      return;
    }

    const mapped: Record<string, [number, string]> = {
      '23514': [400, 'A value violates a data rule'],
      '23505': [409, 'Resource already exists'],
      '23503': [400, 'Referenced resource does not exist'],
      '22P02': [400, 'Malformed identifier'],
      '42501': [403, 'Forbidden'],
    };
    if (code && mapped[code]) {
      const [status, message] = mapped[code];
      res.status(status).json({ statusCode: status, message });
      return;
    }

    this.log.error(exception instanceof Error ? (exception.stack ?? exception.message) : String(exception));
    res.status(500).json({ statusCode: 500, message: 'Internal server error' });
  }
}
