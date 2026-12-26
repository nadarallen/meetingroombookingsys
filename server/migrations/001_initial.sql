CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TABLE users (
  id uuid PRIMARY KEY,
  email text NOT NULL UNIQUE CHECK (email = lower(email)),
  password_hash text NOT NULL,
  full_name text NOT NULL CHECK (char_length(full_name) <= 100),
  employee_id text NOT NULL CHECK (char_length(employee_id) <= 50),
  department text NOT NULL CHECK (char_length(department) <= 50),
  role text NOT NULL CHECK (role IN ('member', 'admin')),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX users_name_id_idx ON users (full_name, id);

CREATE TABLE refresh_tokens (
  token_hash bytea PRIMARY KEY,
  family_id uuid NOT NULL,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at timestamptz NOT NULL,
  replaced_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX refresh_tokens_family_idx ON refresh_tokens (family_id);
CREATE INDEX refresh_tokens_user_idx ON refresh_tokens (user_id);
CREATE INDEX refresh_tokens_expires_idx ON refresh_tokens (expires_at);

CREATE TABLE password_reset_codes (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  code_hash bytea NOT NULL,
  expires_at timestamptz NOT NULL,
  failed_attempts integer NOT NULL DEFAULT 0 CHECK (failed_attempts >= 0)
);

CREATE TABLE login_failures (
  email_hash bytea NOT NULL,
  failed_at timestamptz NOT NULL
);

CREATE INDEX login_failures_email_failed_at_idx ON login_failures (email_hash, failed_at);
CREATE INDEX login_failures_failed_at_idx ON login_failures (failed_at);

CREATE TABLE rooms (
  id text PRIMARY KEY CHECK (id ~ '^[A-Za-z0-9_-]{1,64}$'),
  name text NOT NULL,
  capacity integer NOT NULL CHECK (capacity BETWEEN 1 AND 1000),
  location text NOT NULL DEFAULT '',
  description text,
  image_url text,
  amenity_ids text[] NOT NULL DEFAULT '{}',
  latitude double precision CHECK (latitude IS NULL OR (latitude >= -90 AND latitude <= 90)),
  longitude double precision CHECK (longitude IS NULL OR (longitude >= -180 AND longitude <= 180)),
  is_active boolean NOT NULL DEFAULT true,
  deleted_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE room_images (
  id uuid PRIMARY KEY,
  room_id text NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
  content_type text NOT NULL,
  data bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX room_images_room_idx ON room_images (room_id);

CREATE TABLE amenities (
  id text PRIMARY KEY CHECK (id ~ '^[A-Za-z0-9_-]{1,64}$'),
  name text NOT NULL,
  description text,
  icon text,
  deleted_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE settings (
  id integer PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  business_start_hour integer NOT NULL DEFAULT 8 CHECK (business_start_hour BETWEEN 0 AND 23),
  business_end_hour integer NOT NULL DEFAULT 20 CHECK (business_end_hour BETWEEN 1 AND 24 AND business_end_hour > business_start_hour),
  max_booking_minutes integer NOT NULL DEFAULT 240 CHECK (max_booking_minutes BETWEEN 15 AND 1440 AND max_booking_minutes % 15 = 0),
  booking_horizon_days integer NOT NULL DEFAULT 30 CHECK (booking_horizon_days BETWEEN 1 AND 365),
  confirmation_mode text NOT NULL DEFAULT 'auto_confirm_checkin' CHECK (confirmation_mode IN ('auto_confirm_checkin', 'approval', 'auto_confirm_only')),
  check_in_window_minutes integer NOT NULL DEFAULT 15 CHECK (check_in_window_minutes BETWEEN 0 AND 240),
  reminder_minutes_before integer NOT NULL DEFAULT 15 CHECK (reminder_minutes_before BETWEEN 0 AND 1440),
  site_utc_offset_minutes integer NOT NULL DEFAULT 330 CHECK (site_utc_offset_minutes BETWEEN -720 AND 840 AND site_utc_offset_minutes % 15 = 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO settings (id) VALUES (1);

CREATE TABLE bookings (
  id uuid PRIMARY KEY,
  room_id text NOT NULL REFERENCES rooms(id),
  user_id uuid NOT NULL REFERENCES users(id),
  start_at timestamptz NOT NULL,
  end_at timestamptz NOT NULL,
  held_from timestamptz NOT NULL,
  held_to timestamptz NOT NULL,
  status text NOT NULL CHECK (status IN ('pending', 'confirmed', 'rejected', 'cancelled', 'completed', 'noShow')),
  title text CHECK (title IS NULL OR char_length(title) <= 120),
  notes text CHECK (notes IS NULL OR char_length(notes) <= 2000),
  checked_in boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (end_at > start_at),
  CHECK (held_from <= start_at AND held_to >= end_at AND held_to > held_from),
  CHECK (EXTRACT(SECOND FROM held_from) = 0 AND EXTRACT(MINUTE FROM held_from)::int % 15 = 0),
  CHECK (EXTRACT(SECOND FROM held_to) = 0 AND EXTRACT(MINUTE FROM held_to)::int % 15 = 0),
  CONSTRAINT bookings_no_overlap EXCLUDE USING gist (
    room_id WITH =,
    tstzrange(held_from, held_to, '[)') WITH &&
  ) WHERE (status IN ('pending', 'confirmed'))
);

CREATE INDEX bookings_start_id_idx ON bookings (start_at, id);
CREATE INDEX bookings_user_start_id_idx ON bookings (user_id, start_at, id);
CREATE INDEX bookings_room_start_idx ON bookings (room_id, start_at);
CREATE INDEX bookings_live_end_idx ON bookings (end_at) WHERE (status IN ('pending', 'confirmed'));
