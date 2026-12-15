import { Body, Controller, Get, HttpCode, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import { authRateLimit } from '../config/env';
import { ChangePasswordDto, LoginDto, MfaEnableDto, MfaLoginDto, RefreshDto, RegisterDto } from './auth.dto';
import { AuthService } from './auth.service';
import type { AuthContext } from './auth.types';
import { Auth, ClientIp, Public } from './decorators';

const strict = { default: { limit: () => authRateLimit(), ttl: 60_000 } };

@ApiTags('auth')
@Controller('auth')
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Public() @Throttle(strict) @Post('register')
  register(@Body() dto: RegisterDto, @ClientIp() ip?: string) {
    return this.auth.register(dto, ip);
  }

  @Public() @Throttle(strict) @HttpCode(200) @Post('login')
  login(@Body() dto: LoginDto, @ClientIp() ip?: string) {
    return this.auth.login(dto, ip);
  }

  @Public() @Throttle(strict) @HttpCode(200) @Post('mfa/login')
  mfaLogin(@Body() dto: MfaLoginDto, @ClientIp() ip?: string) {
    return this.auth.mfaLogin(dto, ip);
  }

  @Public() @Throttle(strict) @HttpCode(200) @Post('refresh')
  refresh(@Body() dto: RefreshDto, @ClientIp() ip?: string) {
    return this.auth.refresh(dto, ip);
  }

  @ApiBearerAuth() @HttpCode(204) @Post('logout')
  async logout(@Auth() auth: AuthContext, @ClientIp() ip?: string) {
    await this.auth.logout(auth, ip);
  }

  @ApiBearerAuth() @Get('me')
  me(@Auth() auth: AuthContext) {
    return { userId: auth.userId, tenantId: auth.tenantId, role: auth.roleKey, permissions: auth.permissions };
  }

  /** Change the caller's own password. Revokes every OTHER session of this user in this company. */
  @ApiBearerAuth() @Throttle(strict) @HttpCode(204) @Post('change-password')
  async changePassword(@Auth() auth: AuthContext, @Body() dto: ChangePasswordDto, @ClientIp() ip?: string) {
    await this.auth.changePassword(auth, dto, ip);
  }

  @ApiBearerAuth() @Throttle(strict) @Post('mfa/setup')
  mfaSetup(@Auth() auth: AuthContext) {
    return this.auth.mfaSetup(auth);
  }

  @ApiBearerAuth() @Throttle(strict) @HttpCode(204) @Post('mfa/enable')
  async mfaEnable(@Auth() auth: AuthContext, @Body() dto: MfaEnableDto) {
    await this.auth.mfaEnable(auth, dto.code);
  }
}
