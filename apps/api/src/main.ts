import 'reflect-metadata';
import { DocumentBuilder, SwaggerModule } from '@nestjs/swagger';
import { createApp } from './app.factory';
import { getConfig } from './config/env';

async function bootstrap(): Promise<void> {
  const app = await createApp();
  const cfg = getConfig();
  if (process.env.NODE_ENV !== 'production') {
    const doc = SwaggerModule.createDocument(app, new DocumentBuilder().setTitle('Field Sales CRM API').setVersion('0.1.0').addBearerAuth().build());
    SwaggerModule.setup('docs', app, doc);
  }
  app.enableShutdownHooks();
  await app.listen(cfg.port, cfg.host);
}

void bootstrap();
