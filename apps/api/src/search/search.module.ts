import { Controller, Get, Injectable, Module, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Transform } from 'class-transformer';
import { IsString, Length } from 'class-validator';
import type { AuthContext } from '../auth/auth.types';
import { Auth, RequirePermissions } from '../auth/decorators';
import { has, readsAllCustomers, txCtx } from '../common/access';
import { escapeLike, normName, normPhone } from '../common/normalize';
import { DbService } from '../db/db.service';

export class SearchQuery {
  @Transform(({ value }) => (typeof value === 'string' ? value.trim() : value)) @IsString() @Length(2, 100) q!: string;
}

const LIMIT = 20;

/**
 * Global search over customers and contacts. Ranking (highest first): exact phone or e-mail match,
 * then name similarity (pg_trgm), then substring and full-text hits. Every query runs under the
 * caller's tenant (row-level security) AND the record-level rule: reps only see their own customers,
 * and contacts follow the visibility of their customer.
 */
@Injectable()
export class SearchService {
  constructor(private readonly db: DbService) {}

  search(a: AuthContext, rawQuery: string) {
    const nq = normName(rawQuery);
    const digits = normPhone(rawQuery);
    const phone = digits && digits.length >= 6 ? digits : null; // short digit strings are not phone numbers
    const email = rawQuery.includes('@') ? rawQuery : null;
    const like = `%${escapeLike(nq)}%`;
    const all = readsAllCustomers(a);

    return this.db.tx(txCtx(a), async (c) => {
      const customers = await c.query(
        `SELECT c.id, c.name, c.city, c.phone, c.email, c.status, c.owner_membership_id,
                round(GREATEST(
                  CASE WHEN $1::text IS NOT NULL AND c.normalized_phone LIKE $1::text || '%' THEN 1.0 ELSE 0 END,
                  CASE WHEN $2::citext IS NOT NULL AND c.email = $2::citext THEN 1.0 ELSE 0 END,
                  similarity(c.normalized_name, $3::text),
                  CASE WHEN c.normalized_name LIKE $4::text THEN 0.6 ELSE 0 END,
                  CASE WHEN c.search @@ plainto_tsquery('simple', $3::text) THEN 0.5 ELSE 0 END
                )::numeric, 3)::float8 AS score
           FROM customers c
          WHERE c.archived_at IS NULL
            AND ($5::boolean OR c.owner_membership_id = $6)
            AND (   ($1::text IS NOT NULL AND c.normalized_phone LIKE $1::text || '%')
                 OR ($2::citext IS NOT NULL AND c.email = $2::citext)
                 OR c.normalized_name % $3::text
                 OR c.normalized_name LIKE $4::text
                 OR c.search @@ plainto_tsquery('simple', $3::text))
          ORDER BY score DESC, c.name ASC, c.id ASC
          LIMIT ${LIMIT}`,
        [phone, email, nq, like, all, a.membershipId],
      );

      let contacts: unknown[] = [];
      if (has(a, 'contacts.read')) {
        const r = await c.query(
          `SELECT ct.id, ct.customer_id, ct.full_name, ct.job_title, ct.phone, ct.email,
                  round(GREATEST(
                    CASE WHEN $1::text IS NOT NULL AND ct.normalized_phone LIKE $1::text || '%' THEN 1.0 ELSE 0 END,
                    CASE WHEN $2::citext IS NOT NULL AND ct.email = $2::citext THEN 1.0 ELSE 0 END,
                    similarity(ct.normalized_name, $3::text),
                    CASE WHEN ct.normalized_name LIKE $4::text THEN 0.6 ELSE 0 END
                  )::numeric, 3)::float8 AS score
             FROM contacts ct JOIN customers cu ON cu.id = ct.customer_id
            WHERE ct.archived_at IS NULL AND cu.archived_at IS NULL
              AND ($5::boolean OR cu.owner_membership_id = $6)
              AND (   ($1::text IS NOT NULL AND ct.normalized_phone LIKE $1::text || '%')
                   OR ($2::citext IS NOT NULL AND ct.email = $2::citext)
                   OR ct.normalized_name % $3::text
                   OR ct.normalized_name LIKE $4::text)
            ORDER BY score DESC, ct.full_name ASC, ct.id ASC
            LIMIT ${LIMIT}`,
          [phone, email, nq, like, all, a.membershipId],
        );
        contacts = r.rows;
      }
      return { customers: customers.rows, contacts };
    });
  }
}

@ApiTags('search')
@ApiBearerAuth()
@Controller('search')
export class SearchController {
  constructor(private readonly svc: SearchService) {}

  @RequirePermissions('customers.read') @Get()
  search(@Auth() a: AuthContext, @Query() q: SearchQuery) {
    return this.svc.search(a, q.q);
  }
}

@Module({ controllers: [SearchController], providers: [SearchService] })
export class SearchModule {}
