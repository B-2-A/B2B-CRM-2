import { INestApplication } from '@nestjs/common';
import { randomBytes } from 'node:crypto';
import { Pool } from 'pg';
import request from 'supertest';
import { createApp } from '../src/app.factory';
import { getConfig } from '../src/config/env';

export const PASSWORD = 'Correct-Horse-Battery-9';

export async function bootApp(): Promise<INestApplication> {
  const app = await createApp();
  await app.init();
  return app;
}

export const http = (app: INestApplication) => request(app.getHttpServer());

export const uniq = (p: string) => `${p}-${randomBytes(4).toString('hex')}`;

export interface Company {
  name: string;
  email: string;
  accessToken: string;
  refreshToken: string;
  tenantId: string;
  userId: string;
}

export async function registerCompany(app: INestApplication, label: string): Promise<Company> {
  const email = `${uniq(label)}@example.test`;
  const name = `${label} Co ${uniq('c')}`;
  const res = await http(app).post('/v1/auth/register').send({ companyName: name, email, password: PASSWORD });
  if (res.status !== 201) throw new Error(`register failed: ${res.status} ${JSON.stringify(res.body)}`);
  const me = await http(app).get('/v1/auth/me').set('Authorization', `Bearer ${res.body.accessToken}`);
  return { name, email, accessToken: res.body.accessToken, refreshToken: res.body.refreshToken, tenantId: me.body.tenantId, userId: me.body.userId };
}

export const bearer = (t: string) => ({ Authorization: `Bearer ${t}` });

export async function login(app: INestApplication, email: string, password = PASSWORD) {
  return http(app).post('/v1/auth/login').send({ email, password });
}

/** Creates a member (as the admin) and returns their login tokens. */
export async function addMember(app: INestApplication, adminToken: string, roleKey: 'manager' | 'rep' | 'admin', label: string) {
  const email = `${uniq(label)}@example.test`;
  const res = await http(app).post('/v1/members').set(bearer(adminToken)).send({ email, password: PASSWORD, roleKey });
  if (res.status !== 201) throw new Error(`addMember failed: ${res.status} ${JSON.stringify(res.body)}`);
  const l = await login(app, email);
  if (l.status !== 200) throw new Error(`member login failed: ${l.status} ${JSON.stringify(l.body)}`);
  return { email, membershipId: res.body.id as string, accessToken: l.body.accessToken as string, refreshToken: l.body.refreshToken as string };
}

/** A raw pool connected as the APPLICATION role (crm_app) for direct row-level-security tests. */
export function appPool(): Pool {
  const c = getConfig().pg;
  return new Pool({ host: c.host, port: c.port, database: c.database, user: c.user, password: c.password, max: 2 });
}
