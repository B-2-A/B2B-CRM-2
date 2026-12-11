import { CanActivate, ExecutionContext, ForbiddenException, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { AuthedRequest } from './auth.types';
import { IS_PUBLIC_KEY, PERMISSIONS_KEY } from './decorators';

/** Runs after AuthGuard. Frontend visibility is never relied upon: this is the enforcement point. */
@Injectable()
export class PermissionsGuard implements CanActivate {
  constructor(private readonly reflector: Reflector) {}

  canActivate(context: ExecutionContext): boolean {
    const targets = [context.getHandler(), context.getClass()];
    if (this.reflector.getAllAndOverride<boolean>(IS_PUBLIC_KEY, targets)) return true;
    const required = this.reflector.getAllAndOverride<string[]>(PERMISSIONS_KEY, targets) ?? [];
    if (required.length === 0) return true;
    const auth = context.switchToHttp().getRequest<AuthedRequest>().auth;
    if (!auth || !required.every((p) => auth.permissions.includes(p))) throw new ForbiddenException('Insufficient permissions');
    return true;
  }
}
