BEGIN;
CREATE SCHEMA auth;
CREATE SCHEMA app;
CREATE TABLE auth.accounts (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), login text NOT NULL,
 password_hash bytea NOT NULL, blocked boolean NOT NULL DEFAULT false, moderator boolean NOT NULL DEFAULT false
);
CREATE UNIQUE INDEX accounts_login_ci ON auth.accounts(lower(login));
CREATE TABLE auth.sessions (
 digest bytea PRIMARY KEY CHECK(octet_length(digest)=32), user_id uuid NOT NULL REFERENCES auth.accounts ON DELETE CASCADE,
 expires_at timestamptz NOT NULL
);
CREATE INDEX sessions_expiry ON auth.sessions(expires_at);
CREATE TYPE app.visibility AS ENUM ('public','followers','private');
CREATE TABLE app.profiles (
 id uuid PRIMARY KEY REFERENCES auth.accounts ON DELETE CASCADE, display_name text NOT NULL, bio text,
 avatar_id uuid, visibility app.visibility NOT NULL DEFAULT 'public'
);
CREATE TABLE app.follows (
 follower uuid REFERENCES app.profiles ON DELETE CASCADE, target uuid REFERENCES app.profiles ON DELETE CASCADE,
 PRIMARY KEY(follower,target), CHECK (follower<>target)
);
CREATE INDEX follows_target ON app.follows(target);
CREATE TABLE app.routes (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid NOT NULL REFERENCES app.profiles,
 title text NOT NULL, description text, bike_type text NOT NULL, difficulty text NOT NULL CHECK(difficulty IN ('easy','medium','hard')),
 visibility app.visibility NOT NULL, plan jsonb NOT NULL
);
CREATE INDEX routes_owner ON app.routes(owner_id);
CREATE TABLE app.saved_routes (
 user_id uuid REFERENCES app.profiles, route_id uuid REFERENCES app.routes ON DELETE CASCADE, PRIMARY KEY(user_id,route_id)
);
CREATE TABLE app.rides (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES app.profiles, client_id uuid NOT NULL,
 route_id uuid REFERENCES app.routes ON DELETE SET NULL, started_at timestamptz NOT NULL, ended_at timestamptz NOT NULL,
 track jsonb NOT NULL, distance_m double precision NOT NULL CHECK(distance_m>=0),
 duration_s bigint NOT NULL CHECK(duration_s>=0), payload jsonb NOT NULL, UNIQUE(user_id,client_id), CHECK(ended_at>=started_at)
);
CREATE INDEX rides_history ON app.rides(user_id,started_at DESC);
CREATE FUNCTION app.can_view(viewer uuid, owner_id uuid, access app.visibility) RETURNS boolean
LANGUAGE sql STABLE AS $$
 SELECT viewer=owner_id OR access='public' OR (access='followers' AND EXISTS(
 SELECT FROM app.follows WHERE follower=viewer AND target=owner_id))
$$;
COMMIT;
