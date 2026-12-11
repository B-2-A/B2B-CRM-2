import { NotFoundException } from '@nestjs/common';
import type { PoolClient } from 'pg';
import type { AuthContext } from '../auth/auth.types';

export const has = (a: AuthContext, permission: string): boolean => a.permissions.includes(permission);

/** customers.read sees own customers only; customers.read_all sees the whole company. */
export const readsAllCustomers = (a: AuthContext): boolean => has(a, 'customers.read_all');

export const txCtx = (a: AuthContext) => ({ tenantId: a.tenantId, userId: a.userId });

/**
 * Child records (contacts, activities, tasks) inherit the visibility of their customer. A customer that
 * does not exist, belongs to another company, or belongs to another rep all answer the same 404.
 */
export async function assertCustomerVisible(c: PoolClient, a: AuthContext, customerId: string, opts: { activeOnly?: boolean } = {}): Promise<void> {
  const r = await c.query(
    `SELECT 1 FROM customers
      WHERE id = $1 AND ($2::boolean OR owner_membership_id = $3) AND ($4::boolean = false OR archived_at IS NULL)`,
    [customerId, readsAllCustomers(a), a.membershipId, opts.activeOnly ?? false],
  );
  if (!r.rows[0]) throw new NotFoundException('Customer not found');
}
