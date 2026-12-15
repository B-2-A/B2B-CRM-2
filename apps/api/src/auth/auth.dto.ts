import { Transform } from 'class-transformer';
import { IsEmail, IsOptional, IsString, Length, Matches, MaxLength, MinLength } from 'class-validator';

const trim = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value);

export class RegisterDto {
  @Transform(trim) @IsString() @Length(2, 200) companyName!: string;
  @IsOptional() @Transform(trim) @IsString() @Matches(/^[a-z0-9][a-z0-9-]{1,62}$/) slug?: string;
  @Transform(trim) @IsEmail() @MaxLength(254) email!: string;
  @IsString() @MinLength(12) @MaxLength(128) password!: string;
}

export class LoginDto {
  @Transform(trim) @IsEmail() @MaxLength(254) email!: string;
  @IsString() @MinLength(1) @MaxLength(128) password!: string;
  @IsOptional() @IsString() @MaxLength(63) tenantSlug?: string;
}

export class MfaLoginDto {
  @IsString() @MaxLength(2000) mfaToken!: string;
  @IsString() @Matches(/^\d{6}$/) code!: string;
}

export class RefreshDto {
  @IsString() @MaxLength(400) refreshToken!: string;
}

export class MfaEnableDto {
  @IsString() @Matches(/^\d{6}$/) code!: string;
}

export class ChangePasswordDto {
  @IsString() @MinLength(1) @MaxLength(128) currentPassword!: string;
  @IsString() @MinLength(12) @MaxLength(128) newPassword!: string;
}
