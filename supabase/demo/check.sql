-- #74: what seed.sql must leave, read as each person through the app's own functions.
-- Changes nothing. IDs and dates differ from one run to the next; nothing else may.

BEGIN;

CREATE FUNCTION pg_temp.become(p_who text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_build_object(
    'sub', (SELECT u.id FROM auth.users u WHERE u.email = p_who || '@example.test'), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
END;
$$;

-- '1 2 3' for a list of episodes, '-' for none.
CREATE FUNCTION pg_temp.numbers(p_ids uuid[]) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(e.ordinal::text, ' ' ORDER BY e.ordinal), '-') FROM public.episodes e WHERE e.id = ANY (p_ids)
$$;
GRANT EXECUTE ON FUNCTION pg_temp.numbers(uuid[]) TO authenticated;

-- Everything one person sees, one line per fact.
CREATE FUNCTION pg_temp.seen(p_who text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE
  v_seen text;
BEGIN
  PERFORM pg_temp.become(p_who);
  SELECT string_agg(line, E'\n' ORDER BY room, n, line) INTO v_seen
  FROM (
    SELECT '' AS room, 0 AS n, 'name: ' || p.display_name AS line FROM public.profiles p
    UNION ALL
    SELECT '', 1, format('alone: %s, %s episodes', w.title, (SELECT count(*) FROM public.viewing_episode_coverage c WHERE c.viewing_id = v.id))
    FROM public.viewings v JOIN public.works w ON w.id = v.work_id WHERE v.kind = 'solo'
    UNION ALL
    SELECT '', 2, 'waits for: ' || q.room_name FROM public.my_join_requests() q
    UNION ALL
    SELECT r.name, 2, r.name || ': ' || (SELECT string_agg(m.display_name || ' ' || m.role, ', ' ORDER BY m.display_name) FROM public.list_room_members(r.id) m)
    FROM public.rooms r
    UNION ALL
    -- Only the creator may ask who waits.
    SELECT r.name, 3, 'asks to join: ' || CASE WHEN m.role = 'creator' THEN (SELECT string_agg(q.display_name, ', ') FROM public.list_join_requests(r.id) q) END
    FROM public.rooms r, public.list_room_members(r.id) m WHERE m.member_id = auth.uid()
    UNION ALL
    SELECT r.name, 4, format('in progress: %s, by %s, resumes at %s, %s', w.title, c.proposer_display_name, c.resume_ordinal, c.state)
    FROM public.rooms r, public.get_current_title(r.id) c JOIN public.works w ON w.id = c.work_id
    UNION ALL
    SELECT r.name, 5, 'waiting: ' || (SELECT string_agg(w.title || ' by ' || l.proposer_display_name || ' ' || l.state, ', ' ORDER BY l.n)
      FROM public.list_playlist(r.id) WITH ORDINALITY l(entry_id, work_id, proposer_display_name, created_at, proposed_by_me, can_withdraw, can_stop, state, n)
      JOIN public.works w ON w.id = l.work_id)
    FROM public.rooms r
    UNION ALL
    SELECT r.name, 6, format('%s: %s / to catch up: %s', g.display_name, pg_temp.numbers(g.covered_episode_ids), pg_temp.numbers(g.outstanding_episode_ids))
    FROM public.rooms r, public.get_current_title(r.id) c, public.get_cycle_progress(c.cycle_id) g
    UNION ALL
    SELECT r.name, 6 + h.n::integer, format('evening: %s %s, with %s, %s', w.title, array_to_string(h.episode_ordinals, ' '),
      COALESCE(NULLIF(array_to_string(h.other_attendee_names, ' '), ''), 'nobody else'), CASE WHEN h.attended THEN 'there' ELSE 'not there' END)
    FROM public.rooms r, public.list_room_sessions(r.id, NULL) WITH ORDINALITY
      h(session_id, work_id, cycle_id, cycle_number, confirmed_at, episode_ordinals, attended, other_attendee_names,
        revision, corrected_by_name, corrected_at, attendee_membership_ids, can_correct, former_attendee_names,
        previous_episode_ordinals, previous_attended, previous_other_attendee_names, n)
      JOIN public.works w ON w.id = h.work_id
  ) facts WHERE line IS NOT NULL;
  RESET ROLE;
  RETURN v_seen;
END;
$$;

DO $$
DECLARE
  v_corbeaux CONSTANT text := '
Les Corbeaux: Lina creator, Noah member, Phil member%s
in progress: Haikyu!!, by Lina, resumes at 6, watching
waiting: I Want to Eat Your Pancreas by Noah ready
Lina: 1 2 3 4 5 / to catch up: -
Noah: 1 2 3 4 5 / to catch up: -
Phil: 1 2 3 4 5 / to catch up: -
evening: Haikyu!! 1 2 3 4 5, with ';
  v_deux CONSTANT text := ', there
Nous deux: Lina member, Phil creator
in progress: 86 EIGHTY-SIX, by Phil, resumes at 4, watching
waiting: I Want to Eat Your Pancreas by Lina ready, Haikyu!! The Dumpster Battle by Phil ready
Lina: 1 2 / to catch up: 3
Phil: 1 2 3 / to catch up: -
evening: 86 EIGHTY-SIX 3, with ';
  v_expected jsonb := jsonb_build_object(
    'lina', 'name: Lina' || format(v_corbeaux, E'\nasks to join: Sami') || 'Noah Phil' || v_deux || 'Phil, not there
evening: 86 EIGHTY-SIX 1 2, with Phil, there',
    'noah', 'name: Noah' || format(v_corbeaux, '') || 'Lina Phil, there',
    'phil', 'name: Phil
alone: Haikyu!!, 85 episodes' || format(v_corbeaux, '') || 'Lina Noah' || v_deux || 'nobody else, there
evening: 86 EIGHTY-SIX 1 2, with Lina, there',
    'sami', 'name: Sami
waits for: Les Corbeaux',
    'zoe', 'name: Zoé');
  v_who text;
  v_text text;
BEGIN
  FOR v_who, v_text IN SELECT * FROM jsonb_each_text(v_expected) LOOP
    IF pg_temp.seen(v_who) IS DISTINCT FROM v_text THEN
      RAISE EXCEPTION E'demo data, as %: expected\n%\n\nfound\n%', v_who, v_text, pg_temp.seen(v_who);
    END IF;
  END LOOP;

  v_text := (SELECT format('%s accounts, %s rooms, %s titles, %s sessions, %s viewings, %s open requests',
    (SELECT count(*) FROM auth.users WHERE email LIKE '%@example.test'), (SELECT count(*) FROM public.rooms), (SELECT count(*) FROM public.works),
    (SELECT count(*) FROM public.watch_sessions), (SELECT count(*) FROM public.viewings),
    (SELECT count(*) FROM public.join_requests WHERE closed_at IS NULL)));
  IF v_text <> '5 accounts, 2 rooms, 4 titles, 3 sessions, 6 viewings, 1 open requests' THEN
    RAISE EXCEPTION 'demo data: found %', v_text;
  END IF;

  -- The whole series Phil watched alone hides nothing in the room: if Lina and Noah
  -- watch 6-9 without him (S2 of #1), he has 6-9 to catch up. Undone with the rest.
  PERFORM pg_temp.become('lina');
  PERFORM public.confirm_watch_session(r.id, c.work_id, c.cycle_id, 'demo-check',
    ARRAY(SELECT e.id FROM public.episodes e WHERE e.work_id = c.work_id AND e.ordinal BETWEEN 6 AND 9),
    ARRAY(SELECT m.membership_id FROM public.list_room_members(r.id) m WHERE m.display_name <> 'Phil'), c.resume_ordinal)
  FROM public.rooms r, public.get_current_title(r.id) c WHERE r.name = 'Les Corbeaux';
  RESET ROLE;
  IF pg_temp.seen('phil') NOT LIKE '%resumes at 10,%Phil: 1 2 3 4 5 / to catch up: 6 7 8 9%' THEN
    RAISE EXCEPTION E'demo data: 6-9 watched without Phil, found\n%', pg_temp.seen('phil');
  END IF;
  RAISE NOTICE 'Demo data as described: %.', v_text;
END;
$$;

ROLLBACK;
