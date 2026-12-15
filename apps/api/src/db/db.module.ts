import { Global, Module } from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { DbService } from './db.service';
import { RetentionService } from './retention.service';

@Global()
@Module({ providers: [DbService, AuditService, RetentionService], exports: [DbService, AuditService, RetentionService] })
export class DbModule {}
