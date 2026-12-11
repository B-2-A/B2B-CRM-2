import { BadRequestException, Global, Injectable, Module, UnprocessableEntityException } from '@nestjs/common';
import { createHash } from 'node:crypto';
import type { PoolClient } from 'pg';
import type { AuthContext } from '../auth/auth.types';

const KEY = /^[A-Za-z0-9_\-:.]{8,128}$/;

/**
 * Makes create requests safe to replay (needed for offline clients that retry after a lost response).
 * Runs inside the SAME transaction as the mutation: the key row commits atomically with the change,
 * and a transaction-scoped advisory lock serialises concurrent requests carrying the same key.
 */
@Injectable()
export class IdempotencyService {
  async run<T>(c: PoolClient, a: AuthContext, key: string | undefined, route: string, body: unknown, exec: () => Promise<T>): Promise<T> {
    if (key === undefined || key === '') return exec();
    if (!KEY.test(key)) throw new BadRequestException('Invalid Idempotency-Key');

    const hash = createHash('sha256').update(JSON.stringify(body ?? null)).digest('hex');
    await c.query('SELECT pg_advisory_xact_lock(hashtextextended($1, 0))', [`${a.tenantId}:${route}:${key}`]);

    const existing = await c.query(
      'SELECT request_hash, user_id, response_body FROM idempotency_keys WHERE key = $1 AND route = $2',
      [key, route],
    );
    const row = existing.rows[0];
    if (row) {
      if (row.request_hash !== hash || row.user_id !== a.userId) {
        throw new UnprocessableEntityException('Idempotency-Key was already used with a different request');
      }
      return row.response_body as T;
    }

    const result = await exec();
    await c.query(
      `INSERT INTO idempotency_keys (tenant_id, key, route, user_id, request_hash, response_status, response_body)
       VALUES ($1, $2, $3, $4, $5, 201, $6)`,
      [a.tenantId, key, route, a.userId, hash, JSON.stringify(result ?? null)],
    );
    return result;
  }
}

@Global()
@Module({ providers: [IdempotencyService], exports: [IdempotencyService] })
export class CommonModule {}
