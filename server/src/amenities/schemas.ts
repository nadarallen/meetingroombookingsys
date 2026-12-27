import { Type } from 'typebox';

export const ResourceIdPattern = '^[A-Za-z0-9_-]{1,64}$';

export const AmenityIdParamsSchema = Type.Object(
  {
    id: Type.String({ pattern: ResourceIdPattern }),
  },
  { additionalProperties: false },
);

export const PutAmenityBodySchema = Type.Object(
  {
    name: Type.String({ minLength: 1, maxLength: 100 }),
    description: Type.Optional(
      Type.Union([Type.String({ maxLength: 500 }), Type.Null()]),
    ),
    icon: Type.Optional(
      Type.Union([Type.String({ maxLength: 100 }), Type.Null()]),
    ),
  },
  { additionalProperties: false },
);
