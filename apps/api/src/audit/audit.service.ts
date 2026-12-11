import { Injectable } from '@nestjs/common';
import { PoolClient } from 'pg';

export interface AuditEntry {
  tenantId: string;
  actorUserId?: string;
  action: string;
  entityType?: string;
  entityId?: string;
  /** Must never contain secrets, passwords, tokens or full personal records. */
  metadata?: Record<string, unknown>;
  ip?: string;
}

@Injectable()
export class AuditService {
  /** Written inside the caller's transaction so the audit record and the change commit atomically. */
  async record(client: PoolClient, e: AuditEntry): Promise<void> {
    // seq, prev_hash, hash and created_at are assigned by the database trigger (hash chain).
    await client.query(
      `INSERT INTO audit_log (tenant_id, actor_user_id, action, entity_type, entity_id, metadata, ip)
       VALUES ($1,$2,$3,$4,$5,$6,$7)`,
      [e.tenantId, e.actorUserId ?? null, e.action, e.entityType ?? null, e.entityId ?? null, JSON.stringify(e.metadata ?? {}), e.ip ?? null],
    );
  }
}
