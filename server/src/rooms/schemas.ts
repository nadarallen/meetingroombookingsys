import { Type } from 'typebox';
import { ResourceIdPattern } from '../amenities/schemas.js';

export const RoomIdParamsSchema = Type.Object(
  {
    id: Type.String({ pattern: ResourceIdPattern }),
  },
  { additionalProperties: false },
);

export const ImageUuidParamsSchema = Type.Object(
  {
    uuid: Type.String({ format: 'uuid' }),
  },
  { additionalProperties: false },
);

export const PutRoomBodySchema = Type.Object(
  {
    name: Type.String({ minLength: 1, maxLength: 120 }),
    capacity: Type.Integer({ minimum: 1, maximum: 1000 }),
    location: Type.String({ maxLength: 200 }),
    description: Type.Optional(
      Type.Union([Type.String({ maxLength: 2000 }), Type.Null()]),
    ),
    imageUrl: Type.Optional(
      Type.Union([Type.String({ maxLength: 2000 }), Type.Null()]),
    ),
    amenityIds: Type.Array(Type.String({ pattern: ResourceIdPattern }), {
      maxItems: 100,
    }),
    latitude: Type.Optional(
      Type.Union([Type.Number({ minimum: -90, maximum: 90 }), Type.Null()]),
    ),
    longitude: Type.Optional(
      Type.Union([Type.Number({ minimum: -180, maximum: 180 }), Type.Null()]),
    ),
    isActive: Type.Boolean(),
  },
  { additionalProperties: false },
);
