import { Controller, Get } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { Public } from './auth/decorators';
import { DbService } from './db/db.service';

@ApiTags('health')
@Controller('health')
export class HealthController {
  constructor(private readonly db: DbService) {}

  @Public() @Get()
  async health() {
    await this.db.tx({}, (c) => c.query('SELECT 1'));
    return { status: 'ok' };
  }
}
