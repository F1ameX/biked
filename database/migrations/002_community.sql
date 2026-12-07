BEGIN;
CREATE TABLE app.media (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid NOT NULL REFERENCES app.profiles,
 purpose text NOT NULL CHECK(purpose IN ('avatar','post','chat','listing','bikefit')),
 content_type text NOT NULL, size_bytes bigint NOT NULL CHECK(size_bytes>0 AND size_bytes<=268435456),
 complete boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE app.profiles ADD FOREIGN KEY (avatar_id) REFERENCES app.media;
CREATE TABLE app.posts (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), author_id uuid NOT NULL REFERENCES app.profiles, created_at timestamptz NOT NULL DEFAULT now(),
 text text NOT NULL, visibility app.visibility NOT NULL, photos uuid[] NOT NULL DEFAULT '{}', mentions uuid[] NOT NULL DEFAULT '{}',
 route_id uuid REFERENCES app.routes ON DELETE SET NULL, ride_id uuid REFERENCES app.rides ON DELETE SET NULL
);
CREATE INDEX posts_feed ON app.posts(created_at DESC,id);
CREATE TABLE app.likes (post_id uuid REFERENCES app.posts ON DELETE CASCADE,user_id uuid REFERENCES app.profiles,PRIMARY KEY(post_id,user_id));
CREATE TABLE app.comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), post_id uuid NOT NULL REFERENCES app.posts ON DELETE CASCADE,
 author_id uuid NOT NULL REFERENCES app.profiles, created_at timestamptz NOT NULL DEFAULT now(),text text NOT NULL);
CREATE INDEX comments_post ON app.comments(post_id,created_at);
CREATE TABLE app.events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),organizer_id uuid NOT NULL REFERENCES app.profiles,title text NOT NULL,description text NOT NULL,
 starts_at timestamptz NOT NULL,meeting_place text NOT NULL,meeting_point jsonb,route_id uuid REFERENCES app.routes ON DELETE SET NULL,conditions text,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE app.event_members(event_id uuid REFERENCES app.events ON DELETE CASCADE,user_id uuid REFERENCES app.profiles,joined_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(event_id,user_id));
CREATE TABLE app.challenges(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),owner_id uuid REFERENCES app.profiles,title text NOT NULL,
 metric text NOT NULL CHECK(metric IN ('distance_m','ride_count','duration_s')),target double precision NOT NULL CHECK(target>0),
 starts_at timestamptz NOT NULL,ends_at timestamptz NOT NULL,CHECK(ends_at>starts_at));
CREATE TABLE app.challenge_members(challenge_id uuid REFERENCES app.challenges ON DELETE CASCADE,user_id uuid REFERENCES app.profiles,PRIMARY KEY(challenge_id,user_id));
CREATE TABLE app.listings(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), seller_id uuid NOT NULL REFERENCES app.profiles,
 title text NOT NULL,category text NOT NULL,description text NOT NULL,condition text NOT NULL,price_minor bigint NOT NULL CHECK(price_minor>=0),
 currency text NOT NULL,location text NOT NULL,photos uuid[] NOT NULL,attributes jsonb NOT NULL DEFAULT '[]');
CREATE TABLE app.chats(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),a uuid NOT NULL REFERENCES app.profiles,b uuid NOT NULL REFERENCES app.profiles,
 updated_at timestamptz NOT NULL DEFAULT now(),CHECK(a<b),UNIQUE(a,b));
CREATE INDEX chats_b ON app.chats(b);
CREATE TABLE app.hidden_chats(chat_id uuid REFERENCES app.chats ON DELETE CASCADE,user_id uuid REFERENCES app.profiles,PRIMARY KEY(chat_id,user_id));
CREATE TABLE app.messages(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),chat_id uuid NOT NULL REFERENCES app.chats,sender_id uuid NOT NULL REFERENCES app.profiles,
 client_id uuid NOT NULL,sent_at timestamptz NOT NULL DEFAULT now(),text text,photo_id uuid REFERENCES app.media,route_id uuid REFERENCES app.routes ON DELETE SET NULL,
 listing_id uuid REFERENCES app.listings ON DELETE SET NULL,payload jsonb NOT NULL,UNIQUE(sender_id,client_id));
CREATE INDEX messages_chat ON app.messages(chat_id,sent_at,id);
CREATE TABLE app.fit_sessions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES app.profiles,
 client_id uuid NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),status text NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','processing','completed','failed')),
 payload jsonb NOT NULL,result jsonb,failure jsonb,lease uuid,lease_until timestamptz,UNIQUE(user_id,client_id));
CREATE INDEX fits_queue ON app.fit_sessions(status,lease_until,created_at);
CREATE TABLE app.notices(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid NOT NULL REFERENCES app.profiles,category text NOT NULL,
 object_id uuid NOT NULL,object_type text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),read boolean NOT NULL DEFAULT false);
CREATE INDEX notices_inbox ON app.notices(user_id,created_at DESC);
CREATE TABLE app.preferences(user_id uuid PRIMARY KEY REFERENCES app.profiles,settings jsonb NOT NULL);
CREATE TABLE app.devices(id uuid PRIMARY KEY,user_id uuid NOT NULL REFERENCES app.profiles,token text NOT NULL,platform text NOT NULL);
CREATE TABLE app.reports(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), author_id uuid NOT NULL REFERENCES app.profiles,target_type text NOT NULL,target_id uuid NOT NULL,
 reason text NOT NULL,status text NOT NULL DEFAULT 'open',decision jsonb,decided_by uuid REFERENCES app.profiles,decided_at timestamptz);
COMMIT;
