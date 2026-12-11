import { Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import { LoggerModule } from 'nestjs-pino';
import { AuditModule } from './audit/audit.module';
import { AuthGuard } from './auth/auth.guard';
import { AuthModule } from './auth/auth.module';
import { PermissionsGuard } from './auth/permissions.guard';
import { getConfig } from './config/env';
import { ActivitiesModule } from './activities/activities.module';
import { CommonModule } from './common/idempotency';
import { ContactsModule } from './contacts/contacts.module';
import { CustomersModule } from './customers/customers.module';
import { ImportExportModule } from './import-export/import-export.module';
import { SearchModule } from './search/search.module';
import { TasksModule } from './tasks/tasks.module';
import { DbModule } from './db/db.module';
import { HealthController } from './health.controller';
import { MembersModule } from './members/members.module';

@Module({
  imports: [
    LoggerModule.forRoot({
      pinoHttp: {
        level: getConfig().logLevel,
        // Never log credentials or tokens.
        redact: ['req.headers.authorization', 'req.headers.cookie', 'res.headers["set-cookie"]'],
      },
    }),
    ThrottlerModule.forRoot([{ ttl: 60_000, limit: 300 }]),
    DbModule,
    CommonModule,
    AuthModule,
    // Must come before CustomersModule: its fixed routes (customers/export, customers/import/...) have to be
    // registered before CustomersController's `customers/:id`.
    ImportExportModule,
    CustomersModule,
    ContactsModule,
    ActivitiesModule,
    TasksModule,
    SearchModule,
    MembersModule,
    AuditModule,
  ],
  controllers: [HealthController],
  providers: [
    // Order matters: rate-limit -> authenticate -> authorize.
    { provide: APP_GUARD, useClass: ThrottlerGuard },
    { provide: APP_GUARD, useClass: AuthGuard },
    { provide: APP_GUARD, useClass: PermissionsGuard },
  ],
})
export class AppModule {}
