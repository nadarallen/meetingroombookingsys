import { Type } from 'typebox';

export const RegisterBodySchema = Type.Object(
  {
    email: Type.String({ minLength: 3, maxLength: 254 }),
    password: Type.String({ maxLength: 128 }),
    fullName: Type.String({ minLength: 1, maxLength: 100 }),
    employeeId: Type.String({ minLength: 1, maxLength: 50 }),
    department: Type.String({ minLength: 1, maxLength: 50 }),
  },
  { additionalProperties: false },
);

export const LoginBodySchema = Type.Object(
  {
    email: Type.String({ minLength: 3, maxLength: 254 }),
    password: Type.String({ minLength: 1, maxLength: 128 }),
  },
  { additionalProperties: false },
);

export const RefreshBodySchema = Type.Object(
  {
    refreshToken: Type.String({ minLength: 1, maxLength: 256 }),
  },
  { additionalProperties: false },
);

export const LogoutBodySchema = Type.Object(
  {
    refreshToken: Type.String({ minLength: 1, maxLength: 256 }),
  },
  { additionalProperties: false },
);

export const ChangePasswordBodySchema = Type.Object(
  {
    currentPassword: Type.String({ minLength: 1, maxLength: 128 }),
    newPassword: Type.String({ maxLength: 128 }),
  },
  { additionalProperties: false },
);

export const PasswordResetBodySchema = Type.Object(
  {
    email: Type.String({ minLength: 3, maxLength: 254 }),
    code: Type.String({ minLength: 1, maxLength: 128 }),
    newPassword: Type.String({ maxLength: 128 }),
  },
  { additionalProperties: false },
);

export const PatchMeBodySchema = Type.Object(
  {
    fullName: Type.Optional(Type.String({ minLength: 1, maxLength: 100 })),
    employeeId: Type.Optional(Type.String({ minLength: 1, maxLength: 50 })),
    department: Type.Optional(Type.String({ minLength: 1, maxLength: 50 })),
  },
  { additionalProperties: false, minProperties: 1 },
);
