-- #42: all the waiting titles in a new order at once, and which ones come from one person.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(20);

-- Lina created room A; Noah, Phil and another Noah are members. Omar created room B. Zoe is in
-- no room. Ann signed in anonymously, and is a member of room A on purpose.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-0000000000a1', 'r-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-0000000000a2', 'r-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-0000000000a3', 'r-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-0000000000a4', 'r-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-0000000000a5', 'r-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-0000000000a6', NULL, '{"display_name":"Ann"}'),
  ('00000000-0000-4000-8000-0000000000a7', 'r-noah2@example.test', '{"display_name":"Noah"}');

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-0000000000a6')::text END, true);
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_person::text, ''), true);
  PERFORM set_config('role', CASE WHEN p_person IS NULL THEN 'anon' ELSE 'authenticated' END, true);
  IF p_sql ~* '^\s*(select|table)\y' THEN
    EXECUTE 'SELECT COALESCE(jsonb_agg(to_jsonb(q)), ''[]'') FROM (' || p_sql || ') q' INTO v_rows;
  ELSE
    EXECUTE p_sql;
    v_rows := '"done"';
  END IF;
  PERFORM set_config('role', 'none', true);
  RETURN v_rows;
EXCEPTION WHEN OTHERS THEN
  GET STACKED DIAGNOSTICS v_code = RETURNED_SQLSTATE, v_message = MESSAGE_TEXT,
    v_detail = PG_EXCEPTION_DETAIL, v_hint = PG_EXCEPTION_HINT;
  RETURN jsonb_build_object('code', v_code, 'message', v_message, 'detail', v_detail, 'hint', v_hint);
END;
$$;
-- One person's call, by the last two digits of their ID.
CREATE FUNCTION pg_temp.as_(p_who text, p_sql text, VARIADIC p_args text[] DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.run_as(('00000000-0000-4000-8000-0000000000' || p_who)::uuid, format(p_sql, VARIADIC p_args))
$$;
CREATE FUNCTION pg_temp.err(p_code text, p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', p_code, 'message', p_message, 'detail', '', 'hint', '')
$$;
CREATE FUNCTION pg_temp.work(p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT '10000000-0000-4000-8000-0000000000a' || p_n
$$;
CREATE FUNCTION pg_temp.entry(p_room text, p_n integer) RETURNS text LANGUAGE sql AS $$
  SELECT id::text FROM public.playlist_entries
  WHERE room_id = p_room::uuid AND work_id = pg_temp.work(p_n)::uuid AND ended_at IS NULL
$$;
CREATE FUNCTION pg_temp.propose(p_who text, p_room text, p_n integer) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN r -> 0 ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.propose_title(%L, %L)', p_room, pg_temp.work(p_n)) r
$$;
-- The waiting titles, in the order one person sees.
CREATE FUNCTION pg_temp.list(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(right(e ->> 'work_id', 1), ' ' ORDER BY n)
  FROM jsonb_array_elements(pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist(%L)', p_room)) WITH ORDINALITY t(e, n)
$$;
-- Everything in the playlist of a room except the positions, as the creator sees it
-- and as it is stored.
CREATE FUNCTION pg_temp.content(p_room text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_array(
    (SELECT jsonb_agg(e ORDER BY e ->> 'entry_id') FROM jsonb_array_elements(pg_temp.as_('a1', 'SELECT * FROM public.list_playlist(%L)', p_room)) e),
    (SELECT jsonb_agg(to_jsonb(e) - 'position' ORDER BY e.id) FROM public.playlist_entries e WHERE e.room_id = p_room::uuid))
$$;
-- The groups, in the order given: "title:group".
CREATE FUNCTION pg_temp.groups(p_who text, p_room text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) <> 'array' THEN r ->> 'message' ELSE (
    SELECT COALESCE(string_agg(right(e.work_id::text, 1) || ':' || (g ->> 'group_number'), ' ' ORDER BY n), 'empty')
    FROM jsonb_array_elements(r) WITH ORDINALITY t(g, n) JOIN public.playlist_entries e ON e.id = (g ->> 'entry_id')::uuid) END
  FROM pg_temp.as_(p_who, 'SELECT * FROM public.list_playlist_groups(%L)', p_room) r
$$;
-- Title numbers to entries of a room, as an array; 0 is a null, x an unknown one.
CREATE FUNCTION pg_temp.entries(p_room text, p_titles text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN p_titles IS NOT NULL THEN ARRAY(
    SELECT CASE c WHEN '0' THEN NULL WHEN 'x' THEN '99999999-0000-4000-8000-000000000000' ELSE pg_temp.entry(p_room, c::integer) END
    FROM regexp_split_to_table(p_titles, '') WITH ORDINALITY s(c, n) WHERE c <> '' ORDER BY n)::text END
$$;
-- The raw call: two arrays as text.
CREATE FUNCTION pg_temp.send(p_who text, p_room text, p_base text, p_order text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN jsonb_typeof(r) = 'array' THEN '"done"' ELSE r END
  FROM pg_temp.as_(p_who, 'SELECT public.reorder_playlist(%L, %L, %L)', p_room, p_base, p_order) r
$$;
-- A whole order in room A by title numbers, then the list; or the refusal.
CREATE FUNCTION pg_temp.order_(p_who text, p_room text, p_base text, p_order text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE WHEN r = '"done"' THEN COALESCE(replace(pg_temp.list('a1', p_room), ' ', ''), 'empty') ELSE r ->> 'message' END
  FROM pg_temp.send(p_who, p_room, pg_temp.entries(p_room, p_base), pg_temp.entries(p_room, p_order)) r
$$;

INSERT INTO public.works (id, kind, title) SELECT pg_temp.work(n)::uuid, 'film', 'Film ' || n FROM generate_series(1, 9) n;
INSERT INTO public.episodes (work_id, kind, ordinal) SELECT pg_temp.work(n)::uuid, 'film', 1 FROM generate_series(1, 9) n;
SELECT pg_temp.as_('a1', $q$ SELECT * FROM public.create_room('a', 'Room A') $q$) -> 0 ->> 'id' AS ra \gset
SELECT pg_temp.as_('a5', $q$ SELECT * FROM public.create_room('b', 'Room B') $q$) -> 0 ->> 'id' AS rb \gset
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES
  (:'ra', '00000000-0000-4000-8000-0000000000a2', 'Noah'),
  (:'ra', '00000000-0000-4000-8000-0000000000a3', 'Phil'),
  (:'ra', '00000000-0000-4000-8000-0000000000a6', 'Ann'),
  (:'ra', '00000000-0000-4000-8000-0000000000a7', 'Noah');

SELECT is(
  ARRAY[pg_temp.groups('a1', :'ra'), pg_temp.order_('a2', :'ra', '', ''), pg_temp.order_('a2', :'ra', NULL, NULL)],
  ARRAY['empty', 'empty', 'invalid_playlist_order'], 'an empty list: no group, and an empty order is accepted; no list at all is not'
);

-- Film 9 is in progress. Then five titles of Noah, two of Phil, one of Lina.
SELECT pg_temp.propose('a1', :'ra', 9) ->> 'entry_id' AS e9 \gset
SELECT pg_temp.as_('a1', 'SELECT * FROM public.start_title(%L, %L)', :'ra', :'e9') AS s9 \gset
SELECT count(pg_temp.propose(CASE WHEN n < 6 THEN 'a2' WHEN n < 8 THEN 'a3' ELSE 'a1' END, :'ra', n)) AS proposed FROM generate_series(1, 8) n \gset
SELECT pg_temp.propose('a5', :'rb', 1) ->> 'entry_id' AS eb \gset
SELECT pg_temp.content(:'ra') AS before, pg_temp.as_('a1', 'SELECT * FROM public.get_current_title(%L)', :'ra') AS current \gset

-- ---------------------------------------------------------------------------
-- 1. A new order
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[pg_temp.groups('a3', :'ra'), pg_temp.order_('a3', :'ra', '12345678', '16827345'), pg_temp.groups('a3', :'ra'), pg_temp.groups('a1', :'ra')],
  ARRAY['1:1 2:1 3:1 4:1 5:1 6:2 7:2 8:3', '16827345', '1:1 6:2 8:3 2:1 7:2 3:1 4:1 5:1', '1:1 6:2 8:3 2:1 7:2 3:1 4:1 5:1'],
  'stocks of 5, 2 and 1, one each in turn: by a member, the same for everyone'
);
SELECT is(
  ARRAY[pg_temp.order_('a3', :'ra', '12345678', '16827345'), pg_temp.order_('a1', :'ra', '12345678', '87654321'), pg_temp.order_('a1', :'ra', '16827345', '16827345')],
  ARRAY['16827345', 'playlist_changed', '16827345'],
  'sent again: accepted, nothing changes. Another order on the old list: refused'
);
SELECT is(
  ARRAY[pg_temp.order_('a2', :'ra', '16827345', '86127345'), pg_temp.groups('a2', :'ra')],
  ARRAY['86127345', '8:1 6:2 1:3 2:3 7:2 3:3 4:3 5:3'],
  'the groups are numbered as they are met, and belong to nobody'
);
SELECT is(
  ARRAY[pg_temp.content(:'ra'), pg_temp.as_('a1', 'SELECT * FROM public.get_current_title(%L)', :'ra')], ARRAY[:'before', :'current']::jsonb[],
  'only positions change: the title in progress, the authors, names and dates are the same'
);

-- ---------------------------------------------------------------------------
-- 2. Refusals
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT array_agg(DISTINCT pg_temp.send('a2', :'ra', b, o)) FROM (VALUES
    (NULL, pg_temp.entries(:'ra', '86127345')), (pg_temp.entries(:'ra', '86127345'), NULL),
    (pg_temp.entries(:'ra', '86127345'), pg_temp.entries(:'ra', '8612734')), (pg_temp.entries(:'ra', '8612734'), pg_temp.entries(:'ra', '86127345')),
    (pg_temp.entries(:'ra', '86127345'), pg_temp.entries(:'ra', '86127344')), (pg_temp.entries(:'ra', '86127345'), pg_temp.entries(:'ra', '861273455')),
    (pg_temp.entries(:'ra', '86127345'), pg_temp.entries(:'ra', '86127340')), (pg_temp.entries(:'ra', '86127340'), pg_temp.entries(:'ra', '86127340')),
    (pg_temp.entries(:'ra', '86127344'), pg_temp.entries(:'ra', '44372168')), (pg_temp.entries(:'ra', '86127345'), pg_temp.entries(:'ra', '8612734x')),
    (pg_temp.entries(:'ra', '86127345'), replace(pg_temp.entries(:'ra', '8612734x'), '99999999-0000-4000-8000-000000000000', :'eb')),
    (pg_temp.entries(:'ra', '86127345'), pg_temp.entries(:'ra', '861273459')), (pg_temp.entries(:'ra', '86127345'), '{}')) v(b, o)),
  ARRAY[pg_temp.err('22023', 'invalid_playlist_order')],
  'no list, a null, a title repeated, missing or added, in progress, of another room or unknown: one answer'
);
SELECT is(
  (SELECT array_agg(DISTINCT pg_temp.send('a2', :'ra', b, o)) FROM (VALUES
    (pg_temp.entries(:'ra', '8612734x'), pg_temp.entries(:'ra', 'x8612734')), (pg_temp.entries(:'ra', '861273459'), pg_temp.entries(:'ra', '986127345')),
    (ARRAY[:'eb']::text, ARRAY[:'eb']::text), ('{}', '{}'), (pg_temp.entries(:'ra', '8612734'), pg_temp.entries(:'ra', '4372168')),
    (replace(pg_temp.entries(:'ra', '8612734x'), '99999999-0000-4000-8000-000000000000', :'eb'), replace(pg_temp.entries(:'ra', 'x8612734'), '99999999-0000-4000-8000-000000000000', :'eb'))) v(b, o)),
  ARRAY[pg_temp.err('23514', 'playlist_changed')],
  'the same in both lists, but not the list of this room: unknown or of another room, one answer'
);
SELECT is(ARRAY[replace(pg_temp.list('a1', :'ra'), ' ', ''), pg_temp.list('a5', :'rb')], ARRAY['86127345', '1'], 'after all this nothing moved, in either room');
SELECT is(
  ARRAY[pg_temp.as_('a2', 'SELECT public.reorder_playlist(%L, %L)', :'ra', '{}') ->> 'code', pg_temp.send('a2', :'ra', '{a}', '{a}') ->> 'code'], ARRAY['42883', '22P02'],
  'both lists have to be sent, and hold identifiers'
);

CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'midway'; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.fail() TO PUBLIC;
CREATE TRIGGER fail_trg AFTER UPDATE ON public.playlist_entries FOR EACH ROW WHEN (NEW.position = 5) EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  ARRAY[pg_temp.order_('a2', :'ra', '86127345', '12345678'), replace(pg_temp.list('a1', :'ra'), ' ', '')], ARRAY['midway', '86127345'],
  'a failure midway leaves the order as it was'
);
DROP TRIGGER fail_trg ON public.playlist_entries;

-- What may happen between the preview and the call.
SELECT pg_temp.entry(:'ra', 5) AS e5, pg_temp.entry(:'ra', 8) AS e8 \gset
SELECT pg_temp.as_('a2', 'SELECT public.withdraw_title(%L, %L)', :'ra', :'e5') AS out5 \gset
SELECT is(
  ARRAY[pg_temp.order_('a2', :'ra', '8612734', '4372168'), pg_temp.propose('a7', :'ra', 5) ->> 'position', pg_temp.order_('a2', :'ra', '4372168', '1234678'), pg_temp.order_('a2', :'ra', '43721685', '12345678')],
  ARRAY['4372168', '8', 'playlist_changed', '12345678'],
  'a title taken out leaves a gap that closes; one more title since the list was read refuses the order'
);
-- Film 9 goes back to the front, starts again, then ends.
SELECT pg_temp.as_('a1', 'SELECT public.stop_title(%L, %L, true)', :'ra', :'e9') AS stopped \gset
SELECT pg_temp.order_('a2', :'ra', '12345678', '87654321') AS after_stop, pg_temp.order_('a2', :'ra', '912345678', '912345678') AS front \gset
SELECT pg_temp.as_('a1', 'SELECT * FROM public.start_title(%L, %L)', :'ra', :'e9') AS started \gset
SELECT pg_temp.order_('a2', :'ra', '912345678', '123456789') AS after_start \gset
UPDATE public.playlist_entries SET ended_at = clock_timestamp(), outcome = 'finished' WHERE id = :'e9';
SELECT to_jsonb(e) AS over_ FROM public.playlist_entries e WHERE e.id = :'e9' \gset
SELECT is(
  ARRAY[:'after_stop', :'front', :'after_start', pg_temp.order_('a2', :'ra', '12345678', '21345678'), pg_temp.order_('a2', :'ra', '21345678', '12345678'),
    (SELECT (to_jsonb(e) = :'over_'::jsonb)::text FROM public.playlist_entries e WHERE e.id = :'e9')],
  ARRAY['playlist_changed', '912345678', 'playlist_changed', '21345678', '12345678', 'true'],
  'a title back in the list, or started, refuses the order; one that is over does not, and keeps its row'
);
SELECT is((SELECT string_agg(position::text, ' ' ORDER BY position) FROM public.playlist_entries WHERE room_id = :'ra'), '1 2 3 4 5 6 7 8', 'the positions follow one another from 1');

-- ---------------------------------------------------------------------------
-- 3. Who proposed: groups, never an identifier
-- ---------------------------------------------------------------------------

SELECT is(pg_temp.groups('a1', :'ra'), '1:1 2:1 3:1 4:1 5:2 6:3 7:3 8:4', 'two people called Noah are two groups');
SELECT is(
  (SELECT array_agg(DISTINCT k ORDER BY k) FROM jsonb_array_elements(pg_temp.as_('a1', 'SELECT * FROM public.list_playlist_groups(%L)', :'ra')) g, jsonb_object_keys(g) k),
  ARRAY['entry_id', 'group_number'], 'a title and a number, nothing about a person'
);
-- The first Noah leaves. Phil leaves, comes back, changes his name and proposes again. The other Noah and Phil
-- are then erased as #67 does it: the same name for both, and the entries stay.
UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'removed'
  WHERE room_id = :'ra' AND member_id IN ('00000000-0000-4000-8000-0000000000a2', '00000000-0000-4000-8000-0000000000a3');
SELECT pg_temp.groups('a1', :'ra') AS left_ \gset
INSERT INTO public.memberships (room_id, member_id, display_name_snapshot) VALUES (:'ra', '00000000-0000-4000-8000-0000000000a3', 'Phil');
SELECT pg_temp.as_('a1', 'SELECT public.withdraw_title(%L, %L)', :'ra', :'e8') AS out8 \gset
SELECT pg_temp.as_('a3', 'SELECT * FROM public.set_my_display_name(%L)', 'Philou') AS renamed \gset
SELECT pg_temp.propose('a3', :'ra', 8) AS again8 \gset
SELECT pg_temp.groups('a1', :'ra') AS back \gset
UPDATE public.playlist_entries SET proposer_display_name_snapshot = 'Someone'
  WHERE proposer_id IN ('00000000-0000-4000-8000-0000000000a3', '00000000-0000-4000-8000-0000000000a7');
SELECT is(
  ARRAY[:'left_', :'back', pg_temp.groups('a1', :'ra')],
  ARRAY['1:1 2:1 3:1 4:1 5:2 6:3 7:3 8:4', '1:1 2:1 3:1 4:1 5:2 6:3 7:3 8:3', '1:1 2:1 3:1 4:1 5:2 6:3 7:3 8:3'],
  'someone who left keeps their group, someone back under another name has one, and two people erased are not mixed'
);

-- ---------------------------------------------------------------------------
-- 4. People and archive
-- ---------------------------------------------------------------------------

-- Each is refused before the order is looked at: the one sent is the order of the list.
SELECT is(
  (SELECT array_agg(DISTINCT a) FROM unnest(ARRAY['a2', 'a4', 'a5']) w, unnest(ARRAY[:'ra', gen_random_uuid()::text, NULL]) r, unnest(ARRAY[pg_temp.entries(:'ra', '12345678'), '{}', NULL]) o,
    unnest(ARRAY[pg_temp.send(w, r, o, o), pg_temp.as_(w, 'SELECT * FROM public.list_playlist_groups(%L)', r)]) a),
  ARRAY[pg_temp.err('42501', 'room_unavailable')],
  'someone removed, someone outside, the creator of another room and an unknown room: one answer, for both'
);
SELECT is(
  ARRAY[pg_temp.order_('a6', :'ra', '12345678', '12345678'), pg_temp.groups('a6', :'ra'), pg_temp.run_as(NULL, 'SELECT public.reorder_playlist(NULL, NULL, NULL)') ->> 'code', pg_temp.run_as(NULL, 'SELECT * FROM public.list_playlist_groups(NULL)') ->> 'code'],
  ARRAY['not_authenticated', 'not_authenticated', '42501', '42501'],
  'an anonymous sign-in and nobody are refused'
);
SELECT pg_temp.groups('a3', :'ra') AS groups_ \gset
UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  ARRAY[pg_temp.order_('a1', :'ra', '12345678', '87654321'), pg_temp.order_('a3', :'ra', '12345678', '12345678'), pg_temp.order_('a3', :'ra', NULL, NULL), pg_temp.groups('a3', :'ra')],
  ARRAY['room_archived', 'room_archived', 'room_archived', :'groups_'],
  'an archive refuses even the order it has, and its groups are still read'
);
SELECT lives_ok('SET CONSTRAINTS ALL IMMEDIATE', 'the positions are all different');

SELECT * FROM finish();
ROLLBACK;
