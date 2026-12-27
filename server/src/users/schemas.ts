import { Type } from 'typebox';
import { CursorQueryField } from '../pagination.js';

export const ListUsersQuerySchema = Type.Object(
  {
    query: Type.Optional(Type.String({ maxLength: 100 })),
    limit: Type.Optional(Type.Integer({ minimum: 1, maximum: 200 })),
    cursor: CursorQueryField,
  },
  { additionalProperties: false },
);

export const UserIdParamsSchema = Type.Object(
  {
    id: Type.String({ format: 'uuid' }),
  },
  { additionalProperties: false },
);

export const PatchUserBodySchema = Type.Object(
  {
    role: Type.Optional(
      Type.Union([Type.Literal('member'), Type.Literal('admin')]),
    ),
    isActive: Type.Optional(Type.Boolean()),
  },
  { additionalProperties: false },
);
