DROP INDEX IF EXISTS users_name_id_idx;
CREATE INDEX users_name_c_id_idx ON users (full_name COLLATE "C", id);
CREATE INDEX rooms_name_c_id_idx ON rooms (name COLLATE "C", id) WHERE deleted_at IS NULL;
CREATE INDEX amenities_name_c_id_idx ON amenities (name COLLATE "C", id) WHERE deleted_at IS NULL;
