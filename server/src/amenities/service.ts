import type { Pool } from 'pg';
import type { Clock } from '../clock.js';
import { ApiError } from '../errors.js';
import { buildPage, decodeCursor, type PageResult } from '../pagination.js';
import { sanitizeTextField } from '../text.js';
import {
  type Amenity,
  listAmenities,
  softDeleteAmenity,
  upsertAmenity,
} from './repository.js';
import { ResourceIdPattern } from './schemas.js';

export class AmenitiesService {
  constructor(
    private readonly pool: Pool,
    private readonly clock: Clock,
  ) {}

  async list(options: {
    cursor?: string | undefined;
    limit?: number | undefined;
  }): Promise<PageResult<Amenity>> {
    const limit = options.limit ?? 100;
    const decoded =
      options.cursor !== undefined
        ? decodeCursor(options.cursor, new RegExp(ResourceIdPattern))
        : undefined;
    const rows = await listAmenities(this.pool, {
      cursor: decoded,
      limit,
    });
    return buildPage(rows, limit, (a) => ({ key: a.name, id: a.id }));
  }

  async put(
    id: string,
    body: {
      name: string;
      description?: string | null | undefined;
      icon?: string | null | undefined;
    },
  ): Promise<Amenity> {
    const name = sanitizeTextField(body.name, 'name', 100);
    const description =
      body.description != null
        ? sanitizeTextField(body.description, 'description', 500, {
            allowEmpty: true,
            allowNewlines: true,
          })
        : null;
    const icon =
      body.icon != null
        ? sanitizeTextField(body.icon, 'icon', 100, { allowEmpty: true })
        : null;
    return upsertAmenity(this.pool, {
      id,
      name,
      description,
      icon,
      now: this.clock(),
    });
  }

  async remove(id: string): Promise<void> {
    const deleted = await softDeleteAmenity(this.pool, id, this.clock());
    if (!deleted) {
      throw new ApiError(404, 'not_found', 'Amenity not found');
    }
  }
}
