import { ArgumentsHost, Catch, ExceptionFilter, HttpException, Logger } from '@nestjs/common';
import type { Response } from 'express';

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
      res.status(status).json({ statusCode: status, ...payload });
      return;
    }

    const code = (exception as PgError)?.code;
    const mapped: Record<string, [number, string]> = {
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
