-- Upgrade an existing Dachuan CloudBase installation. Run before updating the HTTP function.
BEGIN;
SELECT pg_advisory_xact_lock(479215,1);
DO $dc_base$
BEGIN
  IF to_regprocedure('public.dachuan_runtime_batch(jsonb,text)') IS NULL OR NOT EXISTS (
    SELECT 1 FROM dachuan_private.dc_pg_migrations WHERE name='001_initial.sql' AND sha256='146eff70030052060a53c8fb578ef01f064e992c18f2aaba183440161f372ee9'
  ) THEN
    RAISE EXCEPTION 'Expected the existing Dachuan CloudBase base migration';
  END IF;
END
$dc_base$;
DO $dc_migration$
DECLARE applied text;
BEGIN
  SELECT sha256 INTO applied FROM dachuan_private.dc_pg_migrations WHERE name='002_ai_conversations.sql';
  IF applied IS NULL THEN
    EXECUTE $dc_ddl$CREATE TABLE dachuan_private.dc_ai_conversations (
  id TEXT PRIMARY KEY,
  owner_key TEXT NOT NULL,
  title TEXT NOT NULL,
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL
);
CREATE INDEX dc_ai_owner_updated ON dachuan_private.dc_ai_conversations(owner_key,updated_at DESC,id);
CREATE TABLE dachuan_private.dc_ai_turns (
  conversation_id TEXT NOT NULL REFERENCES dachuan_private.dc_ai_conversations(id) ON DELETE CASCADE,
  id TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('chat','food')),
  question TEXT NOT NULL,
  answer TEXT NOT NULL,
  metadata TEXT NOT NULL CHECK (jsonb_typeof(metadata::jsonb)='object'),
  created_at BIGINT NOT NULL,
  PRIMARY KEY(conversation_id,id)
);
CREATE INDEX dc_ai_turn_time ON dachuan_private.dc_ai_turns(conversation_id,created_at,id);
CREATE INDEX dc_ai_turn_admin_time ON dachuan_private.dc_ai_turns(created_at DESC,conversation_id,id);
REVOKE ALL ON dachuan_private.dc_ai_conversations, dachuan_private.dc_ai_turns FROM PUBLIC;
$dc_ddl$;
    INSERT INTO dachuan_private.dc_pg_migrations(name,sha256) VALUES('002_ai_conversations.sql','62ac52d85f89e8cf7b7e655b7dfcf17dbc44d32fc1668a912d4602dc758acab8');
  ELSIF applied <> '62ac52d85f89e8cf7b7e655b7dfcf17dbc44d32fc1668a912d4602dc758acab8' THEN
    RAISE EXCEPTION 'Existing application migration checksum mismatch';
  END IF;
END
$dc_migration$;
DO $dc_migration$
DECLARE applied text;
BEGIN
  SELECT sha256 INTO applied FROM dachuan_private.dc_pg_migrations WHERE name='003_team_access.sql';
  IF applied IS NULL THEN
    EXECUTE $dc_ddl$CREATE TABLE dachuan_private.dc_team_members (
  account_id TEXT PRIMARY KEY NOT NULL,
  reference TEXT UNIQUE NOT NULL,
  display_name TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending','approved','revoked')),
  requested_at BIGINT NOT NULL,
  revision INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX dc_team_status_requested ON dachuan_private.dc_team_members(status,requested_at,reference);
REVOKE ALL ON dachuan_private.dc_team_members FROM PUBLIC;
$dc_ddl$;
    INSERT INTO dachuan_private.dc_pg_migrations(name,sha256) VALUES('003_team_access.sql','ba9151202cae78c6b349127b474d741fc37cfbfd9196ca5b7dfeab276e35b5ee');
  ELSIF applied <> 'ba9151202cae78c6b349127b474d741fc37cfbfd9196ca5b7dfeab276e35b5ee' THEN
    RAISE EXCEPTION 'Existing application migration checksum mismatch';
  END IF;
END
$dc_migration$;
DO $dc_migration$
DECLARE applied text;
BEGIN
  SELECT sha256 INTO applied FROM dachuan_private.dc_pg_migrations WHERE name='004_community.sql';
  IF applied IS NULL THEN
    EXECUTE $dc_ddl$ALTER TABLE dachuan_private.dc_square_entries ADD COLUMN campus TEXT CHECK(campus IN ('望江校区','华西校区','江安校区'));

ALTER TABLE dachuan_private.dc_square_entries ADD COLUMN offer_id TEXT;

ALTER TABLE dachuan_private.dc_square_entries ADD COLUMN deleted_at BIGINT;

CREATE INDEX dc_square_offer_feed ON dachuan_private.dc_square_entries(offer_id,parent_id,status,id DESC);

CREATE INDEX dc_square_campus_feed ON dachuan_private.dc_square_entries(campus,parent_id,status,id DESC);

ALTER TABLE dachuan_private.social_messages ADD COLUMN client_id TEXT;

CREATE UNIQUE INDEX dc_message_client ON dachuan_private.social_messages(author_id,client_id);

CREATE TABLE dachuan_private.dc_dm_settings (
  user_id TEXT PRIMARY KEY NOT NULL REFERENCES dachuan_private.social_profiles(id) ON DELETE CASCADE,
  policy TEXT NOT NULL CHECK(policy IN ('requests','friends','none'))
);

CREATE TABLE dachuan_private.dc_dm_blocks (
  owner_id TEXT NOT NULL REFERENCES dachuan_private.social_profiles(id) ON DELETE CASCADE,
  target_id TEXT NOT NULL REFERENCES dachuan_private.social_profiles(id) ON DELETE CASCADE,
  created_at BIGINT NOT NULL,
  PRIMARY KEY(owner_id,target_id),
  CHECK(owner_id<>target_id)
);

CREATE TABLE dachuan_private.dc_dm_requests (
  id TEXT PRIMARY KEY NOT NULL,
  pair_id TEXT NOT NULL,
  sender_id TEXT NOT NULL REFERENCES dachuan_private.social_profiles(id) ON DELETE CASCADE,
  recipient_id TEXT NOT NULL REFERENCES dachuan_private.social_profiles(id) ON DELETE CASCADE,
  status TEXT NOT NULL CHECK(status IN ('pending','accepted','rejected','cancelled')),
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL,
  CHECK(sender_id<>recipient_id)
);

CREATE UNIQUE INDEX dc_dm_pending_pair ON dachuan_private.dc_dm_requests(pair_id) WHERE status='pending';

CREATE INDEX dc_dm_received ON dachuan_private.dc_dm_requests(recipient_id,status,created_at DESC);

CREATE INDEX dc_dm_sent ON dachuan_private.dc_dm_requests(sender_id,created_at DESC);

CREATE TABLE dachuan_private.dc_dm_reads (
  chat_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  last_message_id BIGINT NOT NULL,
  PRIMARY KEY(chat_id,user_id),
  FOREIGN KEY(chat_id,user_id) REFERENCES dachuan_private.social_chat_members(chat_id,user_id) ON DELETE CASCADE
);

CREATE TABLE dachuan_private.dc_dm_reports (
  message_id BIGINT NOT NULL REFERENCES dachuan_private.social_messages(id) ON DELETE CASCADE,
  reporter_id TEXT NOT NULL REFERENCES dachuan_private.social_profiles(id) ON DELETE CASCADE,
  reason TEXT NOT NULL,
  created_at BIGINT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','dismissed','removed')),
  PRIMARY KEY(message_id,reporter_id)
);

CREATE INDEX dc_dm_reports_queue ON dachuan_private.dc_dm_reports(status,created_at);

CREATE INDEX dc_dm_reports_recent ON dachuan_private.dc_dm_reports(reporter_id,created_at DESC);

-- Both the inbox and message writes check the same live membership, block and privacy state.
CREATE VIEW dachuan_private.dc_dm_contacts AS
  SELECT mine.chat_id, mine.user_id, peer.user_id AS peer_id,
    EXISTS(SELECT 1 FROM dachuan_private.dc_dm_blocks b WHERE b.owner_id=mine.user_id AND b.target_id=peer.user_id) AS blocked,
    NOT EXISTS(SELECT 1 FROM dachuan_private.dc_dm_blocks b WHERE (b.owner_id=mine.user_id AND b.target_id=peer.user_id)
      OR (b.owner_id=peer.user_id AND b.target_id=mine.user_id))
    AND NOT EXISTS(SELECT 1 FROM dachuan_private.dc_dm_settings s WHERE s.user_id IN (mine.user_id,peer.user_id) AND s.policy='none') AS can_send
  FROM dachuan_private.social_chat_members mine JOIN dachuan_private.social_chats c ON c.id=mine.chat_id AND c.kind='direct'
    JOIN dachuan_private.social_chat_members peer ON peer.chat_id=c.id AND peer.user_id<>mine.user_id;

REVOKE ALL ON dachuan_private.dc_dm_settings, dachuan_private.dc_dm_requests, dachuan_private.dc_dm_blocks,
  dachuan_private.dc_dm_reports, dachuan_private.dc_dm_reads, dachuan_private.dc_dm_contacts FROM PUBLIC;
$dc_ddl$;
    INSERT INTO dachuan_private.dc_pg_migrations(name,sha256) VALUES('004_community.sql','8acaa06d6202d552bfb82898d4177cab60b4d3ebe3bbe287a2cc3800bf7bf60a');
  ELSIF applied <> '8acaa06d6202d552bfb82898d4177cab60b4d3ebe3bbe287a2cc3800bf7bf60a' THEN
    RAISE EXCEPTION 'Existing application migration checksum mismatch';
  END IF;
END
$dc_migration$;
INSERT INTO dachuan_private.dc_rpc_operations(id,arg_count,returns_rows,is_read,command) VALUES
('0033e074672bea7469a1cd30422f3922669d0dcb210b20d31040990b5883b55b', 14, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text))$dc_command$),
('01b159be3656fe3f493cc636a0f4e89e5a3889979ea7e37942827e86bec5b06f', 4, true, false, $dc_command$DELETE FROM dc_android_oauth_tickets
    WHERE ticket_hash=(($1->>0)::text) AND origin=(($1->>1)::text) AND challenge=(($1->>2)::text) AND expires_at>(($1->>3)::bigint)
    RETURNING account_id, next$dc_command$),
('02b537c84f9c94575b4f855ba1aa4237f0c01f9c8e1557e905beb8a67704abd3', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('02c5f4dbab178d95369db5924d133a2609928d8d842016710edd0ac65348ac3f', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('0519acd93845a7dade769bee61a4f0ee3fb8764b9d29e79ea5992ad287c47cc2', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('0571823672c3824a453a0ea4502d714db374f8006b4bcea04315452d741f7bb6', 9, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text))$dc_command$),
('0589d01e9ad2e096c1d17855046fb20325a5f95df01ce0141ddd0b7d4e4ab297', 3, false, false, $dc_command$INSERT INTO dc_campus_preferences(user_id,tags,personalized) VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::boolean))
    ON CONFLICT(user_id) DO UPDATE SET tags=excluded.tags,personalized=excluded.personalized$dc_command$),
('0607cb92ad54008970bbe1c8268c95b3ac30a94a4d6438291c5ee22b0c06d200', 1, true, true, $dc_command$SELECT reference,status FROM dc_team_members WHERE account_id=(($1->>0)::text)$dc_command$),
('070fab655e0267acbebf8f0b776821546466bb7e58cffaaeb2a2882b3688cbdc', 1, true, true, $dc_command$SELECT session_hash,parent_id,snapshot FROM dc_search_records WHERE id=(($1->>0)::text)$dc_command$),
('07423b63b23f1c41828b46da71c93f02a70ba2fb1ffa58d63700f2dd079f5299', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('07b128e02d985b7b10599da160fc9c0a151ebc1371cb79b0cdc2e992fbfed9ed', 30, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text)),((($1->>23)::text)),((($1->>24)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>25)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>26)::text),user_id,(($1->>27)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>28)::text))<=(($1->>29)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('0aa07ad427d223133829997975ffbd295941f4617149d81807fca73ab7db9922', 13, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text))$dc_command$),
('0abd49c5c95e48fdf0d39cc29d758c7a774c788ed29027ffb463d0cbffee61b5', 23, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text))$dc_command$),
('0c2c8af84e3529795c7253e2aa63b0a7f375e612f21d6265028dfcefe570f4c4', 7, true, true, $dc_command$SELECT conversation_id,id,created_at,kind,question,metadata,answer
    FROM dc_ai_turns WHERE created_at>=(($1->>0)::bigint) AND created_at<(($1->>1)::bigint) AND
    (created_at<(($1->>2)::bigint) OR (created_at=(($1->>3)::bigint) AND (conversation_id<(($1->>4)::text) OR (conversation_id=(($1->>5)::text) AND id<(($1->>6)::text)))))
    ORDER BY created_at DESC,conversation_id DESC,id DESC LIMIT 4$dc_command$),
('0e2e80e32983e5d7ad45bcef0f7a37cfd5b56ee9db8a906cc5b74ac95b485b4e', 8, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.campus=(($1->>5)::text) AND e.offer_id=(($1->>6)::text) AND e.id<(($1->>7)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('0f38f3065fee7c7bae03f08a016ac20adce59dfd05854f6061abad0df0c5706e', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('0fafb8b346a324d3d010866169da591fe669a05c9c227731cd28734e0af9c5b9', 3, true, false, $dc_command$INSERT INTO dc_dm_reads(chat_id,user_id,last_message_id)
      SELECT chat_id,(($1->>0)::text),id FROM social_messages WHERE chat_id=(($1->>1)::text) AND id=(($1->>2)::bigint)
      ON CONFLICT(chat_id,user_id) DO UPDATE SET last_message_id=CASE
        WHEN excluded.last_message_id>dc_dm_reads.last_message_id THEN excluded.last_message_id ELSE dc_dm_reads.last_message_id END
      RETURNING last_message_id AS "messageId"$dc_command$),
('10d7e7cb75d58dda0e93a1d39d2b046921b521147c050e5c29d37c2d68d2b1de', 3, true, true, $dc_command$SELECT f.state,f.retest,s.snapshot FROM dc_search_feedback f JOIN dc_search_records s ON f.search_id=s.id
    WHERE f.search_id=(($1->>0)::text) AND f.item_id=(($1->>1)::text) AND f.revision=(($1->>2)::integer)$dc_command$),
('120b1ca8462c90b60b1d3403deb6c2e7528dcb391725314dbb0ecdc38ed634c7', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('12dea60dccb0713ab623eadc115c80f093f2f47372a45a2b12b47e824707eadf', 4, false, false, $dc_command$INSERT INTO dc_square_reports(entry_id,user_id,reason,created_at) VALUES((($1->>0)::bigint),(($1->>1)::text),(($1->>2)::text),(($1->>3)::bigint)) ON CONFLICT DO NOTHING$dc_command$),
('130e23a187509da38f0031058e5e1acbc165b22725c1707cc35a856033c4f591', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) ORDER BY e.id DESC LIMIT 21$dc_command$),
('142a78d524e3f71b98b25ca951c37bad4b067dbad619fba123bcd8e407f37fb2', 2, true, true, $dc_command$SELECT t.id,t.kind,t.question,t.answer,t.metadata,t.created_at FROM dc_ai_turns t JOIN dc_ai_conversations c ON c.id=t.conversation_id
        WHERE c.id=(($1->>0)::text) AND c.owner_key=(($1->>1)::text) ORDER BY t.created_at,t.id$dc_command$),
('14a05eb4e07dfb10665c09e702dfd648fd9ab21c84b9b49ca4e7e1ff19d91e34', 29, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text)),((($1->>23)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>24)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>25)::text),user_id,(($1->>26)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>27)::text))<=(($1->>28)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('15b4403fdd870316235f6d03f563f0e2e5dcdd06ed6e5bab9f484a7fd10b6c11', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('15e231bd117224fa69fdf4f66caf32f61065dc415151e8945a3c8b868c106dbc', 23, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text))$dc_command$),
('163abebec771fafd293ac964fa93749f89e0c2aa5d3f12fc154424f8cc23afde', 8, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.campus=(($1->>6)::text) AND e.id<(($1->>7)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('1761d41729ae39dd0e021b39d10adbc9742eff05e48cb5ded93db3f2f988d179', 22, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text))$dc_command$),
('178e68e67a6346078f51b39c1d16f30a2bf3f243c1ec1204921a3b86e44bd286', 8, false, false, $dc_command$INSERT INTO dc_oauth_flows (state_hash, provider, verifier, nonce, next, origin, expires_at, android_challenge) VALUES ((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::bigint),(($1->>7)::text))$dc_command$),
('18051f978841d88b3558ba2030a7535d34bcc2b706454b1461e9e11786fe0cfe', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('18c6a0cb48b78c49242f8807f269a1868903bb06648f5201809091d65fe0a06b', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('18c8f8020da09de4a9735a06c6f573e9b852c1c3ff9e804ca4c41b294ad99165', 3, true, true, $dc_command$SELECT topic,MAX(id) AS latest FROM dc_square_entries
    WHERE parent_id IS NULL AND status='approved' AND topic NOT IN ((($1->>0)::text),(($1->>1)::text),(($1->>2)::text)) GROUP BY topic
    ORDER BY latest DESC LIMIT 100$dc_command$),
('1a9619ed0aad6a85ed07c8c9233f46b36d0c341a9a0427ae7e1dc823270f3355', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.offer_id=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('1b3abbe1d19f04dcbd20a9306f93d10d2a4952330eddbed13c69b161a64aabf7', 2, true, true, $dc_command$SELECT
      (SELECT COUNT(*) FROM dc_password_accounts) AS accounts,
      (SELECT COUNT(*) FROM social_profiles) AS profiles,
      (SELECT COUNT(*) FROM social_chats) AS chats,
      (SELECT COUNT(*) FROM dc_square_entries WHERE parent_id IS NULL AND status='approved') AS posts,
      (SELECT COUNT(*) FROM dc_ai_events WHERE created_at >= (($1->>0)::bigint) AND created_at < (($1->>1)::bigint)) AS ai_today$dc_command$),
('1b486b61d2e71179bb0f8eb9e7c4532a824ba7453dcb53e682ff8b69d160adf4', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) ORDER BY e.id DESC LIMIT 21$dc_command$),
('1bb88b9e39456ba7c9dd9ff867c8950c13241210b5426485a0cb7f8cd3a2c9c2', 18, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text))$dc_command$),
('1c5cf0019dc0ed36dcbe91bb50a901427f5c1b51b72a9b771f8eafa1a8bbf2ed', 6, false, false, $dc_command$INSERT INTO dc_search_feedback(search_id,item_id,rating,reason,note,updated_at)
    VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::bigint)) ON CONFLICT(search_id,item_id) DO UPDATE SET
    rating=excluded.rating,reason=excluded.reason,note=excluded.note,updated_at=excluded.updated_at,
    state='pending',assignee=NULL,retest=NULL,revision=dc_search_feedback.revision+1
    WHERE dc_search_feedback.rating<>excluded.rating OR dc_search_feedback.reason<>excluded.reason OR dc_search_feedback.note<>excluded.note$dc_command$),
('1dc2fe3e2c6c21d2c21e7a480234a5be48d0a47385172f631010595b0170f3cd', 1, true, true, $dc_command$SELECT id,sender_id AS sender FROM dc_dm_requests WHERE pair_id=(($1->>0)::text) AND status='pending'$dc_command$),
('1ddcbb15fa432e3cf9788217eefa7f2de25a3a4e87f801348c407f0733c2cf43', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.offer_id=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('1ebcaedfd31c3ce2fee001cdea09e74f7f26bba1ab60636291a1c1625f736268', 7, false, false, $dc_command$UPDATE dc_search_feedback SET state=(($1->>0)::text),assignee=(($1->>1)::text),retest=(($1->>2)::text),updated_at=(($1->>3)::bigint),revision=revision+1
    WHERE search_id=(($1->>4)::text) AND item_id=(($1->>5)::text) AND revision=(($1->>6)::integer)$dc_command$),
('200af19c1cd868f1704b3327c2c55286e03cc266549ba8ed094281c1f0ed9883', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.campus=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('2027d913cc4eceda07f727e7cf9858237aad1390846d8150a63ed71309f659ed', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('2062da9df29f820f3e5f72ade910eb5e821d4772bd54d21ea623827fb7299919', 4, true, false, $dc_command$DELETE FROM dc_oauth_flows
    WHERE state_hash=(($1->>0)::text) AND provider=(($1->>1)::text) AND origin=(($1->>2)::text) AND expires_at>(($1->>3)::bigint)
    RETURNING verifier, nonce, next, android_challenge$dc_command$),
('221e8c75de12686794773637865d307945080f143c87eb0a541ab7cf1125c2c2', 16, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text))$dc_command$),
('2223194928406f480f19e45cec0dbe42b8e9c145f36faa59c41731e8927d82ab', 2, true, true, $dc_command$SELECT created_at,kind,question,metadata,answer FROM dc_ai_turns
    WHERE conversation_id=(($1->>0)::text) AND id=(($1->>1)::text)$dc_command$),
('222c798608a73166cd29f1e1ccfcf9c6bff56745ca142a72aef22b3d302add2b', 1, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) ORDER BY e.id DESC LIMIT 21$dc_command$),
('24065ff8d842f54f1b2fdbeb9b6d1024d65abf8f98d98527c000952e5b85fabc', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.campus=(($1->>3)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('2427b92a6fbe05afada658480c954d7e1bbd907fd858078db78a6f69c9a4a070', 3, true, true, $dc_command$SELECT id,name FROM social_profiles WHERE id!=(($1->>0)::text)
    AND ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>1)::integer) AND substr(auth_id,1,6)<>'guest:') AND name_key LIKE (($1->>2)::text) ESCAPE '\' ORDER BY name_key LIMIT 20$dc_command$),
('25264c8c3a935743de654cbf7edf2a30c3b9a13c9d09233dede35b915627afdf', 1, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') ORDER BY e.id DESC LIMIT 21$dc_command$),
('25712c574556a87011aca495d25d43bf777be549b383d9ea8a17ceb1c8f837b1', 9, true, true, $dc_command$WITH sent AS (INSERT INTO social_messages (chat_id,author_id,text,created_at,client_id)
      SELECT c.id,m.user_id,(($1->>0)::text),(($1->>1)::bigint),(($1->>2)::text) FROM social_chats c JOIN social_chat_members m ON m.chat_id=c.id
      WHERE c.id=(($1->>3)::text) AND m.user_id=(($1->>4)::text) AND (c.kind='group' OR EXISTS(
        SELECT 1 FROM dc_dm_contacts peer WHERE peer.chat_id=c.id AND peer.user_id=m.user_id AND peer.can_send))
      AND (SELECT COUNT(*) FROM social_messages WHERE author_id=(($1->>5)::text) AND created_at>=(($1->>6)::bigint))<36
      ON CONFLICT(author_id,client_id) DO NOTHING
      RETURNING id,text,author_id AS "authorId",created_at AS "createdAt"), updated AS (
      UPDATE social_chats SET updated_at=GREATEST(updated_at,(($1->>7)::bigint)) WHERE id=(($1->>8)::text) AND EXISTS(SELECT 1 FROM sent)
    ) SELECT * FROM sent$dc_command$),
('261095951023ad1422259af6b4ee615be82159a52b964be65ba663d55c34251b', 22, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>17)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>18)::text),user_id,(($1->>19)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>20)::text))<=(($1->>21)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('27d9ae0b1e4b119046c6c6ce6fe5b1d47476f1c09afe6a9e494259f5d98e25a7', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('288ba781a14968013e8886a05c7e9b3d92d611f61dc24104577ef4adec602a85', 15, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text))$dc_command$),
('28e1385d6a8a353c1f63689dab3b9cad513e51d95e29221ae6b568a54a581a6e', 9, false, false, $dc_command$INSERT INTO dc_ai_turns(conversation_id,id,kind,question,answer,metadata,created_at)
      SELECT c.id,(($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::bigint) FROM dc_ai_conversations c WHERE c.id=(($1->>6)::text) AND c.owner_key=(($1->>7)::text)
      AND (SELECT COUNT(*) FROM dc_ai_turns t WHERE t.conversation_id=c.id)<(($1->>8)::bigint)
      ON CONFLICT(conversation_id,id) DO NOTHING$dc_command$),
('2a37186029aa6f4aa38555aa7d9a9bf8209b19120e9e3fe0f4e85e283cec33a6', 21, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text))$dc_command$),
('2b50916cb4d6b3a9f7c668980321831494b3b60b8380065bf5693433f6df8b6a', 2, true, true, $dc_command$SELECT pair_id AS pair FROM dc_dm_requests WHERE id=(($1->>0)::text) AND recipient_id=(($1->>1)::text) AND status='accepted'$dc_command$),
('2cb10b2503318f9d03a39b8882909d0c179c30f43f63b9b119833c7aa5042709', 2, true, true, $dc_command$SELECT id,title,updated_at AS "updatedAt" FROM dc_ai_conversations
        WHERE owner_key=(($1->>0)::text) ORDER BY updated_at DESC,id LIMIT 101 OFFSET (($1->>1)::bigint)$dc_command$),
('2e1180f5d1207472430c3b22272a47c9172519a5d54ebec96ccce352be1e17a1', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('2f933c9171abec6f923c456e30df7f41d8e8bbc87c9ea0eac63744ee339f97d4', 16, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>11)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>12)::text),user_id,(($1->>13)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>14)::text))<=(($1->>15)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('30353d41909af024ab24f780c93f01e3fb2cb76c096788c9ce58f54b82781ae3', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('30f8c99500e8a84ded5d95b5a877f1b714dc089b2673d1a896767bfac596d965', 0, false, false, $dc_command$UPDATE dc_square_entries AS e SET status='approved' WHERE e.status='pending'
    AND NOT EXISTS(SELECT 1 FROM dc_square_reports r WHERE r.entry_id=e.id)
    AND (e.parent_id IS NULL OR EXISTS(
      SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.parent_id IS NULL
      AND (parent.status='approved' OR (parent.status='pending' AND
        NOT EXISTS(SELECT 1 FROM dc_square_reports r WHERE r.entry_id=parent.id)))))$dc_command$),
('337dbf83bfda8f6cc9e9b71b5639aaee71e9b32aa10e4197f48ff27ff7431e48', 1, true, true, $dc_command$SELECT COUNT(*) AS calls, SUM(CASE WHEN result='ok' THEN 1 ELSE 0 END) AS good, ROUND(AVG(latency_ms)) AS ms,
      SUM(input_tokens) AS input, SUM(output_tokens) AS output, SUM(upper_usd_micros) AS micros,
      COUNT(upper_usd_micros) AS priced FROM dc_ai_events WHERE created_at>=(($1->>0)::bigint)$dc_command$),
('342066d4b725d3fb533c59ef8257268a50c97d1de6e875d401347cded70d4578', 1, true, true, $dc_command$SELECT id,parent_id,created_at,snapshot FROM dc_search_records WHERE id=(($1->>0)::text)$dc_command$),
('3549b9ddf014b2b577c0c51a2a0a30dc7fa97684f977098f9b324c4c6d79d114', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.campus=(($1->>3)::text) AND e.offer_id=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('3a6204852cae8a919a31360cfb4733ce19f923e006e28304e9ade1b1d84b1f11', 0, true, true, $dc_command$SELECT created_at,model,result,latency_ms FROM dc_ai_events ORDER BY id DESC LIMIT 8$dc_command$),
('3af9404815f04bdc5f6886543a13ace1ca77e112ea8b1b9b3130df29a84a805e', 5, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text))$dc_command$),
('3b3db581c8da4f70c157334ef13cb4be2860e7759a750090b337d2a949d7b029', 0, true, true, $dc_command$SELECT 1 AS ok FROM dc_pg_migrations WHERE name='004_community.sql'$dc_command$),
('3bb7676907579bd00bc46056e71e8d35ad6aedd941e673b358da9a76ec194421', 1, true, true, $dc_command$SELECT e.id,e.parent_id FROM dc_square_entries e WHERE e.id=(($1->>0)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved'))$dc_command$),
('3ddfb00a95b096f01e896cc76026e5a53fb930baa3add3a753534148b2c707b8', 2, true, true, $dc_command$SELECT 1 AS found FROM social_posts p
      JOIN social_profiles a ON a.id=p.author_id WHERE p.id=(($1->>0)::bigint) AND ((CASE WHEN substr(a.auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>1)::integer) AND substr(a.auth_id,1,6)<>'guest:')$dc_command$),
('3eaa34571c2608e430b01a79561622eaba8b1dcdecd5c8dc0c202a08ec56b24b', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('3f82b2c5ca9b629a4c3d08a04c15f631b3605b195849b5003c462bc746852710', 9, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.campus=(($1->>6)::text) AND e.offer_id=(($1->>7)::text) AND e.id<(($1->>8)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('3fd5aaa95e5821f34cc3601b24ab87732a7480aad29884753a0308a22990d7f5', 5, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text))$dc_command$),
('40198c7d5cc6529d37cb4d7b8a8fe7b0356d64f856f360db99e23a53ee35afc6', 27, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>22)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>23)::text),user_id,(($1->>24)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>25)::text))<=(($1->>26)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('402d8a46563ef970e51374e24bd9f24c31dc93d96ec071a2f0d456ea02cf5c06', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.campus=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('405fd533941ff9459a2b9368dd9dd7a97ac1c05d469a07603f23958faa6dc233', 2, true, true, $dc_command$SELECT id,text,author_id AS "authorId",created_at AS "createdAt",chat_id AS "chatId"
      FROM social_messages WHERE author_id=(($1->>0)::text) AND client_id=(($1->>1)::text)$dc_command$),
('4117cb4b83cc7fa52b90f01d9a1ec120f83eb8a601bd0601da92376cf3f6dcb1', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('44230207e950d32193bddf5e0ecd757133187d555195a3e6469f37688f09a2e2', 2, false, false, $dc_command$DELETE FROM social_likes WHERE post_id=(($1->>0)::bigint) AND user_id=(($1->>1)::text)$dc_command$),
('44745b967de05295c17b72fb7bce48a59992f7e7179141e719e8ba01ac0ffc02', 1, false, false, $dc_command$DELETE FROM dc_square_reports WHERE entry_id=(($1->>0)::bigint)$dc_command$),
('45963b62d57d9096f753ed1fca28b4318786f2e55135aef2ab911888e187447d', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('45f2dae57a391fbf4b430e000c81f5e42d8eedc27677abc76ccd5e9dd047ad1a', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('4761db251c9cb371c44608abf8fa38d6730cf5a66844e43581b26ce72fe49087', 21, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>16)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>17)::text),user_id,(($1->>18)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>19)::text))<=(($1->>20)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('481dcb5dff3f654758bd0aaa2fc64190f63293426261af75580f95f822c44e74', 8, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.campus=(($1->>6)::text) AND e.offer_id=(($1->>7)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('49894d686fafcb8f4d3137bd855579aad6a52ca7b4ebb9189070756fe7905902', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.offer_id=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('49b6edda9412a645183d71851eff36f5f0865492859157659f97d4fa21c1338d', 7, true, true, $dc_command$SELECT
    (SELECT COUNT(*) FROM dc_square_entries e WHERE e.parent_id IS NULL AND e.status='approved' AND e.created_at>=(($1->>0)::bigint)) AS posts,
    (SELECT COUNT(*) FROM dc_square_entries e JOIN dc_square_entries parent ON parent.id=e.parent_id
      WHERE e.status='approved' AND parent.status='approved' AND e.created_at>=(($1->>1)::bigint)) AS replies,
    (SELECT COUNT(DISTINCT e.author_id) FROM dc_square_entries e WHERE e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.created_at>=(($1->>2)::bigint)) AS authors,
    (SELECT COUNT(*) FROM dc_dm_requests WHERE created_at>=(($1->>3)::bigint)) AS invitations,
    (SELECT COUNT(*) FROM dc_dm_requests WHERE status='accepted' AND updated_at>=(($1->>4)::bigint)) AS approvals,
    (SELECT COUNT(DISTINCT m.chat_id) FROM social_messages m JOIN social_chats c ON m.chat_id=c.id
      WHERE c.kind='direct' AND m.created_at>=(($1->>5)::bigint)) AS active,
    (SELECT COUNT(*) FROM social_messages m JOIN social_chats c ON m.chat_id=c.id
      WHERE c.kind='direct' AND m.created_at>=(($1->>6)::bigint)) AS messages,
    (SELECT COUNT(*) FROM dc_square_marks m JOIN dc_square_entries e ON m.entry_id=e.id
      WHERE m.kind='like' AND e.status='approved') AS likes,
    (SELECT COUNT(*) FROM dc_square_marks m JOIN dc_square_entries e ON m.entry_id=e.id
      WHERE m.kind='save' AND e.status='approved') AS saves,
    (SELECT COUNT(*) FROM dc_square_reports r JOIN dc_square_entries e ON e.id=r.entry_id
      WHERE e.status IN ('approved','pending')) AS flagged,
    (SELECT COUNT(*) FROM dc_dm_reports WHERE status='pending') AS reports$dc_command$),
('4b6edbb50da68e4f10cad80e6d1f89d515724c94ea2aaf31e262b6e97f26e5bc', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('4c15ffc8224df4b63a9e5bbb4e050c6bc75740ad308dc5d8b5ca674caa23d1f7', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('4dc23049cb67b059f9f7cc330c2c8fee8aaf64ef5ba63b318a4e8fd6097b002e', 28, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text),(($1->>27)::text))$dc_command$),
('4e6889178b659e7ac298d7616af1d5e0f7897dec4d5f57d6876e1af9381be302', 27, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text))$dc_command$),
('507491d66369024707bb469aea523ca78330a3430a0d13e3e37f15cec9b928c5', 29, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text),(($1->>27)::text),(($1->>28)::text))$dc_command$),
('50c2eb6b97df15cae361772ce4906692f64cd05c31757fbaed4949550400be21', 19, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>14)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>15)::text),user_id,(($1->>16)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>17)::text))<=(($1->>18)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('5206950fe2841645fbd77ef4a14d4c911c9e9996309e0958a98d0785b5edefe8', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('531bf5f3ae1a666d223b6e1006baf6653163bb9665cb25ea367bd37f8594ffa0', 1, false, false, $dc_command$DELETE FROM dc_password_attempts WHERE expires_at<=(($1->>0)::bigint)$dc_command$),
('5390ced5d37808b948476f6a7c3a0b8f52ad14a49733e8237b9f33208414a0d7', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('539b2275e1ba4ee341c786f945d9c5a347426afadfb2cd047cfe4780dd579fba', 6, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text))$dc_command$),
('53ca57fe091eeaa3e467e1ec98b1c924a672d00bba3145d1ec2f11e887584e4a', 10, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text))$dc_command$),
('56f4ec1eff117c0724fe7ac11f647e05afa9491805e796876e83a821a15c9c71', 29, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text),(($1->>27)::text),(($1->>28)::text))$dc_command$),
('5715739defafa3be50f9921d99b05fe9128775671e860ad569b834d94f824a3c', 1, true, true, $dc_command$SELECT p.id,p.name FROM dc_dm_blocks b JOIN social_profiles p ON p.id=b.target_id
      WHERE b.owner_id=(($1->>0)::text) ORDER BY b.created_at DESC,p.id$dc_command$),
('57493c685e3c79134c38cde5423effa1769f3d79f9c2acc897a8b7461a944ec0', 7, true, false, $dc_command$INSERT INTO social_comments (post_id,author_id,text,created_at)
    SELECT (($1->>0)::bigint),(($1->>1)::text),(($1->>2)::text),(($1->>3)::bigint) WHERE (SELECT COUNT(*) FROM social_comments WHERE author_id=(($1->>4)::text) AND created_at>=(($1->>5)::bigint))<20
      AND EXISTS(SELECT 1 FROM social_posts WHERE id=(($1->>6)::bigint))
    RETURNING id,text,author_id AS "authorId",created_at AS "createdAt"$dc_command$),
('5789f41192e12e940f2c8c93727e165fc01bf042365aa318392106218875e7b4', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.offer_id=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('57ac4033500b9849b7e29ea4d56bd31dbaf5bfbb2bfa0ddbcca39b5219505c65', 30, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text),(($1->>27)::text),(($1->>28)::text),(($1->>29)::text))$dc_command$),
('58fce8603353e5eef1a40218d104a7a9bc041874f7251df0ceeb364a60df8dfb', 14, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text))$dc_command$),
('5aa2dfd59f66af50fc3f57b10a024e63ae55442bc481cf856141df4def90401b', 2, true, true, $dc_command$SELECT m.id,m.text,m.author_id AS "authorId",p.name AS "authorName",m.created_at AS "createdAt"
      FROM social_messages m JOIN social_profiles p ON p.id=m.author_id WHERE m.chat_id=(($1->>0)::text) AND m.id>(($1->>1)::bigint)
      ORDER BY m.id ASC LIMIT 51$dc_command$),
('5b3eca6ce38c492fb0fe05f7cd7904c73a1e3578a60bb7d9d97f7d3e0c492663', 8, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text))$dc_command$),
('5c89d913b167f66280cb09bd664a5f78854249979863eb497b552474b945d22a', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.offer_id=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('5d358ba5f8d25204ba6dc9d10624cc785388c25457a5303f030ca8b4e1ded482', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('5e3a323ef8f856f1ae4cfa959ae954c608fef466ec29cddfd307e95a0d6e775d', 18, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>13)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>14)::text),user_id,(($1->>15)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>16)::text))<=(($1->>17)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('5f09903618e79903cf33aebd8adf62072374a49acbb58c4d307abbd56735d436', 2, false, false, $dc_command$INSERT INTO social_chats(id,kind,name,owner_id,created_at,updated_at)
      SELECT pair_id,'direct','',sender_id,updated_at,updated_at FROM dc_dm_requests
      WHERE id=(($1->>0)::text) AND recipient_id=(($1->>1)::text) AND status='accepted' ON CONFLICT(id) DO NOTHING$dc_command$),
('5f5dcd25b150e837b98550208564ea67ee0af1b7185bd3f5fd457c04cca8c430', 2, false, false, $dc_command$UPDATE dc_dm_requests SET status='cancelled',updated_at=(($1->>0)::bigint) WHERE pair_id=(($1->>1)::text) AND status='pending'$dc_command$),
('604b92c68a4a2318b41566413700be2480bda50c9a2fc54ce7687546eb7bd145', 11, true, false, $dc_command$INSERT INTO dc_square_entries(parent_id,author_id,topic,body,created_at,status,campus,offer_id)
    SELECT (($1->>0)::bigint),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::bigint),'approved',(($1->>5)::text),(($1->>6)::text) WHERE (SELECT COUNT(*) FROM dc_square_entries WHERE author_id=(($1->>7)::text) AND created_at>(($1->>8)::bigint))<12
    AND (CAST((($1->>9)::bigint) AS BIGINT) IS NULL OR EXISTS(SELECT 1 FROM dc_square_entries WHERE id=(($1->>10)::bigint) AND parent_id IS NULL AND status='approved')) RETURNING id$dc_command$),
('608b5df4e776135a3ae6d0247e0221ffd9decc1bd06763e4a892db06dd9e1d76', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('60ef4dbb777896be300d8fa3502e0748c2f9af5f40ea7f3bd79abde40cdd2751', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.offer_id=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('6191573e9146a2fe558c55b3941ee010e89a1534b4ded42a59294648f2625828', 2, true, true, $dc_command$SELECT id,name FROM social_profiles WHERE auth_id=(($1->>0)::text) AND created_at>(($1->>1)::bigint)$dc_command$),
('629ad8af5df5db2f52e906a288b7da3c55760f92b59b41cc2b8400c2a258cc18', 9, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text))$dc_command$),
('631f058f1b6aa24b1329f6c71a3f65edc59d442e377d5811fe2e7f71c9086728', 10, true, false, $dc_command$INSERT INTO dc_campus_feedback(dish_id,dish_name,place,kind,message,user_id,created_at)
    SELECT (($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::bigint) WHERE
    (SELECT COUNT(*) FROM dc_campus_feedback WHERE user_id IS NOT DISTINCT FROM (($1->>7)::text) AND created_at>(($1->>8)::bigint)) < (($1->>9)::bigint) RETURNING id$dc_command$),
('633cc37d1c8a405ac12b94ed11e47c8207ac22cccde596f17087fbea660b9412', 3, false, false, $dc_command$INSERT INTO social_likes(post_id,user_id,created_at) SELECT id,(($1->>0)::text),(($1->>1)::bigint) FROM social_posts WHERE id=(($1->>2)::bigint)
      ON CONFLICT(post_id,user_id) DO NOTHING$dc_command$),
('6433c3bb0b1351bfd5253304c18534150fb78a57617059c545ff64f557930844', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('65558194e4bc6f14ef3b720abea3699a34b5768ff98f803cd8595d78d2356f61', 7, false, false, $dc_command$INSERT INTO dc_ai_events (created_at,model,result,latency_ms,input_tokens,output_tokens,upper_usd_micros) VALUES((($1->>0)::bigint),(($1->>1)::text),(($1->>2)::text),(($1->>3)::integer),(($1->>4)::integer),(($1->>5)::integer),(($1->>6)::bigint))$dc_command$),
('656de5e0c0c32f957e57bb801cee936b9ce70910d9b77ad1ce55318dd9821bf9', 5, true, false, $dc_command$INSERT INTO dc_password_accounts (username,account_id,salt,password_hash,created_at)
        VALUES ((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::bigint)) ON CONFLICT(username) DO NOTHING RETURNING account_id$dc_command$),
('660e27f6b8814fd0fb5b65baeb4a18a2f4567e2d972b907d5c440d77cc8643c3', 5, false, false, $dc_command$INSERT INTO dc_ai_conversations(id,owner_key,title,created_at,updated_at) VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::bigint),(($1->>4)::bigint))
      ON CONFLICT(id) DO NOTHING$dc_command$),
('672c289ebf4d3449481b9390f9257549f52f6348a03a0a7a264bf178fbb0abf9', 30, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text),(($1->>27)::text),(($1->>28)::text),(($1->>29)::text))$dc_command$),
('6877e143ebde0e8df24b85b1074c03153f456c12aa3ac436551df883fbc85c72', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.campus=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('6ab080b745f169d53c87af8211e0a960f9779193924fc5688ce3f31b9f37feed', 3, true, true, $dc_command$SELECT p.id,p.text,p.author_id AS "authorId",a.name AS "authorName",p.created_at AS "createdAt",
  (SELECT COUNT(*) FROM social_likes l WHERE l.post_id=p.id) AS "likeCount",
  EXISTS(SELECT 1 FROM social_likes l WHERE l.post_id=p.id AND l.user_id=(($1->>0)::text)) AS liked,
  (SELECT COUNT(*) FROM social_comments c WHERE c.post_id=p.id) AS "commentCount"
  FROM social_posts p JOIN social_profiles a ON a.id=p.author_id WHERE ((CASE WHEN substr(a.auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>1)::integer) AND substr(a.auth_id,1,6)<>'guest:') AND p.id<(($1->>2)::bigint)
      ORDER BY p.id DESC LIMIT 26$dc_command$),
('6cda7aebd4144abf95c7f36921486e223ec90b3fdf0fa20c00decee5c8c3b69e', 22, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text))$dc_command$),
('6d12b1e236bdb5403ddb23f8d76f0ce0a1a05ddabcbe63008591788034e039fa', 23, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>18)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>19)::text),user_id,(($1->>20)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>21)::text))<=(($1->>22)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('6e696f7be6f6131517448802dd32d31dd37f09e636d1a77f2dbc9b7e3eac31b4', 33, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text)),((($1->>23)::text)),((($1->>24)::text)),((($1->>25)::text)),((($1->>26)::text)),((($1->>27)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>28)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>29)::text),user_id,(($1->>30)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>31)::text))<=(($1->>32)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('6f09a780ad8c6fc895e592442c988a4158ecd861d186bdf77d9d6441992edd80', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.offer_id=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('6f72f5a1af55284534b84938cbe1d74efc8df64431fa3b1c770bb68d5a046ad6', 3, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text))$dc_command$),
('70123b15a22bb21ff713b534b94beb0a5907078c468021a35e54481d6a5e664d', 0, true, true, $dc_command$SELECT e.id,e.body,e.topic,e.status,p.name,
      (SELECT STRING_AGG(DISTINCT reason, ',') FROM dc_square_reports WHERE entry_id=e.id) AS reports
      FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id
      WHERE e.status IN ('approved','pending') AND EXISTS(SELECT 1 FROM dc_square_reports WHERE entry_id=e.id)
      ORDER BY e.created_at LIMIT 40$dc_command$),
('7065e9d69c8a3166421be9eff16895f852b98f15ad5fd4878eae9a6dd10d21ad', 10, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>5)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>6)::text),user_id,(($1->>7)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>8)::text))<=(($1->>9)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('710226427207668ff7f41f9fe7589cb3a8b170235c52d950d41b71d36ca3c9a9', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('7256669630c0bf309561061c45f18074532012f8b186e7d2b47a89fb3e5cf8fd', 17, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>12)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>13)::text),user_id,(($1->>14)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>15)::text))<=(($1->>16)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('7334f2fbf38cd767813c30469fce2cc94e24236ad074f08e28b6dfc331a37584', 8, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.campus=(($1->>5)::text) AND e.offer_id=(($1->>6)::text) AND e.id<(($1->>7)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('7350d8d8ac79bb186a828a0b5a86ddfa5cf128cd6bcf9a740bb7dfd821826620', 2, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text))$dc_command$),
('7417c3eb02e91268402e016604cbdb019a0cfc8ba8777de206820154a451ac3e', 26, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text))$dc_command$),
('75d1b3bbb55dbf542d2674db26061d2c48b57c5d53d76b73c988744b876d7b09', 2, true, true, $dc_command$SELECT snapshot FROM dc_search_records WHERE id=(($1->>0)::text) AND session_hash=(($1->>1)::text)$dc_command$),
('75f373100dd629c2532358b9dc957b6fb75e15192b8fc613e123dcfb2a4c45da', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.campus=(($1->>5)::text) AND e.offer_id=(($1->>6)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('769f2f4b45c9acb609dae45000ac6c5d71ed50da7acebb16d6c0c92420699c86', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('776de3bbee6ecead64477ccda03d0d6213e653a1337719da8b0d9e14c1ae5d42', 3, true, true, $dc_command$SELECT s.id,s.created_at,s.mode,s.outcome,(s.snapshot::jsonb)->>'query' AS query,
      (SELECT COUNT(*) FROM dc_search_feedback f WHERE f.search_id=s.id) AS feedback
      FROM dc_search_records s WHERE (($1->>0)::text)='' OR EXISTS(SELECT 1 FROM dc_search_feedback b WHERE b.search_id=s.id AND b.state=(($1->>1)::text))
      ORDER BY created_at DESC,id DESC LIMIT 31 OFFSET (($1->>2)::bigint)$dc_command$),
('782f3987933c9a141121e3068801d825d7feaa69b5400c93da18c263a12c4e71', 12, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text))$dc_command$),
('797bf848386e1cab2dfa03b17876acc37e83e3670f407360b7a7fa031672176c', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.campus=(($1->>3)::text) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('7a566442c536092f7cc676f36e82da1afefe3b89ed3833785c17105f5530553a', 12, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>7)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>8)::text),user_id,(($1->>9)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>10)::text))<=(($1->>11)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('7acf9c60ecd2e9a38b695f8994b737b1989cb0cec3b6352043d64cfc0ff9b03d', 2, true, true, $dc_command$SELECT id,title,updated_at AS "updatedAt" FROM dc_ai_conversations WHERE id=(($1->>0)::text) AND owner_key=(($1->>1)::text)$dc_command$),
('7b580bfa8f5b24e0bce0d693e45480944dc2df8a4753e2d4a9bc701627a9976a', 4, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text))$dc_command$),
('7b8320f800a88932217fae99a537d4300d2a5369ca4062adeb8a29557bf73be1', 25, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>20)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>21)::text),user_id,(($1->>22)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>23)::text))<=(($1->>24)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('7c549f381a32991451e1f58017b8433bbb42f6c78e35d61624591ea6d7ac44cc', 25, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text))$dc_command$),
('7cbd403ab6da7200f5bf0e58566e865231a61f2a421d12082b112bf2114ae9ea', 26, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>21)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>22)::text),user_id,(($1->>23)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>24)::text))<=(($1->>25)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('7cd2b503a26dbda6e0accc1f61fd9f3c7577786b7f7afa9be62843bdb6c9b9f0', 9, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>4)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>5)::text),user_id,(($1->>6)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>7)::text))<=(($1->>8)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('7e892cbd445b172f6851bcae12aff28624d334033ed09917908b1623154ed239', 3, false, false, $dc_command$INSERT INTO dc_sessions (token_hash, account_id, expires_at) VALUES ((($1->>0)::text),(($1->>1)::text),(($1->>2)::bigint))$dc_command$),
('8107ced2a06daf32b4e347be83e08693e3f26a702850f97d004363a3a8cfbb54', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) ORDER BY e.id DESC LIMIT 21$dc_command$),
('8179d4fbeb452cbd28171e72a761720be54540611dd51a234b7ad422d79d401a', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('81b88629ba6003c5ee2edc25b39022af5bb531ca7fe65cdfe398d570deb476a9', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('822cac87be9d888d670071f1771ab5c90931ef833c18e1747165a5b4132c5f95', 0, true, true, $dc_command$SELECT 1 AS present FROM dc_square_entries AS e WHERE e.status='pending'
    AND NOT EXISTS(SELECT 1 FROM dc_square_reports r WHERE r.entry_id=e.id)
    AND (e.parent_id IS NULL OR EXISTS(
      SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.parent_id IS NULL
      AND (parent.status='approved' OR (parent.status='pending' AND
        NOT EXISTS(SELECT 1 FROM dc_square_reports r WHERE r.entry_id=parent.id))))) LIMIT 1$dc_command$),
('82f82aca0bf3a025462ce90b5a8011b073e21e9600becd41584c41975d1f2628', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) ORDER BY e.id DESC LIMIT 21$dc_command$),
('85c8cbf3985aa7f95c07587d78620b28af642bd34eab1210dcf15404332a4f7b', 11, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text))$dc_command$),
('86663e1c6404c9d77133ea4b4c00d76f62d8a6bacc649ad7f8db05a6c0d1c9ba', 1, true, true, $dc_command$SELECT id,name FROM social_profiles WHERE auth_id=(($1->>0)::text)$dc_command$),
('86c5f7f0daf839a2086ddc31653df2480f509e19b451e6501cc9fab86f4e5a5d', 3, true, true, $dc_command$SELECT t.id,t.kind,t.question,t.answer,t.metadata,t.created_at FROM dc_ai_turns t
  JOIN dc_ai_conversations c ON t.conversation_id=c.id WHERE c.id=(($1->>0)::text) AND c.owner_key=(($1->>1)::text) AND t.id=(($1->>2)::text)$dc_command$),
('8756ddbba4558217518673f07240c87b666b28fdde47f0b528f315237c6f90d8', 6, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text))$dc_command$),
('8be6a4d8f7652ff0473bc5f01037f8b52dd50af94278751715c13c7b0f3f620e', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.offer_id=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('8c4ebc5237a9178dea34b5fc32230aa01058dddb044021cfb4b13f90cdf9a062', 5, false, false, $dc_command$INSERT INTO social_profiles (auth_id,id,name,name_key,created_at)
      VALUES ((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::bigint)) ON CONFLICT (auth_id) DO UPDATE SET name=excluded.name,name_key=excluded.name_key$dc_command$),
('8d61b412de0ad8240ba9b1f7ddf17ce78a0a827b1a72d30f708772928043d340', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.id<(($1->>1)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('8df259c35fdf7ba762f18cd131f9215fad4d0d55092994af6fdb891e2ee32aa9', 1, false, false, $dc_command$DELETE FROM dc_food_search_burst WHERE bucket < (($1->>0)::bigint)$dc_command$),
('8e2a8a9d55cae114e5174e04f981ea12c180df5ef3feefb5680c18b93bf8a14d', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('8e4ab5ce4aa50482e820a470c1ff06ffb83a32212202f630b51ad05ca3fd921a', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.campus=(($1->>6)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('8e791d75baa477512422b840cbe3e7229e3e5f27f01781163d83f01114edff15', 28, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text),(($1->>27)::text))$dc_command$),
('8f437c240f8755390333afad884f9eac2bb6bb99c056433b4485159ff19f1011', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.offer_id=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('9011b89db942beb837319acd389418aa423f3dfe3c9a32c7e8b11a2fd32a63b5', 3, false, false, $dc_command$UPDATE dc_dm_requests SET status='accepted',updated_at=(($1->>0)::bigint) WHERE id=(($1->>1)::text) AND recipient_id=(($1->>2)::text) AND status='pending'
      AND NOT EXISTS(SELECT 1 FROM dc_dm_blocks b WHERE (b.owner_id=sender_id AND b.target_id=recipient_id)
        OR (b.owner_id=recipient_id AND b.target_id=sender_id))
      AND NOT EXISTS(SELECT 1 FROM dc_dm_settings s WHERE s.user_id IN (sender_id,recipient_id) AND s.policy<>'requests')$dc_command$),
('91232d51e4cf6d61b70b726bbc9b71416a453bccdccc3cf4179693d024baf2df', 1, true, true, $dc_command$SELECT owner_key FROM dc_ai_conversations WHERE id=(($1->>0)::text)$dc_command$),
('918d05125225ba9a7eba3af7b8f52f84a5f0a16a377f12bd50cd1311fc39b901', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('91db52ce11ecdf09eee4b8066828f98de7423ac63ac10eef696b15f644cb1116', 2, true, false, $dc_command$DELETE FROM social_posts WHERE id=(($1->>0)::bigint) AND author_id=(($1->>1)::text) RETURNING id$dc_command$),
('9203e3ebbb75ec967b8a5469ca60f08a6e68ad861d45c97814de0419ef55507c', 15, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>10)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>11)::text),user_id,(($1->>12)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>13)::text))<=(($1->>14)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('92cd3555452164a6c2b171d25a3e7b4da21301450847d08f087d94c18db300e0', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('930372ef9c64e39fbb230724c68b02c6feb894f12b0c723c1bd5ad61fa30bcc4', 2, true, true, $dc_command$SELECT m.id,m.text,m.author_id AS "authorId",p.name AS "authorName",m.created_at AS "createdAt"
      FROM social_messages m JOIN social_profiles p ON p.id=m.author_id WHERE m.chat_id=(($1->>0)::text) AND m.id<(($1->>1)::bigint)
      ORDER BY m.id DESC LIMIT 51$dc_command$),
('944e03f1107262b0ed3a44c014fe45e6362a6e11a99acb18c2dc0168162a31d2', 5, true, false, $dc_command$INSERT INTO social_posts (author_id,text,created_at)
    SELECT (($1->>0)::text),(($1->>1)::text),(($1->>2)::bigint) WHERE (SELECT COUNT(*) FROM social_posts WHERE author_id=(($1->>3)::text) AND created_at>=(($1->>4)::bigint))<6
    RETURNING id,text,author_id AS "authorId",created_at AS "createdAt"$dc_command$),
('9457a525170663b592c4b2e6ffea933cd20e00a1d0aba83f38a8b8458fd496f4', 10, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text))$dc_command$),
('955f931725cb6c6e70eb213f45e6fa23f35778e362fc49ceb1c1e5f8ca9e995f', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('96b74a88af2888c17e35d64fed8a107db3fae8acf1cc9fd82dd391eb46e9c2da', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.id<(($1->>1)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('96bc00331dc38e75fcf66b9fd35dc0ad0192d78200a941e89c8ad15d375336e3', 2, false, false, $dc_command$INSERT INTO social_chat_members(chat_id,user_id,joined_at)
      SELECT r.pair_id,p.id,r.updated_at FROM dc_dm_requests r JOIN social_profiles p ON p.id IN(r.sender_id,r.recipient_id)
      WHERE r.id=(($1->>0)::text) AND r.recipient_id=(($1->>1)::text) AND r.status='accepted' ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('970fd141bf62d9b4fa9b9217e8e6e4c98699253b2c6104cfb4e37eb3d7d864b8', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('97239de183a9afa8588267e574d0f29409482d7793faf9d0b47ce59019fee37a', 17, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text))$dc_command$),
('978c9cd9555eb6eaa8ff264d31887dd04ba150b519fd701d85d80fcff6f6eade', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('97dd83c2c67c4a14145ce23399e6a8d2a214b43bf0d9cd3de46dbb969a27b3ba', 16, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text))$dc_command$),
('97faeadcd59a4ed7371993308def814ec2f54a2993f9a696c849df62892392b9', 4, false, false, $dc_command$UPDATE dc_dm_requests SET status='cancelled',updated_at=(($1->>0)::bigint) WHERE status='pending'
      AND (recipient_id=(($1->>1)::text) OR sender_id=(($1->>2)::text)) AND (($1->>3)::text)<>'requests'$dc_command$),
('98391ef1990bc64c8223aef7058ed27a116c59636d3e18e019b2867b446bbc3d', 24, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>19)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>20)::text),user_id,(($1->>21)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>22)::text))<=(($1->>23)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('99fe5ced28e0e230c11a63e8f7af077cee7264abcebdb0ce91d1ee59f22ff0b9', 1, false, false, $dc_command$DELETE FROM dc_oauth_flows WHERE expires_at<=(($1->>0)::bigint)$dc_command$),
('9b576fbe81e165cd379a581b0e766c8f61a42663605fae3d20df6ee92976cefa', 28, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>23)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>24)::text),user_id,(($1->>25)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>26)::text))<=(($1->>27)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('9d74f5a42953970bff98bfd1ec47abc284db86bec93446b98ad43ab33e3a5c0b', 3, true, false, $dc_command$DELETE FROM social_comments WHERE id=(($1->>0)::bigint) AND post_id=(($1->>1)::bigint) AND author_id=(($1->>2)::text) RETURNING id$dc_command$),
('9d8a6f1d91d2e7549d5b07364e38899082e7e11ac170423fdd1faff6b96efd3b', 15, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text))$dc_command$),
('9ed7707f5d8d4849553d799731ed60a2de8cf5f05cf418b9afd94225baab0ecb', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('9f4be7bd01df2c05e8d11c4a8bcf1895c215006b5485e619a62b24ffd0a1eb75', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.offer_id=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('9fb68f38aea1b881baf5346527bf66c749de175714c9b98feb3262fe9a965bac', 13, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text))$dc_command$),
('a0d09fcee3c200ffa9efc68e2d4f9c3cdc792c0ab309c3a24fc067d6b6fed120', 14, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>9)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>10)::text),user_id,(($1->>11)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>12)::text))<=(($1->>13)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('a159ec0e12ac5be0e2f9fe058ebf1a931401c317d31c2c05eebff7dafcb9e8e0', 7, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text))$dc_command$),
('a1b1ec27cefa0bbb4bae64ab001cb65f7e084b7845d863ee6f778d3556ab8279', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('a29d4ec3f406702da56fd0e77f4aa75fb30dcb77414635b94165dc0cf2b0f6de', 32, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text)),((($1->>23)::text)),((($1->>24)::text)),((($1->>25)::text)),((($1->>26)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>27)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>28)::text),user_id,(($1->>29)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>30)::text))<=(($1->>31)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('a3f7568eec1ff2a68c673e385cc8a8b8de28a48d9d2b2e8bbfa3fd366c389244', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.offer_id=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('a3f7a7fae916edef709ab444d57a57b80c0756706aafa27799051a1e1bfb9b0f', 20, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text))$dc_command$),
('a42243188932f74701bfeef1688f54b8e06cadca1cb9d9ac62f371dac1c6aaf9', 1, false, false, $dc_command$DELETE FROM dc_android_oauth_tickets WHERE expires_at<=(($1->>0)::bigint)$dc_command$),
('a58bb3b02e5679d6f6fac8e3deb506a488a37af96b85009ede0c970c0b0aecb1', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('a67c53c12b921373871309aed37fa32cb060c5873f35545c53b0072e6c6f47d3', 2, true, true, $dc_command$SELECT c.id,c.kind,c.owner_id AS "ownerId" FROM social_chat_members m
    JOIN social_chats c ON c.id=m.chat_id WHERE m.user_id=(($1->>0)::text) AND m.chat_id=(($1->>1)::text)$dc_command$),
('a73d4cf8f4b329b35baf082da4d6363c19c6bda566820b2aaefcaa198e72653a', 3, true, true, $dc_command$SELECT COUNT(*) AS "likeCount",
    EXISTS(SELECT 1 FROM social_likes WHERE post_id=(($1->>0)::bigint) AND user_id=(($1->>1)::text)) AS liked FROM social_likes WHERE post_id=(($1->>2)::bigint)$dc_command$),
('a819cdf21e25c5741aa016b47f82870595aa995960e1bc3fecf4317625c01d33', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('a95678a074d1bdde6902660fd670e7924e2475cb63b79aebe16d9b4f17528554', 4, true, true, $dc_command$SELECT m.reference,m.display_name,m.account_id,m.revision,a.username
    FROM dc_team_members m LEFT JOIN dc_password_accounts a ON a.account_id=m.account_id
    WHERE m.status=(($1->>0)::text) AND m.account_id<>(($1->>1)::text) ORDER BY m.requested_at DESC,m.reference LIMIT (($1->>2)::bigint) OFFSET (($1->>3)::bigint)$dc_command$),
('aa1f792f88c46c304f860fa149cb482f1a5e7db080e0ed95b8f7944e9566e428', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('aadab8543eb622489607f45a2a9241c53960a611990f4a76ca1bc9a7eff8982e', 1, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) ORDER BY e.id DESC LIMIT 21$dc_command$),
('aafc26d808cc2d8fce3a6ce46073ee4c5946f56780df663ada7e62ad37eeb06b', 3, true, true, $dc_command$SELECT conversation_id,id,created_at,kind,substr(question,1,140) AS preview
    FROM dc_ai_turns WHERE created_at>=(($1->>0)::bigint) AND created_at<(($1->>1)::bigint) ORDER BY created_at DESC,conversation_id DESC,id DESC
    LIMIT 20 OFFSET (($1->>2)::bigint)$dc_command$),
('abe2b3069d1340bc401ac2311f49ac267e4b70acce6f120037ca78d951289558', 1, true, true, $dc_command$SELECT * FROM dc_search_feedback WHERE search_id=(($1->>0)::text) ORDER BY updated_at DESC$dc_command$),
('ac1247e65465b4e5715b3144ce3c602943ef2623f194af97c5b8bf991917bcd0', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.id<(($1->>1)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('ac1912ac4dc4ab3874ba3fc40001fc1facc06074a7b031096d304eec6a660795', 26, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text))$dc_command$),
('ad270f3b8ef3094ce62e9dddf37929b9c08ff99d26fd94a8b2d70c34f8d89df3', 5, true, false, $dc_command$INSERT INTO dc_password_attempts (id,expires_at,attempts)
    VALUES ((($1->>0)::text),(($1->>1)::bigint),1)
    ON CONFLICT(id) DO UPDATE SET
      expires_at=excluded.expires_at,
      attempts=CASE WHEN dc_password_attempts.expires_at<=(($1->>2)::bigint) THEN 1 ELSE dc_password_attempts.attempts+1 END
    WHERE dc_password_attempts.expires_at<=(($1->>3)::bigint) OR dc_password_attempts.attempts<(($1->>4)::integer)
    RETURNING attempts$dc_command$),
('b000d4b4dada88fe9660894f22d3cc707b28d581c2c6b70d60f1c0d183f80f68', 3, true, true, $dc_command$SELECT p.id,p.text,p.author_id AS "authorId",a.name AS "authorName",p.created_at AS "createdAt",
  (SELECT COUNT(*) FROM social_likes l WHERE l.post_id=p.id) AS "likeCount",
  EXISTS(SELECT 1 FROM social_likes l WHERE l.post_id=p.id AND l.user_id=(($1->>0)::text)) AS liked,
  (SELECT COUNT(*) FROM social_comments c WHERE c.post_id=p.id) AS "commentCount"
  FROM social_posts p JOIN social_profiles a ON a.id=p.author_id WHERE ((CASE WHEN substr(a.auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>1)::integer) AND substr(a.auth_id,1,6)<>'guest:') AND p.id=(($1->>2)::bigint)$dc_command$),
('b03a3b86198dd043f4d1a90ad2b5946b0aa4e532488ee491bd06200a18faa100', 20, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>15)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>16)::text),user_id,(($1->>17)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>18)::text))<=(($1->>19)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('b0bc7016c40b617163e405c123754aa15173f86d84cd75af057f3df1fee51a85', 2, false, false, $dc_command$INSERT INTO dc_food_search_burst (bucket, client, used) VALUES ((($1->>0)::bigint), (($1->>1)::text), 1)
    ON CONFLICT(bucket, client) DO UPDATE SET used=dc_food_search_burst.used+1 WHERE dc_food_search_burst.used < 8$dc_command$),
('b0f618d1de91d9a920bcc40284ef47fa562658d003339782a44c443f22a5616d', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('b345603a5da9517ca051b70b062c8d788d729b5fdd896b02f14af473f78f53fc', 3, true, true, $dc_command$SELECT r.id,r.sender_id AS sender,p.id AS "userId",p.name,r.created_at AS "createdAt"
      FROM dc_dm_requests r JOIN social_profiles p ON p.id=CASE WHEN r.sender_id=(($1->>0)::text) THEN r.recipient_id ELSE r.sender_id END
      WHERE r.status='pending' AND (r.sender_id=(($1->>1)::text) OR r.recipient_id=(($1->>2)::text)) ORDER BY r.created_at DESC,r.id$dc_command$),
('b35cec5eafeb7e7138bb20b39715797dc7ac68a262d99bce85e0b52fb4e18b89', 19, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text))$dc_command$),
('b365422dfde0037da71e238faa8ae1c2e0718fa38b63ee941daa956b08bbcab6', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('b4b6b0c7dd6cec24119bc77e3651c7c9ca10e45c68b7709ae6f97e141986df9e', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.offer_id=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('b568109505a120c82d3ff80d82a9981004a119e796c3aebf1e1dff9d8cda3974', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.offer_id=(($1->>6)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('b633801f8d35c6efba6f8a0e82f4203a2d343fb61ce6cb1ba28ac2b0768e63eb', 2, false, false, $dc_command$DELETE FROM dc_dm_blocks WHERE owner_id=(($1->>0)::text) AND target_id=(($1->>1)::text)$dc_command$),
('b753ebbf345f9b01783aa4ce4bb869df4ede662f2eaa1a9f53023947434ab255', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('b76baf643fd356d23ae7c56f2e22152fdab8c0850b262500b7b3e665e010e83b', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('b995ff357465e48a9f29edc2771da490830262ed2e0b8f3eb6a19dc181f96ccc', 31, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text)),((($1->>23)::text)),((($1->>24)::text)),((($1->>25)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>26)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>27)::text),user_id,(($1->>28)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>29)::text))<=(($1->>30)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('b9ce0546135d00d964683e565da010b9c483e53fca3609e87e93f538dcabc962', 2, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text))$dc_command$),
('bacaa34eaced8225ee70203f8da5f7c7cefb56abffdadd63fe296d9a6f6702b2', 20, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text))$dc_command$),
('bc14cf62c588058ea505831b5356b73496d5d99797887d7d06ab51cfb33a54d0', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.offer_id=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('bcd8fa9c5d732d5f227e2b5209f5763c4cbe2794697a7c9c1f076239aee5f719', 12, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text))$dc_command$),
('be6ef38b138cc6f7fecad6312b007a004c3708a79a042763d7c17f56f4ed0653', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.campus=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('bf051e0c081c976b53e197362ec76e3502d21056410187c9f8ce08828f8fc8fc', 7, false, false, $dc_command$UPDATE dc_ai_conversations SET updated_at=(($1->>0)::bigint) WHERE id=(($1->>1)::text) AND owner_key=(($1->>2)::text) AND updated_at<(($1->>3)::bigint)
      AND EXISTS(SELECT 1 FROM dc_ai_turns WHERE conversation_id=(($1->>4)::text) AND id=(($1->>5)::text) AND created_at=(($1->>6)::bigint))$dc_command$),
('c0184110da3a6c423d122c965c709101230d8681ca11771a85faa9ef15d8141f', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('c1b956e2425814d2c7e7918f2aabc72f8000a655fc78d43c7ab5497b09cac28b', 3, false, false, $dc_command$DELETE FROM dc_square_marks WHERE entry_id=(($1->>0)::bigint) AND user_id=(($1->>1)::text) AND kind=(($1->>2)::text)$dc_command$),
('c2afedafc848f18a6f61411d1c918e7668edad641a4e2d85ac6b38bda868480d', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('c347cc09a22ff6e88e9df722e03e1735af4bc49fa0b19b8a900a314524154784', 3, true, false, $dc_command$UPDATE dc_square_entries SET status='hidden',body='',deleted_at=(($1->>0)::bigint)
        WHERE id=(($1->>1)::bigint) AND author_id=(($1->>2)::text) AND deleted_at IS NULL RETURNING id$dc_command$),
('c531f9ea4a8801e45de9d71b9c8e3c30554a167dd58ae9f1b0591d94440179ba', 20, true, false, $dc_command$INSERT INTO dc_dm_requests(id,pair_id,sender_id,recipient_id,status,created_at,updated_at)
      SELECT (($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),'pending',(($1->>4)::bigint),(($1->>5)::bigint) WHERE
        NOT EXISTS(SELECT 1 FROM social_chats WHERE id=(($1->>6)::text))
        AND NOT EXISTS(SELECT 1 FROM dc_dm_blocks WHERE (owner_id=(($1->>7)::text) AND target_id=(($1->>8)::text)) OR (owner_id=(($1->>9)::text) AND target_id=(($1->>10)::text)))
        AND NOT EXISTS(SELECT 1 FROM dc_dm_settings WHERE user_id IN ((($1->>11)::text),(($1->>12)::text)) AND policy<>'requests')
        AND NOT EXISTS(SELECT 1 FROM dc_dm_requests WHERE pair_id=(($1->>13)::text) AND sender_id=(($1->>14)::text) AND status='rejected' AND updated_at>(($1->>15)::bigint))
        AND (SELECT COUNT(*) FROM dc_dm_requests WHERE sender_id=(($1->>16)::text) AND created_at>=(($1->>17)::bigint))<10
        AND (SELECT COUNT(*) FROM dc_dm_requests WHERE sender_id=(($1->>18)::text) AND status='pending')<30
        AND (SELECT COUNT(*) FROM dc_dm_requests WHERE recipient_id=(($1->>19)::text) AND status='pending')<100
      ON CONFLICT DO NOTHING RETURNING id$dc_command$),
('c6b6345bd8b2f9522b26d147e7cd16ab6dadba178d1e0134fa41de5cc0a19d52', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.id<(($1->>4)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('c6e0b477a28162d34fa4d4f89c7db9bd1aef77deb07ebee2a7a69d44d13a8346', 3, false, false, $dc_command$INSERT INTO social_chat_members (chat_id,user_id,joined_at)
      SELECT id,(($1->>0)::text),(($1->>1)::bigint) FROM social_chats WHERE id=(($1->>2)::text) ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('c722648065cfac97051940e95638d20e47f6b18ba5cc8c4192820031c6a85462', 5, true, false, $dc_command$UPDATE dc_team_members SET status=(($1->>0)::text),revision=revision+1
    WHERE reference=(($1->>1)::text) AND account_id<>(($1->>2)::text) AND revision=(($1->>3)::integer) AND status<>(($1->>4)::text) RETURNING status$dc_command$),
('c8cde85066b7016f488cad6b8155e5736512907fdf4189894cc084e27520a400', 2, false, false, $dc_command$UPDATE dc_campus_saved SET saved=FALSE WHERE user_id=(($1->>0)::text) AND dish_id=(($1->>1)::text)$dc_command$),
('c91ee7f6ab96521f2e703c1e02fe7e847055ac049aee0cdb55490c4876819380', 27, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text),(($1->>25)::text),(($1->>26)::text))$dc_command$),
('ca4e20ee9c21451be95a188313207ae787712364a80c405612b6e5ca3ad33872', 2, false, false, $dc_command$UPDATE dc_square_entries SET status=(($1->>0)::text) WHERE id=(($1->>1)::bigint) AND status IN ('pending','approved')$dc_command$),
('ca60a99cd20123e08af492b3fbc4216d686a3f8855bf75d55d2c72a354999015', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('ca62a520d3d1fc869083b1e3d1346ca99a2aeb73a88d0999d0f628244843108b', 17, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text))$dc_command$),
('cba4f658b303a18bdf1d1a649d2c7210a0e2ca5a3332a01436437333d258b103', 1, true, true, $dc_command$SELECT c.id,c.kind,
  CASE WHEN c.kind='direct' THEN COALESCE((SELECT p.name FROM social_chat_members m
    JOIN social_profiles p ON p.id=m.user_id WHERE m.chat_id=c.id AND m.user_id!=mine.user_id LIMIT 1),'私聊')
    ELSE c.name END AS name,
  contacts.peer_id AS "peerId",contacts.blocked AS blocked,
  CASE WHEN c.kind='group' THEN TRUE ELSE contacts.can_send END AS "canSend",
  (SELECT COUNT(*) FROM social_messages m WHERE m.chat_id=c.id AND m.author_id<>mine.user_id
    AND m.id>COALESCE(receipt.last_message_id,0)) AS unread,
  c.owner_id AS "ownerId",c.updated_at AS "updatedAt",
  COALESCE((SELECT message.text FROM social_messages message WHERE message.chat_id=c.id ORDER BY message.id DESC LIMIT 1),'') AS "lastText",
  COALESCE((SELECT message.id FROM social_messages message WHERE message.chat_id=c.id AND message.author_id!=mine.user_id ORDER BY message.id DESC LIMIT 1),0) AS "lastIncomingMessageId",
  (SELECT COUNT(*) FROM social_chat_members m WHERE m.chat_id=c.id) AS "memberCount"
  FROM social_chat_members mine JOIN social_chats c ON c.id=mine.chat_id
  LEFT JOIN dc_dm_contacts contacts ON contacts.chat_id=c.id AND contacts.user_id=mine.user_id
  LEFT JOIN dc_dm_reads receipt ON receipt.chat_id=c.id AND receipt.user_id=mine.user_id WHERE mine.user_id=(($1->>0)::text) AND c.kind='direct' ORDER BY c.updated_at DESC,c.id DESC$dc_command$),
('cccca3ad9dad4ed4a6598200cb90be169896f025f239b905dee8e90ce6b6ccb6', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.id<(($1->>5)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('cd18550f0a70b0bbf555d45f49ca829cbc6ec6a62b0ff5ad18371636cdde6683', 1, true, true, $dc_command$SELECT policy FROM dc_dm_settings WHERE user_id=(($1->>0)::text)$dc_command$),
('cd52a23399099d89823910cf97e5fdb3b86ed856c959dc5d146cf2e8a93df3f5', 4, false, false, $dc_command$INSERT INTO dc_campus_saved(user_id,dish_id,saved,updated_at) VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::boolean),(($1->>3)::bigint))
    ON CONFLICT(user_id,dish_id) DO UPDATE SET saved=excluded.saved,updated_at=excluded.updated_at
    WHERE dc_campus_saved.saved != excluded.saved$dc_command$),
('cdabe70756d40844c44f53fb271a9be3c121e314053b6420215b33e0508f50a5', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('cfab2b5d2cf5bbf9a92d2f57c8675df6cfead9331f0e46c3bf0e0bbfb4c667ad', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.campus=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d01c1178645139836df9ca96c6ad20cf14d6c3b06790aa4b5aaca0eee297cae9', 18, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text))$dc_command$),
('d08275ae0ded00b634a52b491473dc1b650ad3b4e31d527f928d932851252e20', 2, true, true, $dc_command$SELECT account_id FROM dc_sessions WHERE token_hash=(($1->>0)::text) AND expires_at>(($1->>1)::bigint)$dc_command$),
('d09e6a0fccfb3163fda7f7644429ba3f349a2ac7984ec8073d082cc8d9bf6e87', 2, true, true, $dc_command$SELECT c.id,c.kind,
  CASE WHEN c.kind='direct' THEN COALESCE((SELECT p.name FROM social_chat_members m
    JOIN social_profiles p ON p.id=m.user_id WHERE m.chat_id=c.id AND m.user_id!=mine.user_id LIMIT 1),'私聊')
    ELSE c.name END AS name,
  contacts.peer_id AS "peerId",contacts.blocked AS blocked,
  CASE WHEN c.kind='group' THEN TRUE ELSE contacts.can_send END AS "canSend",
  (SELECT COUNT(*) FROM social_messages m WHERE m.chat_id=c.id AND m.author_id<>mine.user_id
    AND m.id>COALESCE(receipt.last_message_id,0)) AS unread,
  c.owner_id AS "ownerId",c.updated_at AS "updatedAt",
  COALESCE((SELECT message.text FROM social_messages message WHERE message.chat_id=c.id ORDER BY message.id DESC LIMIT 1),'') AS "lastText",
  COALESCE((SELECT message.id FROM social_messages message WHERE message.chat_id=c.id AND message.author_id!=mine.user_id ORDER BY message.id DESC LIMIT 1),0) AS "lastIncomingMessageId",
  (SELECT COUNT(*) FROM social_chat_members m WHERE m.chat_id=c.id) AS "memberCount"
  FROM social_chat_members mine JOIN social_chats c ON c.id=mine.chat_id
  LEFT JOIN dc_dm_contacts contacts ON contacts.chat_id=c.id AND contacts.user_id=mine.user_id
  LEFT JOIN dc_dm_reads receipt ON receipt.chat_id=c.id AND receipt.user_id=mine.user_id WHERE mine.user_id=(($1->>0)::text) AND c.id=(($1->>1)::text)$dc_command$),
('d0ce463c7b75cf0c7c261f3e76ac0a985c215c83ed58999bcc495c0b0a8a6ac3', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d1196770dcf86d7d61fc895437918da1225d2da46d5d7ce88b4d7b674aaf6887', 1, true, true, $dc_command$SELECT status FROM dc_team_members WHERE account_id=(($1->>0)::text)$dc_command$),
('d12d5951abc602ee76d6ac6a8f0fb4d67358237080f1e5fb68008b420e9a6bfb', 2, false, false, $dc_command$UPDATE social_messages SET text='[消息因违规已移除]' WHERE id=(($1->>0)::bigint)
      AND EXISTS(SELECT 1 FROM dc_dm_reports WHERE message_id=(($1->>1)::bigint) AND status='pending')$dc_command$),
('d231682ff944d5b5d2a64300fe2a2f2a70be212404c7ea44a90d60c34fb0aa0e', 2, true, true, $dc_command$SELECT c.id,c.text,c.author_id AS "authorId",p.name AS "authorName",c.created_at AS "createdAt"
      FROM social_comments c JOIN social_profiles p ON p.id=c.author_id
      WHERE c.post_id=(($1->>0)::bigint) AND c.id>(($1->>1)::bigint) ORDER BY c.id LIMIT 51$dc_command$),
('d378e46f1798679a848a8a3255b66ec58935a4cbcbe810f2d634377ef6b18a36', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) AND e.id<(($1->>2)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d3e11680662f25269542c6495bfcf61817157765c1dba2d65c407b943b548c1e', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d40d23fa4c9730e6dbec768ac9ab5f369399ca7b67726482e6ef921ddd706edf', 3, false, false, $dc_command$INSERT INTO dc_dm_blocks(owner_id,target_id,created_at) VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::bigint))
        ON CONFLICT(owner_id,target_id) DO NOTHING$dc_command$),
('d47ecb898e7403fea8acb862c890d80f1adf1e1ee691385df49b7219e62fb9d8', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d64eeb526cff80f2fc1323ad407799a28446ba40605eb09913258bde6f32e085', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.campus=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d68b05ca047508e86f263d15fafb3f4d3c7d581c67bc6a73f50f73cf73242dab', 24, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text))$dc_command$),
('d6e055dd3dcb131a637ef2380b29b3b9121db026006fe01b468857adfc58622e', 7, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text))$dc_command$),
('d70338cf04e056a1c24da0b472955cd51642a59b2680c1bc5e746723b4c51284', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('d76862961ccb8fd972014a8636450b91b3e656238e79737bfcf82473589ca82f', 34, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text)),((($1->>8)::text)),((($1->>9)::text)),((($1->>10)::text)),((($1->>11)::text)),((($1->>12)::text)),((($1->>13)::text)),((($1->>14)::text)),((($1->>15)::text)),((($1->>16)::text)),((($1->>17)::text)),((($1->>18)::text)),((($1->>19)::text)),((($1->>20)::text)),((($1->>21)::text)),((($1->>22)::text)),((($1->>23)::text)),((($1->>24)::text)),((($1->>25)::text)),((($1->>26)::text)),((($1->>27)::text)),((($1->>28)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>29)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>30)::text),user_id,(($1->>31)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>32)::text))<=(($1->>33)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('d7b5b141b1d1c22d89d8670119511e8b525308fc11aa7c3d68ee18ae7dfee7d2', 25, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text),(($1->>24)::text))$dc_command$),
('d7d308273c69d26fb0a10b699a6d048ef4a70a5b0efe56ac11bbc0ecde255598', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.campus=(($1->>5)::text) AND e.id<(($1->>6)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('da148cd4137493964e58ac25bbdd23d21f7906a9602529d69d0455fe7ee6cb56', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('da2117ccc3f841289e1c99e92264e17ae3297ec6e135d176b6721dbe1e4febdb', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) ORDER BY e.id DESC LIMIT 21$dc_command$),
('db0f4874814e60cc8b841f18f77e29d90f259ae5d68091249ddb16225ca5e096', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('db400675c4858c32c5d0abe6140716883d5db8a85749edd6cac41fabbe67c812', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.offer_id=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('db525058f31437204b2ae85039dce164d25161e136f5ca940dc9c0d17d16ee22', 7, true, false, $dc_command$UPDATE dc_dm_requests SET status=(($1->>0)::text),updated_at=(($1->>1)::bigint) WHERE id=(($1->>2)::text) AND status='pending'
      AND ((sender_id=(($1->>3)::text) AND (($1->>4)::text)='cancel') OR (recipient_id=(($1->>5)::text) AND (($1->>6)::text)='reject')) RETURNING id$dc_command$),
('dc08aa1b18d47ab89ca444b2045622462bd51904324749f6706ff9abdfcd5df3', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.campus=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('dcd1618e7dd5d3b24f53fcee13302373bbd0761e75e474987ef42d4123884b95', 0, true, true, $dc_command$SELECT COUNT(*) AS total,COALESCE(SUM(CASE WHEN outcome='empty' THEN 1 ELSE 0 END),0) AS empty_count,
      COALESCE(SUM(CASE WHEN outcome='error' THEN 1 ELSE 0 END),0) AS errors,COALESCE(SUM(CASE WHEN mode='fallback' THEN 1 ELSE 0 END),0) AS fallback,
      COALESCE(SUM(CASE WHEN EXISTS(SELECT 1 FROM dc_search_feedback f WHERE f.search_id=s.id) THEN 1 ELSE 0 END),0) AS answered
      FROM dc_search_records s$dc_command$),
('dcd5f5110f541fca1d9d08607c5fc10224492a12a0251a3230d38ab2b7484e1c', 0, true, true, $dc_command$SELECT m.id,m.text,p.name,r.reason FROM dc_dm_reports r
      JOIN social_messages m ON m.id=r.message_id JOIN social_profiles p ON p.id=m.author_id
      WHERE r.status='pending' ORDER BY r.created_at LIMIT 40$dc_command$),
('dd863e8e7a3b2dc15fa43f8ea18652063ee9d8924dda5dce42d203d9e1dca7ce', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('df67d60e56c2a82a52000cc642681ee2455453af684967326797586fce6f0036', 8, false, false, $dc_command$INSERT INTO social_chats (id,kind,name,owner_id,created_at,updated_at)
    SELECT (($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::bigint),(($1->>5)::bigint) WHERE (SELECT COUNT(*) FROM social_chats WHERE owner_id=(($1->>6)::text) AND created_at>=(($1->>7)::bigint))<20
    ON CONFLICT(id) DO NOTHING$dc_command$),
('dfd07d8f188a63b8bda8dfe04e934a0137fde4128b998b80595f9a0d16bb2530', 1, false, false, $dc_command$DELETE FROM dc_sessions WHERE expires_at<=(($1->>0)::bigint)$dc_command$),
('e09d910b500103cf88207ef183c3cc2acc509830e7ae3b0623e1c46cc966cb98', 1, true, true, $dc_command$SELECT
    (SELECT COUNT(*) FROM dc_square_entries WHERE author_id=p.id AND parent_id IS NULL AND status='approved') AS posts,
    (SELECT COUNT(*) FROM dc_square_entries e JOIN dc_square_entries parent ON parent.id=e.parent_id
      WHERE e.author_id=p.id AND e.status='approved' AND parent.status='approved') AS comments,
    (SELECT COUNT(*) FROM dc_square_entries e JOIN dc_square_marks m ON m.entry_id=e.id
      WHERE e.author_id=p.id AND e.status='approved' AND m.kind='like') AS likes,
    (SELECT COUNT(*) FROM dc_square_marks m JOIN dc_square_entries e ON e.id=m.entry_id
      WHERE m.user_id=p.id AND m.kind='save' AND e.status='approved') AS saves,
    (SELECT COUNT(*) FROM dc_dm_contacts c WHERE c.user_id=p.id) AS chats,
    (SELECT COUNT(*) FROM dc_dm_requests r WHERE r.recipient_id=p.id AND r.status='pending') AS requests,
    (SELECT COUNT(*) FROM dc_dm_contacts c JOIN social_messages m ON m.chat_id=c.chat_id
      LEFT JOIN dc_dm_reads r ON r.chat_id=c.chat_id AND r.user_id=c.user_id
      WHERE c.user_id=p.id AND m.author_id<>c.user_id AND m.id>COALESCE(r.last_message_id,0)) AS unread
    FROM social_profiles p WHERE p.id=(($1->>0)::text)$dc_command$),
('e0cbd56c2cf20f41e1c67bab04b3897aae6625ceccd6633e1922303f6872ba22', 1, false, false, $dc_command$DELETE FROM dc_sessions WHERE token_hash=(($1->>0)::text)$dc_command$),
('e138e844ee20899019bb4b0b7f218916bb0b8c444e7b0fb2193dd04402883f96', 2, true, true, $dc_command$SELECT CAST((created_at + 28800000) / 86400000 AS BIGINT) AS daynum,
    COUNT(*) AS total, SUM(CASE WHEN kind='food' THEN 1 ELSE 0 END) AS food
    FROM dc_ai_turns WHERE created_at>=(($1->>0)::bigint) AND created_at<(($1->>1)::bigint) GROUP BY 1 ORDER BY 1 DESC$dc_command$),
('e14152a33af564db59b11ddbc266aef82bdfade065b063a695c6ac542f3e1c49', 8, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>3)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>4)::text),user_id,(($1->>5)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>6)::text))<=(($1->>7)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('e1eb8924b34baa6d1121555f498f2f0bf964158209dd0c24d2d6cda01e764709', 7, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.campus=(($1->>5)::text) AND e.offer_id=(($1->>6)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('e27e99bad25588b283d308bf3ba4ef4006dae758625df82d04b99c42aabb0c57', 11, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>6)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>7)::text),user_id,(($1->>8)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>9)::text))<=(($1->>10)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('e2c6bb9964f8c83d82f0edc73978bec6f7570b536448167c724b4ba0ad03c49b', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text)) AND e.topic=(($1->>4)::text) AND e.offer_id=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('e30c709a9120b44e934ee28262ba016e311c0804e2b3fcec83a7c74eefd67c10', 0, true, true, $dc_command$SELECT id,dish_name,place,kind,message,created_at FROM dc_campus_feedback
      WHERE status='pending' ORDER BY id ASC LIMIT 35$dc_command$),
('e472f0c03512a806bab84ce62ee2d83c5352d7217485f6ac54de9e4c76adfebd', 6, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>1)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>2)::text),user_id,(($1->>3)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>4)::text))<=(($1->>5)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('e490c1547ad59b611301f7089b38b934de7519f194d373a0edac01ba8dcf50f2', 1, true, true, $dc_command$SELECT account_id,salt,password_hash FROM dc_password_accounts WHERE username=(($1->>0)::text)$dc_command$),
('e50572b25ce24f560c751dbc5fe2e55198006a09159d9db516265637996650b4', 7, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>2)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>3)::text),user_id,(($1->>4)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>5)::text))<=(($1->>6)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('e5c163805507f87c15b00d307ede6d09e9dac43f923a0ac85e87e1639d3a75e7', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('e795af90ae1f3477211e0e1fde1d7852433fcfbb20a9a7975a6650e79b5a6ee1', 1, true, true, $dc_command$SELECT p.id,p.name FROM social_chat_members m JOIN social_profiles p ON p.id=m.user_id
    WHERE m.chat_id=(($1->>0)::text) ORDER BY m.joined_at,p.name_key$dc_command$),
('e79af86e4d201ab5d67dbe5f57fc006967b5ed09cf145a0d138d71980104f96e', 6, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.campus=(($1->>5)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('e7cd5fdbbedd203c9b161e93f46f4d4200224519b474a9c9b4ae787904e238d7', 4, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text))$dc_command$),
('ea0364185907c8d9426a3ee7cc9336142cf15ec13e48a317f0444f8a05fb3990', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.campus=(($1->>1)::text) AND e.offer_id=(($1->>2)::text) AND e.id<(($1->>3)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('ea3e808507f750ec58c19c40035b3c7d87356b285ecddc88945d759560fa9e32', 5, true, false, $dc_command$INSERT INTO dc_password_attempts(id,expires_at,attempts) VALUES((($1->>0)::text),(($1->>1)::bigint),1)
    ON CONFLICT(id) DO UPDATE SET expires_at=excluded.expires_at,
      attempts=CASE WHEN dc_password_attempts.expires_at<=(($1->>2)::bigint) THEN 1 ELSE dc_password_attempts.attempts+1 END
    WHERE dc_password_attempts.expires_at<=(($1->>3)::bigint) OR dc_password_attempts.attempts<(($1->>4)::integer) RETURNING attempts$dc_command$),
('eab1293938da6b85e6381eddd24e9da42c8c235481f7f10b3369c7e6a14f883e', 21, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text))$dc_command$),
('eb2d7904dad68a43e6f3bc55e89ecefd6a112bc3ed45b695c9135b97aeafae71', 3, true, false, $dc_command$UPDATE dc_campus_feedback SET status=(($1->>0)::text),closed_at=(($1->>1)::bigint)
    WHERE id=(($1->>2)::bigint) AND status='pending' RETURNING id$dc_command$),
('ec16331f70803c81aff3f15e6f2f78345f6af127c6785fcc41e4366bda55cb6d', 8, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text))$dc_command$),
('ec2160e320b16580fc6457e9e447307d3eae35ec5c43239e10a0ef4aa3ecc067', 19, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text))$dc_command$),
('ed1cea70536ee8c319080c56c48ba6faf3302bf40f792f58fd90a2e068e02138', 4, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.offer_id=(($1->>3)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('ed6936abeb657e84e8262dcecff625d925110c741a1653954a3bd75546e6a46c', 2, false, false, $dc_command$INSERT INTO dc_dm_settings(user_id,policy) VALUES((($1->>0)::text),(($1->>1)::text))
      ON CONFLICT(user_id) DO UPDATE SET policy=excluded.policy$dc_command$),
('eebb21c3a5ca91ff17390b2b28701d34a1a1455829bd4de1822d8ae3d831bf02', 4, true, true, $dc_command$SELECT c.id,c.kind,
  CASE WHEN c.kind='direct' THEN COALESCE((SELECT p.name FROM social_chat_members m
    JOIN social_profiles p ON p.id=m.user_id WHERE m.chat_id=c.id AND m.user_id!=mine.user_id LIMIT 1),'私聊')
    ELSE c.name END AS name,
  contacts.peer_id AS "peerId",contacts.blocked AS blocked,
  CASE WHEN c.kind='group' THEN TRUE ELSE contacts.can_send END AS "canSend",
  (SELECT COUNT(*) FROM social_messages m WHERE m.chat_id=c.id AND m.author_id<>mine.user_id
    AND m.id>COALESCE(receipt.last_message_id,0)) AS unread,
  c.owner_id AS "ownerId",c.updated_at AS "updatedAt",
  COALESCE((SELECT message.text FROM social_messages message WHERE message.chat_id=c.id ORDER BY message.id DESC LIMIT 1),'') AS "lastText",
  COALESCE((SELECT message.id FROM social_messages message WHERE message.chat_id=c.id AND message.author_id!=mine.user_id ORDER BY message.id DESC LIMIT 1),0) AS "lastIncomingMessageId",
  (SELECT COUNT(*) FROM social_chat_members m WHERE m.chat_id=c.id) AS "memberCount"
  FROM social_chat_members mine JOIN social_chats c ON c.id=mine.chat_id
  LEFT JOIN dc_dm_contacts contacts ON contacts.chat_id=c.id AND contacts.user_id=mine.user_id
  LEFT JOIN dc_dm_reads receipt ON receipt.chat_id=c.id AND receipt.user_id=mine.user_id WHERE mine.user_id=(($1->>0)::text)
    AND (c.updated_at<(($1->>1)::bigint) OR (c.updated_at=(($1->>2)::bigint) AND c.id<(($1->>3)::text))) ORDER BY c.updated_at DESC,c.id DESC LIMIT 51$dc_command$),
('ef304ee795b512fc77cb9c66dc41961d7763717c30e537d0e5dec4092eccf66b', 24, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text),(($1->>11)::text),(($1->>12)::text),(($1->>13)::text),(($1->>14)::text),(($1->>15)::text),(($1->>16)::text),(($1->>17)::text),(($1->>18)::text),(($1->>19)::text),(($1->>20)::text),(($1->>21)::text),(($1->>22)::text),(($1->>23)::text))$dc_command$),
('eff60ee7e82362d476c55aa256597e61a3c24905d6ce38bcdee9801a9a7c14df', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.offer_id=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('f02a899438cfcdf2ea427d348eb7c3b1cbc916598e3bf27700ef3ad94e76e28e', 5, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>2)::text) AND e.campus=(($1->>3)::text) AND e.offer_id=(($1->>4)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('f05cd19d5745df8e19b4893261ee507beec6c8b293913dcb0f12f742ce75b3a3', 3, false, false, $dc_command$INSERT INTO dc_square_marks(entry_id,user_id,kind) VALUES((($1->>0)::bigint),(($1->>1)::text),(($1->>2)::text)) ON CONFLICT DO NOTHING$dc_command$),
('f06869feac5df6a0f189cd30debf51c69fbb43a8593ff5fe3aa18d1b873e5f70', 4, false, false, $dc_command$INSERT INTO dc_team_members(account_id,reference,display_name,status,requested_at)
    VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),'pending',(($1->>3)::bigint)) ON CONFLICT(account_id) DO NOTHING$dc_command$),
('f1ac552e1385e631b1f7e4d0a89286b72d51427f5f65a8599d5ad01ef86f3162', 2, true, true, $dc_command$SELECT 1 FROM dc_search_records WHERE id=(($1->>0)::text) AND session_hash=(($1->>1)::text)$dc_command$),
('f20506d9b71289518ddb4450ba7fa19a2ad561a2eb971a2a7e74dc6dfa26019c', 3, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id IS NULL AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND EXISTS (SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AND e.topic=(($1->>1)::text) AND e.campus=(($1->>2)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('f3e0bf8a56edcf626c0840e20ff51910d479ab09c99aa2517acd133c426095d5', 1, true, true, $dc_command$SELECT m.id,m.text,m.author_id AS "authorId",p.name AS "authorName",m.created_at AS "createdAt"
      FROM social_messages m JOIN social_profiles p ON p.id=m.author_id WHERE m.chat_id=(($1->>0)::text)
      ORDER BY m.id DESC LIMIT 51$dc_command$),
('f4f8dc54a3dff371a21cfbe06c39eb7e2efd218af7b69ee3e86c36ebfcc82adf', 6, false, false, $dc_command$INSERT INTO dc_android_oauth_tickets
      (ticket_hash, origin, challenge, account_id, next, expires_at) VALUES ((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::bigint))$dc_command$),
('f77d692b7e0af9539f477238244af76cce8a58be74197c21ea1998192def7ad8', 8, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.parent_id=(($1->>1)::bigint) AND e.status='approved' AND (e.parent_id IS NULL OR EXISTS
  (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic NOT IN ((($1->>2)::text),(($1->>3)::text),(($1->>4)::text)) AND e.topic=(($1->>5)::text) AND e.offer_id=(($1->>6)::text) AND e.id<(($1->>7)::bigint) ORDER BY e.id DESC LIMIT 21$dc_command$),
('f80f4bb0dea63eae396f6c3164c63414b6a9f359829bf7062014435e59727397', 4, true, true, $dc_command$SELECT
    (SELECT tags FROM dc_campus_preferences WHERE user_id=(($1->>0)::text)) AS tags,
    (SELECT personalized FROM dc_campus_preferences WHERE user_id=(($1->>1)::text)) AS personalized,
    EXISTS(SELECT 1 FROM dc_campus_saved WHERE user_id=(($1->>2)::text)) AS has_saved,
    (SELECT COALESCE(json_agg(dish_id),'[]'::json)::text FROM (
      SELECT dish_id FROM dc_campus_saved WHERE user_id=(($1->>3)::text) AND saved=TRUE ORDER BY updated_at DESC,dish_id
    ) saved_items) AS saved$dc_command$),
('f8411aeb9fbf270cf9bd317d22f68e66b74a7f3d03fb4b7d6a3d5ad3741086e9', 13, false, false, $dc_command$WITH incoming(user_id) AS (VALUES ((($1->>0)::text)),((($1->>1)::text)),((($1->>2)::text)),((($1->>3)::text)),((($1->>4)::text)),((($1->>5)::text)),((($1->>6)::text)),((($1->>7)::text))), missing(user_id) AS (
      SELECT user_id FROM incoming WHERE NOT EXISTS (
        SELECT 1 FROM social_chat_members old WHERE old.chat_id=(($1->>8)::text) AND old.user_id=incoming.user_id))
    INSERT INTO social_chat_members (chat_id,user_id,joined_at)
    SELECT (($1->>9)::text),user_id,(($1->>10)::bigint) FROM missing WHERE (SELECT COUNT(*) FROM missing) +
      (SELECT COUNT(*) FROM social_chat_members WHERE chat_id=(($1->>11)::text))<=(($1->>12)::bigint)
    ON CONFLICT(chat_id,user_id) DO NOTHING$dc_command$),
('f8b1189838a412e0a2e81da03ff5ea5761eafc813d7ceb37f89426dd3f5c45f5', 9, false, false, $dc_command$INSERT INTO dc_search_records(id,session_hash,parent_id,created_at,mode,outcome,snapshot)
    SELECT (($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::bigint),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text) WHERE (SELECT COUNT(*) FROM dc_search_records WHERE session_hash=(($1->>7)::text) AND created_at>=(($1->>8)::bigint))<240
    ON CONFLICT(id) DO NOTHING$dc_command$),
('fb876cb057ae2d8f911c06d43c9fb53736ceed8ba1984196d077b1705957cf80', 2, false, false, $dc_command$UPDATE dc_dm_reports SET status=(($1->>0)::text) WHERE message_id=(($1->>1)::bigint) AND status='pending'$dc_command$),
('fb9adf21526c0176da04d4c8cbc38c8259450593df2be3b1f01d887255db38fa', 2, true, true, $dc_command$SELECT e.id,e.parent_id AS "parentId",e.topic,e.body AS text,e.created_at AS "createdAt",e.status,p.name AS "authorName",
  e.campus,e.offer_id AS "offerId",e.author_id=(($1->>0)::text) AS mine,
  CASE WHEN substr(p.auth_id,1,6)<>'guest:' THEN p.id END AS "authorId",
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='save') AS saved,
  EXISTS(SELECT 1 FROM dc_square_marks m WHERE m.entry_id=e.id AND m.user_id=(($1->>0)::text) AND m.kind='like') AS liked,
  (SELECT COUNT(*) FROM dc_square_marks m WHERE m.entry_id=e.id AND m.kind='like') AS likes,
  (SELECT COUNT(*) FROM dc_square_entries c WHERE c.parent_id=e.id AND c.status='approved') AS comments
  FROM dc_square_entries e JOIN social_profiles p ON p.id=e.author_id WHERE e.author_id=(($1->>0)::text) AND e.deleted_at IS NULL AND (e.parent_id IS NULL OR EXISTS (SELECT 1 FROM dc_square_entries parent WHERE parent.id=e.parent_id AND parent.status='approved')) AND e.topic=(($1->>1)::text) ORDER BY e.id DESC LIMIT 21$dc_command$),
('fcc95e0786eb513d3499b9701b1348f0eb8819c2c60ee664c2f39db8167422ee', 3, true, true, $dc_command$SELECT COUNT(*) AS total FROM dc_dm_contacts
    WHERE user_id=(($1->>0)::text) AND can_send AND peer_id IN ((($1->>1)::text),(($1->>2)::text))$dc_command$),
('fe0202fea5cb8d414e5ecb10cf7cd8bda39643dc8632863dfa32a6d0c49ccd89', 5, false, false, $dc_command$INSERT INTO social_profiles(auth_id,id,name,name_key,created_at) VALUES((($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::bigint))$dc_command$),
('fe53ccedd2f79077a1e2594f0afe1567c65813af0474df2da2cb8463ed013a4d', 8, true, false, $dc_command$INSERT INTO dc_dm_reports(message_id,reporter_id,reason,created_at)
    SELECT id,(($1->>0)::text),(($1->>1)::text),(($1->>2)::bigint) FROM social_messages WHERE chat_id=(($1->>3)::text) AND id=(($1->>4)::bigint) AND author_id<>(($1->>5)::text)
      AND (SELECT COUNT(*) FROM dc_dm_reports WHERE reporter_id=(($1->>6)::text) AND created_at>=(($1->>7)::bigint))<20
    ON CONFLICT(message_id,reporter_id) DO NOTHING RETURNING message_id$dc_command$),
('fe8b5de6a9fdd43fb815e9c24ab31b9e7d2424d2098691fe1db6744f81f116b0', 11, true, true, $dc_command$SELECT COUNT(*) AS total FROM social_profiles WHERE ((CASE WHEN substr(auth_id,1,6)='oauth:' THEN 1 ELSE 0 END)=(($1->>0)::integer) AND substr(auth_id,1,6)<>'guest:')
    AND id IN ((($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::text),(($1->>5)::text),(($1->>6)::text),(($1->>7)::text),(($1->>8)::text),(($1->>9)::text),(($1->>10)::text))$dc_command$)
ON CONFLICT(id) DO UPDATE SET arg_count=excluded.arg_count,returns_rows=excluded.returns_rows,is_read=excluded.is_read,command=excluded.command;
NOTIFY pgrst, 'reload schema';
COMMIT;
