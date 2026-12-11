import type { Request } from 'express';

/** Identity established server-side from a verified token + live database state. */
export interface AuthContext {
  userId: string;
  tenantId: string;
  membershipId: string;
  sessionId: string;
  roleKey: string;
  permissions: string[];
}

export interface AuthedRequest extends Request {
  auth?: AuthContext;
}

export interface TokenPair {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
  tokenType: 'Bearer';
}
