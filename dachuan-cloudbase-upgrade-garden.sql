-- Verify in disposable PostgreSQL before production. Existing 004 RPC environment required.
BEGIN;
SELECT pg_advisory_xact_lock(479215,1);
DO $dc_migration$
DECLARE applied text;
BEGIN
 SELECT sha256 INTO applied FROM dachuan_private.dc_pg_migrations WHERE name='005_garden.sql';
 IF applied IS NULL THEN
   EXECUTE $dc_ddl$CREATE TABLE dachuan_private.dc_garden(
 user_id TEXT NOT NULL,
 id TEXT NOT NULL,
 dish_id TEXT NOT NULL,
 note TEXT NOT NULL CHECK(length(note)<=300),
 shared BOOLEAN NOT NULL DEFAULT FALSE,
 created_at BIGINT NOT NULL,
 PRIMARY KEY(user_id,id)
);
CREATE INDEX dc_garden_public ON dachuan_private.dc_garden(created_at DESC) WHERE shared=TRUE;
$dc_ddl$;
   INSERT INTO dachuan_private.dc_pg_migrations(name,sha256) VALUES('005_garden.sql','aa7103e078e92cc4a3643bb5afacb42d355d63d3cade31c3f673a085d1eeb65f');
 ELSIF applied <> 'aa7103e078e92cc4a3643bb5afacb42d355d63d3cade31c3f673a085d1eeb65f' THEN RAISE EXCEPTION 'Garden migration checksum mismatch';
 END IF;
END
$dc_migration$;
INSERT INTO dachuan_private.dc_rpc_operations(id,arg_count,returns_rows,is_read,command) VALUES
('72e80182593a09da74619908bb928d8105b436c34366abfd90df6c0d0e4bd42d',0,true,true,$dc_command$SELECT dish_id,created_at FROM dc_garden WHERE shared=TRUE ORDER BY created_at DESC LIMIT 60$dc_command$),
('69fc95c6b4187e94f67477e1d5dbbfa36c755090dd2a020b7552688e17431880',1,true,true,$dc_command$SELECT id,dish_id,note,shared,created_at FROM dc_garden WHERE user_id=(($1->>0)::text) ORDER BY created_at DESC LIMIT 100$dc_command$),
('c2690ec55ac315ea9dc739632558d6a3e888142f43f2e10666d33eec3716a53c',2,false,false,$dc_command$DELETE FROM dc_garden WHERE user_id=(($1->>0)::text) AND id=(($1->>1)::text)$dc_command$),
('0d76038f13fef0cd98f3bed784b4e0756a741d96de60eba2f5f97ebf528caef1',9,true,false,$dc_command$INSERT INTO dc_garden(user_id,id,dish_id,note,shared,created_at) SELECT (($1->>0)::text),(($1->>1)::text),(($1->>2)::text),(($1->>3)::text),(($1->>4)::boolean),(($1->>5)::bigint) WHERE (SELECT COUNT(*) FROM dc_garden WHERE user_id=(($1->>6)::text)) < 100 OR EXISTS(SELECT 1 FROM dc_garden WHERE user_id=(($1->>7)::text) AND id=(($1->>8)::text)) ON CONFLICT(user_id,id) DO UPDATE SET dish_id=excluded.dish_id,note=excluded.note,shared=excluded.shared RETURNING id$dc_command$),
('ba544fa596415da47e6c769e8d03707fc4a8c7ba5bc0e4ce6490f5cca898b686',0,true,true,$dc_command$SELECT 1 AS ok FROM dc_pg_migrations WHERE name='005_garden.sql'$dc_command$)
ON CONFLICT(id) DO UPDATE SET arg_count=excluded.arg_count,returns_rows=excluded.returns_rows,is_read=excluded.is_read,command=excluded.command;
NOTIFY pgrst,'reload schema';
COMMIT;
