# MRBS Server

HTTP API server for the Meeting Room Booking System, built with Node.js 22+, Fastify 5, TypeBox, and PostgreSQL 17.

## Run locally

```sh
cd server
export JWT_SECRET="$(openssl rand -hex 32)" POSTGRES_PASSWORD="$(openssl rand -hex 16)"
docker compose up -d --build --wait
```

The API is then available at `http://127.0.0.1:8080`.

## Configuration

| Variable                | Default     | Description                                                                   |
| ----------------------- | ----------- | ----------------------------------------------------------------------------- |
| `DATABASE_URL`          | required    | PostgreSQL connection string                                                  |
| `JWT_SECRET`            | required    | HS256 signing secret, at least 32 bytes                                       |
| `PORT`                  | `8080`      | HTTP listen port                                                              |
| `HOST`                  | `127.0.0.1` | HTTP listen host                                                              |
| `LOG_LEVEL`             | `info`      | Pino log level (`fatal`, `error`, `warn`, `info`, `debug`, `trace`, `silent`) |
| `DB_POOL_MAX`           | `10`        | Maximum PostgreSQL connections per API copy                                   |
| `TRUST_PROXY_HOPS`      | `0`         | Number of trusted reverse-proxy hops                                          |
| `SHUTDOWN_TIMEOUT_MS`   | `10000`     | Graceful shutdown timeout in milliseconds                                     |
| `RATE_LIMIT_PER_MINUTE` | `300`       | Per-IP rate limit per minute                                                  |
| `MIGRATE_ON_START`      | `false`     | Run database migrations automatically on startup                              |
| `JOBS_ENABLED`          | `true`      | Enable the once-a-minute booking lifecycle and cleanup job                    |

## First admin

After registering a user via `POST /v1/auth/register`, promote them to admin from the server:

```sh
docker compose exec api npm run make-admin -- user@example.com
```

## Backup and restore

Back up the database with `pg_dump`:

```sh
docker compose exec -T postgres pg_dump -U mrbs mrbs > backup.sql
```

Restore into a running PostgreSQL container:

```sh
docker compose exec -T postgres psql -U mrbs mrbs < backup.sql
```

## Scaling

Run multiple API copies behind the Nginx proxy:

```sh
docker compose up -d --scale api=3
```

The number of copies is limited by PostgreSQL's `max_connections`: total connections used by the API equal `copies * DB_POOL_MAX` (plus connections used by migrations or admin tools).

## Not included

- Email delivery (password reset codes are returned to the admin to share)
- TLS termination (place a TLS-terminating proxy in front of `proxy`)
- Realtime push updates
