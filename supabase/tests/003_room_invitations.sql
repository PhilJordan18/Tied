-- #16: create a room, and create, list and revoke its link.
-- Synthetic records only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(51);

-- Lina creates room A, with Noah as a member and Phil removed. Omar creates room
-- B. Zoe is in no room. Ann signed in anonymously. The last person has no name.
INSERT INTO auth.users (id, email, raw_user_meta_data)
VALUES
  ('00000000-0000-4000-8000-000000000041', 'i-lina@example.test', '{"display_name":"Lina"}'),
  ('00000000-0000-4000-8000-000000000042', 'i-noah@example.test', '{"display_name":"Noah"}'),
  ('00000000-0000-4000-8000-000000000043', 'i-phil@example.test', '{"display_name":"Phil"}'),
  ('00000000-0000-4000-8000-000000000044', 'i-zoe@example.test', '{"display_name":"Zoe"}'),
  ('00000000-0000-4000-8000-000000000045', 'i-omar@example.test', '{"display_name":"Omar"}'),
  ('00000000-0000-4000-8000-000000000046', NULL, '{"display_name":"Ann"}'),
  ('00000000-0000-4000-8000-000000000047', 'i-noname@example.test', '{}');

-- Runs one statement as a person, or without a session when the ID is NULL.
-- Returns the rows, or the whole error as the API would give it.
CREATE FUNCTION pg_temp.run_as(p_person uuid, p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_rows jsonb;
  v_code text; v_message text; v_detail text; v_hint text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN p_person IS NULL THEN '' ELSE
    jsonb_build_object('sub', p_person, 'role', 'authenticated', 'is_anonymous', p_person = '00000000-0000-4000-8000-000000000046')::text END, true);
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
CREATE FUNCTION pg_temp.refusal(p_message text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('code', '42501', 'message', p_message, 'detail', '', 'hint', '')
$$;


-- ---------------------------------------------------------------------------
-- 1. create_room
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k1', '  Room   A ') $q$) -> 0 AS room_a \gset
SELECT pg_temp.run_as('00000000-0000-4000-8000-000000000045', $q$ SELECT * FROM public.create_room('k1', 'Room B') $q$) -> 0 AS room_b \gset
SELECT :'room_a'::jsonb ->> 'id' AS ra, :'room_b'::jsonb ->> 'id' AS rb \gset
SELECT is(
  :'room_a'::jsonb ->> 'name',
  'Room A',
  'the room is returned with its name as stored'
);
SELECT results_eq(
  format($$ SELECT r.creator_id, m.member_id, m.role, m.display_name_snapshot, m.invitation_id, m.ended_at
    FROM public.rooms r JOIN public.memberships m ON m.room_id = r.id WHERE r.id = %L $$, :'ra'),
  $$ VALUES ('00000000-0000-4000-8000-000000000041'::uuid, '00000000-0000-4000-8000-000000000041'::uuid, 'creator', 'Lina', NULL::uuid, NULL::timestamptz) $$,
  'the creator is the person of the session, and the only member, without a link'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k1', 'Room A') $q$),
  jsonb_build_array(:'room_a'::jsonb),
  'the same key and name return the same room'
);
UPDATE public.rooms SET name = 'Renamed' WHERE id = :'ra';
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k1', 'Room A') $q$) -> 0 ->> 'id',
  :'ra',
  'also once the room has been renamed'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k1', 'Another') $q$),
  '{"code": "23505", "message": "request_key_conflict", "detail": "", "hint": ""}'::jsonb,
  'the same key with another name is refused'
);
SELECT is(
  (SELECT count(*)::integer FROM public.rooms WHERE creator_id = '00000000-0000-4000-8000-000000000041'),
  1,
  'no second room was created'
);
SELECT isnt(:'ra'::text, :'rb'::text, 'the same key from two people gives two rooms');
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k2', E'\n ') $q$),
  '{"code": "22023", "message": "room_name_invalid", "detail": "", "hint": ""}'::jsonb,
  'a blank name is refused'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k2', repeat('a', 121)) $q$),
  '{"code": "22023", "message": "room_name_invalid", "detail": "", "hint": ""}'::jsonb,
  'a name over 120 characters is refused'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k2', NULL) $q$),
  '{"code": "22023", "message": "room_name_invalid", "detail": "", "hint": ""}'::jsonb,
  'no name is refused'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room(' ', 'Room') $q$),
  '{"code": "22023", "message": "request_key_required", "detail": "", "hint": ""}'::jsonb,
  'a blank key is refused'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room(NULL, 'Room') $q$),
  '{"code": "22023", "message": "request_key_required", "detail": "", "hint": ""}'::jsonb,
  'no key is refused'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room(repeat('k', 201), 'Room') $q$),
  '{"code": "22023", "message": "request_key_too_long", "detail": "", "hint": ""}'::jsonb,
  'a key over 200 characters is refused before the index'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000047', $q$ SELECT * FROM public.create_room('k', 'Room') $q$),
  '{"code": "22023", "message": "display_name_required", "detail": "", "hint": ""}'::jsonb,
  'without a display name, the refusal has its own code'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000046', $q$ SELECT * FROM public.create_room('k', 'Room') $q$),
  pg_temp.refusal('not_authenticated'),
  'an anonymous sign-in cannot create a room'
);
SELECT is(
  pg_temp.run_as(NULL, $q$ SELECT * FROM public.create_room('k', 'Room') $q$) ->> 'message',
  'permission denied for function create_room',
  'nor can someone without a session'
);

-- The admission fails: no room is left.
CREATE FUNCTION pg_temp.fail() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'forced'; END; $$;
CREATE TRIGGER forced BEFORE INSERT ON public.memberships FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000044', $q$ SELECT * FROM public.create_room('k', 'Room') $q$) ->> 'message',
  'forced',
  'a failure of the admission fails the whole creation'
);
DROP TRIGGER forced ON public.memberships;
SELECT is(
  (SELECT count(*)::integer FROM public.rooms WHERE creator_id = '00000000-0000-4000-8000-000000000044'),
  0,
  'and leaves no room'
);

INSERT INTO public.memberships (room_id, member_id, display_name_snapshot, started_at, ended_at, end_reason)
VALUES
  (:'ra', '00000000-0000-4000-8000-000000000042', 'Noah', '2026-12-20T18:00:00Z', NULL, NULL),
  (:'ra', '00000000-0000-4000-8000-000000000043', 'Phil', '2026-12-20T18:00:00Z', '2026-12-20T19:00:00Z', 'removed');

-- ---------------------------------------------------------------------------
-- 2. The link
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', :'ra')) -> 0 AS l1 \gset
SELECT :'l1'::jsonb ->> 'id' AS l1_id, :'l1'::jsonb ->> 'token' AS l1_token \gset
SELECT matches(:'l1_token'::text, '^[A-Za-z0-9_-]{43}$', 'the token is 32 bytes in base64url');
SELECT is(
  (SELECT token_hash FROM public.invitations WHERE id = :'l1_id'),
  encode(sha256(convert_to(:'l1_token', 'UTF8')), 'hex'),
  'what is stored is the digest of the token returned'
);
SELECT is(
  (SELECT count(*)::integer FROM public.invitations i WHERE to_jsonb(i)::text LIKE '%' || :'l1_token' || '%'),
  0,
  'the token itself is stored nowhere'
);
SELECT results_eq(
  format($$ SELECT issuer_id, expires_at - created_at, created_at BETWEEN now() AND clock_timestamp()
    FROM public.invitations WHERE id = %L $$, :'l1_id'),
  $$ VALUES ('00000000-0000-4000-8000-000000000041'::uuid, interval '7 days', true) $$,
  'issuer and dates are set by the server; the link lasts 7 days'
);
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['live'],
  'the creator sees a live link'
);
SELECT is(
  (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra')) -> 0) k),
  ARRAY['created_at', 'expires_at', 'id', 'state'],
  'the list holds neither token nor digest'
);

-- The next link cannot be created: the first one stays alive.
CREATE TRIGGER forced BEFORE INSERT ON public.invitations FOR EACH ROW EXECUTE FUNCTION pg_temp.fail();
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', :'ra')) ->> 'message',
  'forced',
  'a failed creation is an error'
);
DROP TRIGGER forced ON public.invitations;
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['live'],
  'and leaves the first link alive'
);

SELECT pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', :'ra')) -> 0 AS l2 \gset
SELECT :'l2'::jsonb ->> 'id' AS l2_id, :'l2'::jsonb ->> 'token' AS l2_token \gset
SELECT isnt(:'l1_token'::text, :'l2_token'::text, 'two links have different tokens');
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['live', 'revoked'],
  'a second link ends the first'
);

SELECT pg_temp.run_as('00000000-0000-4000-8000-000000000045', format('SELECT * FROM public.create_invitation(%L)', :'rb')) -> 0 ->> 'id' AS lb_id \gset

-- ---------------------------------------------------------------------------
-- 3. Who may, and one answer for everything else
-- ---------------------------------------------------------------------------

SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000044', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000044', format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000044', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id'))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'non-member: create, list and revoke are refused'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000042', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000042', format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000042', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id'))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'member who is not the creator: create, list and revoke are refused'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000043', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000043', format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000043', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id'))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'removed member: create, list and revoke are refused'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000045', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000045', format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000045', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id'))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'creator of another room: create, list and revoke are refused'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', '99999999-0000-4000-8000-000000000000')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', '99999999-0000-4000-8000-000000000000')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.revoke_invitation(%L)', '99999999-0000-4000-8000-000000000000'))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'an unknown room or link gets exactly that answer'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', NULL::text)),
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', NULL::text)),
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.revoke_invitation(%L)', NULL::text))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'so does a missing one'
);
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000046', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000046', format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000046', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id'))
  ],
  array_fill(pg_temp.refusal('not_authenticated'), ARRAY[3]),
  'an anonymous sign-in is refused'
);
SELECT is(
  (SELECT count(*)::integer FROM unnest(ARRAY[
    pg_temp.run_as(NULL, format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as(NULL, format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as(NULL, format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id'))
  ]) a WHERE a ->> 'message' LIKE 'permission denied for function %'),
  3,
  'so is a call without a session'
);
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['live', 'revoked'],
  'none of these calls changed the links'
);
SELECT is(
  ARRAY[pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT id FROM public.invitations $q$) ->> 'message', pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT token_hash FROM public.invitations $q$) ->> 'message'],
  array_fill('permission denied for table invitations'::text, ARRAY[2]),
  'nobody reads the table directly, the creator included'
);

-- ---------------------------------------------------------------------------
-- 4. Revoking, expiry, archived room
-- ---------------------------------------------------------------------------

UPDATE public.memberships SET invitation_id = :'l2_id' WHERE room_id = :'ra' AND ended_at IS NULL AND role = 'member';
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id')) -> 0 ->> 'state',
  'revoked',
  'the creator revokes the link'
);
SELECT revoked_at AS first_date FROM public.invitations WHERE id = :'l2_id' \gset
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.revoke_invitation(%L)', :'l2_id')) -> 0 ->> 'state',
  'revoked',
  'revoking twice answers the same'
);
SELECT is(
  (SELECT revoked_at FROM public.invitations WHERE id = :'l2_id'),
  :'first_date'::timestamptz,
  'and keeps the first date'
);
SELECT is(
  (SELECT count(*)::integer FROM public.memberships WHERE room_id = :'ra' AND ended_at IS NULL),
  2,
  'nobody leaves the room with the link'
);

INSERT INTO public.invitations (room_id, issuer_id, token_hash, created_at, expires_at)
VALUES (:'ra', '00000000-0000-4000-8000-000000000041', repeat('e', 64), now() + interval '1 second' - interval '8 days', now() - interval '1 day');
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['revoked', 'revoked', 'expired'],
  'a link past its date is expired'
);

SELECT pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', :'ra')) -> 0 ->> 'id' AS l4_id \gset
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['live', 'revoked', 'revoked', 'expired'],
  'an expired link can be replaced, and still reads as expired'
);
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000045', format('SELECT * FROM public.list_invitations(%L)', :'rb'))) r),
  ARRAY['live'],
  'the link of room B is still live after the creations and the revocation in room A'
);
SELECT is(
  public.invitation_state(now() + interval '1 second', now() + interval '2 seconds'),
  'expired',
  'a revoked link never reads as live, even when it expires during the call'
);

UPDATE public.rooms SET archived_at = now() WHERE id = :'ra';
SELECT is(
  (SELECT array_agg(r ->> 'state') FROM jsonb_array_elements(pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra'))) r),
  ARRAY['live', 'revoked', 'revoked', 'expired'],
  'in an archived room the creator still lists the links'
);
SELECT is(
  ARRAY[pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', :'ra')), pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.revoke_invitation(%L)', :'l4_id'))],
  array_fill('{"code": "23514", "message": "room_archived", "detail": "", "hint": ""}'::jsonb, ARRAY[2]),
  'but can neither create nor revoke one'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000042', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
  pg_temp.refusal('room_unavailable'),
  'a member is not told that the room is archived'
);

UPDATE public.memberships SET ended_at = clock_timestamp(), end_reason = 'succession' WHERE room_id = :'ra' AND role = 'creator';
SELECT is(
  ARRAY[
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.create_invitation(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.list_invitations(%L)', :'ra')),
    pg_temp.run_as('00000000-0000-4000-8000-000000000041', format('SELECT * FROM public.revoke_invitation(%L)', :'l4_id'))
  ],
  array_fill(pg_temp.refusal('room_unavailable'), ARRAY[3]),
  'someone who created the room and left it is refused like anyone else'
);
SELECT is(
  pg_temp.run_as('00000000-0000-4000-8000-000000000041', $q$ SELECT * FROM public.create_room('k1', 'Room A') $q$),
  pg_temp.refusal('room_unavailable'),
  'and does not read it again by resending the creation'
);

SELECT * FROM finish();

ROLLBACK;
