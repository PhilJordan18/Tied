-- #32: import titles from TMDB, refresh them, and drop them after 6 months.
-- Placeholder TMDB IDs only; runs inside a rolled-back transaction.

BEGIN;

SELECT plan(76);

-- A payload as the `catalog` function sends it. Blocks: 'season[/part]:first-last'.
CREATE FUNCTION pg_temp.series(p_id text, p_blocks text, p_work jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  WITH block AS (
    SELECT m[1]::integer AS season, m[2]::integer AS part, m[3]::integer AS first, COALESCE(m[4], m[3])::integer AS last
    FROM regexp_matches(p_blocks, '(\d+)(?:/(\d+))?:(\d+)(?:-(\d+))?', 'g') m
  )
  SELECT jsonb_build_object(
    'provider', 'tmdb', 'external_kind', 'tv', 'external_id', p_id, 'fetched_at', now(),
    'work', jsonb_build_object('kind', 'series', 'title', 'Example ' || p_id, 'title_fr', 'Exemple ' || p_id, 'original_title', NULL,
      'first_date', '2021-04-11', 'poster_path', '/placeholder.jpg', 'airing', false) || p_work,
    'segments', COALESCE((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('season_number', season, 'part_number', part,
      'external_id', CASE WHEN COALESCE(part, 1) = 1 THEN p_id || '-s' || season END))) FROM block), '[]'),
    'episodes', COALESCE((SELECT jsonb_agg(jsonb_build_object('external_id', p_id || '-e' || season || '-' || n,
      'kind', CASE WHEN season = 0 THEN 'special' ELSE 'regular' END, 'season_number', season, 'part_number', part,
      'episode_number', n, 'air_date', date '2021-01-01' + season * 50 + n, 'runtime_minutes', 24))
      FROM block, generate_series(first, last) n), '[]'))
$$;
CREATE FUNCTION pg_temp.film(p_id text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('provider', 'tmdb', 'external_kind', 'movie', 'external_id', p_id, 'fetched_at', now(),
    'work', jsonb_build_object('kind', 'film', 'title', 'Film ' || p_id, 'title_fr', NULL, 'original_title', NULL,
      'first_date', '2018-09-01', 'poster_path', NULL, 'airing', false),
    'segments', '[]'::jsonb,
    'episodes', jsonb_build_array(jsonb_build_object('kind', 'film', 'runtime_minutes', 108, 'air_date', '2018-09-01')))
$$;
-- The same payload with one episode changed.
CREATE FUNCTION pg_temp.but(p_payload jsonb, p_season integer, p_number integer, p_change jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_set(p_payload, '{episodes}', (SELECT jsonb_agg(
    CASE WHEN (e ->> 'season_number')::integer = p_season AND (e ->> 'episode_number')::integer = p_number THEN e || p_change ELSE e END)
    FROM jsonb_array_elements(p_payload -> 'episodes') e))
$$;
-- Calls as the service role; a refusal comes back as its message.
CREATE FUNCTION pg_temp.call(p_sql text, VARIADIC p_args text[] DEFAULT '{}') RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_result jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  EXECUTE format('SELECT to_jsonb(r) FROM (SELECT %s AS r) t', format(p_sql, VARIADIC p_args)) INTO v_result;
  RESET ROLE;
  RETURN v_result;
EXCEPTION WHEN others THEN
  RETURN to_jsonb(SQLERRM);
END;
$$;
CREATE FUNCTION pg_temp.import(p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.call('public.catalog_import_work(payload => %L)', p_payload::text)
$$;
CREATE FUNCTION pg_temp.relink(p_work text, p_payload jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.call('public.catalog_relink_work(work_id => %L, payload => %L)', p_work, p_payload::text)
$$;
CREATE FUNCTION pg_temp.record(p_work text, p_reason text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT pg_temp.call('public.catalog_record_issue(work_id => %L, reason => %L, refresh_due_at => %L)', p_work, p_reason,
    (SELECT m.refresh_due_at FROM public.external_mappings m WHERE m.work_id = p_work::uuid AND m.provider = 'tmdb')::text)
$$;
-- 'season[/part]: numbers = ordinals', in order.
CREATE FUNCTION pg_temp.shape(p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(b, ', ' ORDER BY season, part) FROM (
    SELECT g.season_number AS season, g.part_number AS part, g.season_number || COALESCE('/' || g.part_number, '') || ': '
      || COALESCE(string_agg(e.episode_number || COALESCE('=' || e.ordinal, ''), ' ' ORDER BY e.episode_number, e.id), '-') AS b
    FROM public.segments g LEFT JOIN public.episodes e ON e.segment_id = g.id
    WHERE g.work_id = p_work::uuid GROUP BY g.id) t
$$;
-- Tied IDs by TMDB ID.
CREATE FUNCTION pg_temp.ids(p_work text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(m.external_id, COALESCE(m.segment_id, m.episode_id)) FROM public.external_mappings m
  WHERE m.segment_id IN (SELECT id FROM public.segments WHERE work_id = p_work::uuid)
     OR m.episode_id IN (SELECT id FROM public.episodes WHERE work_id = p_work::uuid)
$$;
-- Every row of the catalog, to compare before and after.
CREATE FUNCTION pg_temp.all_rows() RETURNS text LANGUAGE sql AS $$
  SELECT md5(concat(
    (SELECT string_agg(w::text, '|' ORDER BY id) FROM public.works w), (SELECT string_agg(g::text, '|' ORDER BY id) FROM public.segments g),
    (SELECT string_agg(e::text, '|' ORDER BY id) FROM public.episodes e), (SELECT string_agg(m::text, '|' ORDER BY id) FROM public.external_mappings m)))
$$;
-- As if everything about a work had been fetched earlier.
CREATE FUNCTION pg_temp.older(p_work text, p_by interval) RETURNS void LANGUAGE sql AS $$
  UPDATE public.external_mappings m SET fetched_at = fetched_at - p_by, refresh_due_at = refresh_due_at - p_by
  WHERE m.work_id = p_work::uuid OR m.segment_id IN (SELECT id FROM public.segments WHERE work_id = p_work::uuid)
     OR m.episode_id IN (SELECT id FROM public.episodes WHERE work_id = p_work::uuid)
$$;
-- Its issues: reason, whether open, whether detected now, days until the purge.
CREATE FUNCTION pg_temp.issues(p_work text) RETURNS text LANGUAGE sql AS $$
  SELECT COALESCE(string_agg(concat_ws(' ', i.reason, CASE WHEN i.resolved_at IS NULL THEN 'open' ELSE 'closed' END,
    CASE WHEN i.detected_at = now() THEN 'now' ELSE 'before' END,
    CASE WHEN i.purge_at = (SELECT m.fetched_at + interval '6 months' - interval '3 days' FROM public.external_mappings m WHERE m.work_id = i.work_id)
        AND i.refresh_due_at = (SELECT m.refresh_due_at FROM public.external_mappings m WHERE m.work_id = i.work_id)
      THEN 'right date' ELSE 'other date' END), ', ' ORDER BY i.resolved_at NULLS LAST, i.id), 'none')
  FROM public.catalog_refresh_issues i WHERE i.work_id = p_work::uuid
$$;
CREATE FUNCTION pg_temp.earlier_issue(p_work text) RETURNS void LANGUAGE sql AS $$
  UPDATE public.catalog_refresh_issues SET detected_at = detected_at - interval '1 day', refresh_due_at = refresh_due_at - interval '1 day' WHERE work_id = p_work::uuid
$$;

-- ---------------------------------------------------------------------------
-- 1. Import
-- ---------------------------------------------------------------------------

SELECT pg_temp.import(pg_temp.series('86', '0:1-2 1/1:1-11 1/2:12-23')) AS a \gset
SELECT :'a'::jsonb ->> 'work_id' AS w86 \gset
SELECT is(:'a'::jsonb - 'work_id', '{"created": true}', 'a new title is created');
SELECT is(
  pg_temp.shape(:'w86'),
  '0: 1 2, 1/1: 1=1 2=2 3=3 4=4 5=5 6=6 7=7 8=8 9=9 10=10 11=11, 1/2: 12=12 13=13 14=14 15=15 16=16 17=17 18=18 19=19 20=20 21=21 22=22 23=23',
  'two parts, ordinals across them, specials without one'
);
SELECT is(
  (SELECT concat_ws(' | ', kind, title, title_fr, original_title, first_date, poster_path, airing) FROM public.works WHERE id = :'w86'),
  'series | Example 86 | Exemple 86 | 2021-04-11 | /placeholder.jpg | f',
  'the title page values are stored'
);
SELECT is(
  (SELECT string_agg(DISTINCT concat_ws(' ', entity_type, external_kind, source, fetched_at = now(), refresh_due_at = now() + interval '5 months'), ', ') || ', ' || count(*)
   FROM public.external_mappings WHERE external_id LIKE '86%'),
  'episode episode tmdb_api t t, segment season tmdb_api t t, work tv tmdb_api t t, 28',
  'the work, 2 seasons and 25 episodes are dated; part 2 has no TMDB ID of its own'
);
SELECT pg_temp.import(pg_temp.film('f1')) ->> 'work_id' AS film \gset
SELECT is(
  (SELECT concat_ws(' | ', w.kind, w.title, e.kind, e.ordinal, e.air_date, e.runtime_minutes, (SELECT count(*) FROM public.external_mappings m WHERE m.episode_id = e.id))
   FROM public.works w JOIN public.episodes e ON e.work_id = w.id WHERE w.id = :'film'),
  'film | Film f1 | film | 1 | 2018-09-01 | 108 | 0',
  'a film has one unit, without a mapping of its own'
);

SELECT pg_temp.all_rows() AS before \gset
SELECT is(
  ARRAY[
    pg_temp.import(pg_temp.series('86', '1:1-2', '{"title": "Other"}')),
    pg_temp.import(pg_temp.film('f1'))
  ],
  ARRAY[jsonb_build_object('work_id', :'w86', 'created', false), jsonb_build_object('work_id', :'film', 'created', false)],
  'imported again before it is due: the same ID, whatever is sent'
);
SELECT is(pg_temp.all_rows(), :'before', 'and nothing is written');

-- ---------------------------------------------------------------------------
-- 2. When a title is due, and what a refresh keeps
-- ---------------------------------------------------------------------------

SELECT pg_temp.import(pg_temp.series('air', '1:1-3', '{"airing": true}')) ->> 'work_id' AS air \gset
SELECT pg_temp.ids(:'air') AS known \gset
SELECT pg_temp.older(:'air', '24 hours');
SELECT pg_temp.import(pg_temp.series('air', '1:1-4', '{"airing": true}'));
SELECT is(pg_temp.shape(:'air'), '1: 1=1 2=2 3=3', 'an airing title fetched 24 hours ago is not due yet');
SELECT pg_temp.older(:'air', '1 second');
SELECT is(
  pg_temp.import(pg_temp.series('air', '1:1-4 2:1', '{"airing": true, "title": "New", "title_fr": null}')),
  jsonb_build_object('work_id', :'air', 'created', false), 'after 24 hours, it is'
);
SELECT is(
  ARRAY[pg_temp.shape(:'air'), (SELECT title || COALESCE(title_fr, '') FROM public.works WHERE id = :'air')],
  ARRAY['1: 1=1 2=2 3=3 4=4, 2: 1=5', 'New'], 'it gains the aired episodes after the known ones, and its new title'
);
SELECT ok(pg_temp.ids(:'air') @> :'known', 'known seasons and episodes keep their Tied IDs');
SELECT is((SELECT count(*)::integer FROM public.external_mappings WHERE external_id LIKE 'air%' AND fetched_at = now()), 8, 'every mapping has the new date');

SELECT pg_temp.older(:'w86', '4 months');
SELECT pg_temp.import(pg_temp.series('86', '0:1-2 1/1:1-11 1/2:12-24'));
SELECT unalike(pg_temp.shape(:'w86'), '%24=24%', 'a title that is over is not due at 4 months');
SELECT pg_temp.older(:'w86', '1 month');
SELECT is((SELECT count(*)::integer FROM public.catalog_due_works(10)), 1, 'at 5 months it is listed');
SELECT pg_temp.import(pg_temp.series('86', '0:1-2 1/1:1-11 1/2:12-24'));
SELECT alike(pg_temp.shape(:'w86'), '%23=23 24=24', 'and refreshed');

-- A new TMDB ID for a known number, a dropped episode, and a reordered season 0.
SELECT pg_temp.ids(:'air') AS known \gset
SELECT pg_temp.older(:'air', '5 months');
SELECT pg_temp.import(pg_temp.but(jsonb_set(pg_temp.series('air', '1:1-4 2:1'), '{segments,0,external_id}', '"air-new"'), 1, 2, '{"external_id": "air-x"}') #- '{episodes,2}') AS r \gset
SELECT is(
  ARRAY[:'r'::jsonb - 'work_id', pg_temp.ids(:'air') -> 'air-x', pg_temp.ids(:'air') -> 'air-new', pg_temp.ids(:'air') -> 'air-e1-3', to_jsonb(pg_temp.ids(:'air') ? 'air-e1-2')],
  ARRAY['{"created": false}', :'known'::jsonb -> 'air-e1-2', :'known'::jsonb -> 'air-s1', :'known'::jsonb -> 'air-e1-3', 'false'],
  'a new TMDB ID replaces the old one on the same season and episode; a dropped episode stays'
);
SELECT pg_temp.import(pg_temp.series('sp', '0:1-2 1:1')) ->> 'work_id' AS sp \gset
SELECT pg_temp.ids(:'sp') AS known \gset
SELECT pg_temp.older(:'sp', '5 months');
SELECT pg_temp.import(pg_temp.but(pg_temp.but(pg_temp.series('sp', '0:1-3 1:1'), 0, 2, '{"external_id": "sp-new"}'), 0, 3, '{"external_id": "sp-e0-2"}'));
SELECT is(pg_temp.shape(:'sp'), '0: 1 2 3, 1: 1=1', 'a special TMDB moved gets its new number, and the inserted one is a new row');
SELECT ok(pg_temp.ids(:'sp') @> :'known', 'the moved special keeps its Tied ID');
SELECT pg_temp.older(:'sp', '5 months');
SELECT pg_temp.import(pg_temp.but(pg_temp.series('sp', '0:1 1:1'), 0, 1, '{"external_id": "sp-z"}'));
SELECT is(pg_temp.shape(:'sp'), '0: 1 1 2 3, 1: 1=1', 'a special with a new TMDB ID is a new row, even with a known number');

-- An undated episode, kept because a later one has aired.
SELECT is(
  pg_temp.shape(pg_temp.import(pg_temp.but(pg_temp.series('und', '1:1-3'), 1, 2, '{"air_date": null, "runtime_minutes": 0}')) ->> 'work_id'),
  '1: 1=1 2=2 3=3', 'an undated episode before an aired one is kept'
);
SELECT is((SELECT count(*)::integer FROM public.episodes WHERE air_date IS NULL AND runtime_minutes IS NULL AND kind = 'regular'), 1, 'without a date; a length of 0 is unknown');

-- ---------------------------------------------------------------------------
-- 3. Breaks
-- ---------------------------------------------------------------------------

SELECT pg_temp.import(pg_temp.series('cut', '1:1-5')) ->> 'work_id' AS cut \gset
SELECT pg_temp.ids(:'cut') AS known \gset
SELECT pg_temp.older(:'cut', '5 months');
SELECT pg_temp.import(pg_temp.series('cut', '1/1:1-3 1/2:4-6'));
SELECT is(pg_temp.shape(:'cut'), '1/1: 1=1 2=2 3=3, 1/2: 4=4 5=5 6=6', 'a first break moves the known episodes after it to part 2, with their ordinals');
SELECT ok(pg_temp.ids(:'cut') @> :'known', 'the block became part 1 with the same ID, and the episodes kept theirs');
SELECT pg_temp.older(:'cut', '5 months');
SELECT pg_temp.import(pg_temp.series('cut', '1/1:1-3 1/2:4-5 1/3:6-7'));
SELECT is(pg_temp.shape(:'cut'), '1/1: 1=1 2=2 3=3, 1/2: 4=4 5=5, 1/3: 6=6 7=7', 'a second break after it cuts the last part');

-- TMDB drops 2, 4 and 6 of six, and cuts at 3 then 5.
SELECT pg_temp.import(pg_temp.series('gap', '1:1-6')) ->> 'work_id' AS gap \gset
SELECT pg_temp.older(:'gap', '5 months');
SELECT pg_temp.import(pg_temp.series('gap', '1/1:1 1/2:3 1/3:5'));
SELECT is(pg_temp.shape(:'gap'), '1/1: 1=1 2=2, 1/2: 3=3 4=4, 1/3: 5=5 6=6', 'a dropped episode follows the break like its neighbours');
SELECT pg_temp.older(:'gap', '5 months');
SELECT pg_temp.import(pg_temp.series('gap', '1/1:1-2 1/2:3-4 1/3:6-7'));
SELECT is(pg_temp.shape(:'gap'), '1/1: 1=1 2=2, 1/2: 3=3 4=4, 1/3: 5=5 6=6 7=7', 'it can come back, and the first of a part can be dropped');

-- ---------------------------------------------------------------------------
-- 4. Renumbered: nothing is written
-- ---------------------------------------------------------------------------

SELECT pg_temp.import(pg_temp.series('oth', '1:1')) ->> 'work_id' AS oth \gset
SELECT pg_temp.older(:'cut', '5 months');
SELECT pg_temp.older(:'air', '5 months');
SELECT pg_temp.older(:'oth', '5 months');
SELECT pg_temp.all_rows() AS before \gset
SELECT is(
  ARRAY(SELECT concat_ws(' ', name, r ->> 'work_id' = work, r - 'work_id') FROM (
    SELECT name, work, pg_temp.import(p) AS r FROM (VALUES
      ('break moved', :'cut', pg_temp.series('cut', '1/1:1-2 1/2:3-5 1/3:6-7')),
      ('break moved later', :'cut', pg_temp.series('cut', '1/1:1-3 1/2:4-6 1/3:7')),
      ('break added before', :'cut', pg_temp.series('cut', '1/1:1-3 1/2:4 1/3:5 1/4:6-7')),
      ('break removed', :'cut', pg_temp.series('cut', '1/1:1-3 1/2:4-7')),
      ('last part dropped', :'cut', pg_temp.series('cut', '1/1:1-3 1/2:4-5')),
      ('no part left', :'cut', pg_temp.series('cut', '1:1-3')),
      ('late episode', :'air', pg_temp.series('air', '1:1-5 2:1')),
      ('new number', :'air', pg_temp.but(pg_temp.series('air', '1:1-4 2:1'), 2, 1, '{"episode_number": 2}')),
      ('old ID elsewhere', :'air', pg_temp.but(pg_temp.but(pg_temp.series('air', '1:1-4 2:1-2'), 2, 1, '{"external_id": "air-y"}'), 2, 2, '{"external_id": "air-e2-1"}')),
      ('season ID moved', :'air', jsonb_set(jsonb_set(pg_temp.series('air', '1:1-4 2:1'), '{segments,0,external_id}', '"air-s2"'), '{segments,1,external_id}', '"air-new"')),
      ('episode of another work', :'oth', pg_temp.but(pg_temp.series('oth', '1:1-2'), 1, 2, '{"external_id": "86-e1-1"}')),
      ('season of another work', :'oth', jsonb_set(pg_temp.series('oth', '1:1'), '{segments,0,external_id}', '"86-s1"'))
    ) v(name, work, p)) t),
  ARRAY[
    'break moved t {"created": false, "renumbered": true}', 'break moved later t {"created": false, "renumbered": true}',
    'break added before t {"created": false, "renumbered": true}', 'break removed t {"created": false, "renumbered": true}',
    'last part dropped t {"created": false, "renumbered": true}', 'no part left t {"created": false, "renumbered": true}', 'late episode t {"created": false, "renumbered": true}',
    'new number t {"created": false, "renumbered": true}', 'old ID elsewhere t {"created": false, "renumbered": true}',
    'season ID moved t {"created": false, "renumbered": true}', 'episode of another work t {"created": false, "renumbered": true}',
    'season of another work t {"created": false, "renumbered": true}'
  ],
  'what cannot be placed is not applied: the known work opens as stored'
);
SELECT is(pg_temp.all_rows(), :'before', 'works, seasons, episodes and mappings are identical');
SELECT is(
  ARRAY[pg_temp.issues(:'cut'), pg_temp.issues(:'air'), pg_temp.issues(:'oth')],
  array_fill('renumbered open now right date'::text, ARRAY[3]), 'opened several times, each has one open issue'
);
UPDATE public.episodes SET season_number = 1, episode_number = 2 WHERE id = (pg_temp.ids(:'sp') ->> 'sp-e0-1')::uuid;
SELECT pg_temp.older(:'sp', '5 months');
SELECT is(
  pg_temp.import(pg_temp.but(pg_temp.series('sp', '1:1-2'), 1, 2, '{"external_id": "sp-e0-1"}')) ->> 'renumbered',
  'true', 'a special that became a regular episode is not applied either'
);
SELECT is(
  pg_temp.import(pg_temp.but(pg_temp.series('new', '1:1'), 1, 1, '{"external_id": "86-e1-1"}')),
  '"catalog_renumbered: part of this title belongs to another work"', 'a new title with an episode of another work is refused'
);
SELECT is((SELECT count(*)::integer FROM public.works WHERE title LIKE '%new'), 0, 'and not created');

-- ---------------------------------------------------------------------------
-- 5. Issues
-- ---------------------------------------------------------------------------

SELECT pg_temp.earlier_issue(:'cut');
SELECT pg_temp.import(pg_temp.series('cut', '1:1-3'));
SELECT is(pg_temp.issues(:'cut'), 'renumbered open before right date', 'the same reason again keeps the day it was found');
SELECT is(pg_temp.record(:'cut', 'upstream'), '""', 'recording an issue returns nothing');
SELECT is(pg_temp.issues(:'cut'), 'renumbered open before right date', 'a failure to reach TMDB does not hide it');
SELECT pg_temp.record(:'cut', 'not_found');
SELECT is(pg_temp.issues(:'cut'), 'not_found open now right date', 'the more recent stop replaces it, with its day');
SELECT pg_temp.record(:'air', 'not_found');
SELECT pg_temp.import(pg_temp.series('air', '1:1-5 2:1'));
SELECT is(pg_temp.issues(:'air'), 'renumbered open now right date', 'in both directions');

SELECT pg_temp.import(pg_temp.series('up', '1:1-2')) ->> 'work_id' AS up \gset
SELECT pg_temp.record(:'up', 'upstream');
SELECT pg_temp.import(pg_temp.series('up', '1:1-3'));
SELECT is(pg_temp.issues(:'up'), 'upstream open now right date', 'an import that was not due leaves the issue open');
SELECT is(pg_temp.call('public.catalog_record_issue(%L, %L, now() + interval ''1 day'')', :'air', 'not_found'), '""', 'a failure read before the last refresh is accepted');
SELECT is(pg_temp.issues(:'air'), 'renumbered open now right date', 'and changes nothing');
SELECT pg_temp.older(:'up', '5 months');
SELECT is(
  pg_temp.import(pg_temp.series('up', '1:1-3') || jsonb_build_object('fetched_at', now() - interval '6 months')),
  jsonb_build_object('work_id', :'up', 'created', false), 'a payload older than what is stored'
);
SELECT is(pg_temp.shape(:'up'), '1: 1=1 2=2', 'is not written');
SELECT pg_temp.import(pg_temp.series('up', '1/1:1 1/2:2'));
SELECT pg_temp.older(:'up', '5 months');
SELECT pg_temp.record(:'up', 'upstream');
SELECT is(pg_temp.issues(:'up'), 'upstream closed now other date, upstream open now right date', 'an import that wrote closes it; the next failure is another one');
SELECT pg_temp.import(pg_temp.series('up', '1:1-2'));
SELECT is(pg_temp.issues(:'up'), 'upstream closed now other date, renumbered open now right date', 'a renumbering replaces a failure');
SELECT is(
  ARRAY[pg_temp.record(:'up', 'locked_difference'), pg_temp.record(:'up', NULL)],
  ARRAY['"catalog_reason_invalid"', '"catalog_reason_invalid"']::jsonb[], 'the maintenance records only its own reasons'
);

SELECT pg_temp.import(pg_temp.series('z', '1:1')) ->> 'work_id' AS z \gset
SELECT pg_temp.older(:'z', '5 months');
SELECT pg_temp.import(pg_temp.series('y', '1:1')) ->> 'work_id' AS y \gset
SELECT pg_temp.older(:'y', '5 months 1 day');
UPDATE public.external_mappings SET refresh_due_at = refresh_due_at - interval '1 month' WHERE work_id = :'cut';
SELECT is((SELECT string_agg(external_id, ' ') FROM public.catalog_due_works(2)), 'y z', 'works without an issue come first, the oldest before');
SELECT is(
  (SELECT string_agg(reason, ' ' ORDER BY reason) FROM public.catalog_open_issues() WHERE work_id IN (:'cut', :'air', :'oth', :'sp', :'up')),
  'not_found renumbered renumbered renumbered renumbered', 'every open issue is listed, those opened by a member included'
);

-- ---------------------------------------------------------------------------
-- 6. A work Philippe corrected
-- ---------------------------------------------------------------------------

SELECT pg_temp.import(pg_temp.series('lock', '1:1-4')) ->> 'work_id' AS lock \gset
UPDATE public.works SET structure_locked_at = now() WHERE id = :'lock';
SELECT pg_temp.older(:'lock', '5 months');
SELECT is(
  pg_temp.import(pg_temp.series('lock', '1:1-4')), jsonb_build_object('work_id', :'lock', 'created', false, 'locked_difference', false),
  'a locked work with the same structure: no difference'
);
SELECT is(pg_temp.issues(:'lock'), 'none', 'and no issue');
SELECT pg_temp.older(:'lock', '5 months');
SELECT pg_temp.record(:'lock', 'not_found');
SELECT pg_temp.earlier_issue(:'lock');
SELECT pg_temp.ids(:'lock') AS known \gset
SELECT is(
  pg_temp.import(pg_temp.but(pg_temp.series('lock', '1/1:1-2 1/2:3-6', '{"title": "Renamed"}'), 1, 1, '{"runtime_minutes": 50, "external_id": "lock-x"}')),
  jsonb_build_object('work_id', :'lock', 'created', false, 'locked_difference', true), 'with another structure, it says so'
);
SELECT is(pg_temp.shape(:'lock'), '1: 1=1 2=2 3=3 4=4', 'the structure is left alone');
SELECT is(
  (SELECT title || ' ' || (SELECT string_agg(runtime_minutes::text, ' ' ORDER BY ordinal) FROM public.episodes WHERE work_id = w.id)
     || ' ' || (SELECT count(*) FROM public.external_mappings m WHERE m.external_id LIKE 'lock%' AND m.fetched_at = now())
   FROM public.works w WHERE id = :'lock'),
  'Renamed 50 24 24 24 6', 'its title, lengths and mappings are refreshed'
);
SELECT is(pg_temp.ids(:'lock') -> 'lock-x', :'known'::jsonb -> 'lock-e1-1', 'a new TMDB ID is taken');
SELECT is(pg_temp.issues(:'lock'), 'locked_difference open now right date', 'TMDB answered again: the difference replaces the stop');
SELECT pg_temp.older(:'lock', '5 months');
SELECT pg_temp.record(:'lock', 'not_found');
SELECT is(pg_temp.issues(:'lock'), 'not_found open now right date', 'a later 404 shows, with the right purge date');
SELECT pg_temp.import(pg_temp.but(pg_temp.series('lock', '1:1-4'), 1, 1, '{"external_id": "lock-x"}'));
SELECT is(pg_temp.issues(:'lock'), 'not_found closed now other date', 'once TMDB agrees, the issue closes');
-- TMDB gave the ID of an episode, and of a season, to the next one.
SELECT pg_temp.import(pg_temp.series('swap', '1:1 2:1')) ->> 'work_id' AS swap \gset
UPDATE public.works SET structure_locked_at = now() WHERE id = :'swap';
SELECT pg_temp.ids(:'swap') AS known \gset
SELECT pg_temp.older(:'swap', '5 months');
SELECT is(
  ARRAY[
    pg_temp.import(jsonb_set(jsonb_set(pg_temp.but(pg_temp.but(pg_temp.series('swap', '1:1 2:1'), 2, 1, '{"external_id": "swap-e1-1"}'), 1, 1, '{"external_id": "swap-q"}'),
      '{segments,1,external_id}', '"swap-s1"'), '{segments,0,external_id}', '"swap-r"')) -> 'locked_difference',
    pg_temp.ids(:'swap')
  ],
  ARRAY['true', :'known'::jsonb], 'a moved ID is not guessed in a locked work: its mappings stay, and it is reported'
);

-- ---------------------------------------------------------------------------
-- 7. Purge and relink
-- ---------------------------------------------------------------------------

-- An evening recorded on two titles.
INSERT INTO auth.users (id, email) VALUES ('00000000-0000-4000-8000-000000000081', 'i-lina@example.test');
INSERT INTO public.rooms (id, name, creator_id) VALUES ('40000000-0000-4000-8000-000000000081', 'Room', '00000000-0000-4000-8000-000000000081');
INSERT INTO public.memberships (id, room_id, member_id, role, display_name_snapshot)
VALUES ('50000000-0000-4000-8000-000000000081', '40000000-0000-4000-8000-000000000081', '00000000-0000-4000-8000-000000000081', 'creator', 'Lina');
SELECT pg_temp.import(pg_temp.series('old', '0:1 1/1:1-2 1/2:3-4')) ->> 'work_id' AS old \gset
SELECT set_config('request.jwt.claims', '{"sub": "00000000-0000-4000-8000-000000000081"}', true), set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000081', true);
SELECT public.confirm_watch_session('40000000-0000-4000-8000-000000000081', :'old', NULL, 'k',
  ARRAY(SELECT id FROM public.episodes WHERE work_id = :'old' AND ordinal <= 3), ARRAY['50000000-0000-4000-8000-000000000081']::uuid[], 1);
CREATE FUNCTION pg_temp.recorded() RETURNS text LANGUAGE sql AS $$
  SELECT md5(concat((SELECT string_agg(s::text, '|' ORDER BY s::text) FROM public.watch_session_episodes s), (SELECT string_agg(c::text, '|' ORDER BY c::text) FROM public.viewing_episode_coverage c)))
$$;
SELECT pg_temp.recorded() AS recorded \gset
-- A Wikidata reference has no limit. The dropped episode of `air` is older than its work.
INSERT INTO public.external_mappings (entity_type, work_id, provider, external_kind, external_id, source, fetched_at)
VALUES ('work', :'old', 'wikidata', 'item', 'Q0', 'wikidata', now() - interval '1 year');
UPDATE public.external_mappings SET fetched_at = now(), refresh_due_at = now() + interval '5 months' WHERE provider = 'tmdb';
UPDATE public.external_mappings SET fetched_at = now() - interval '7 months', refresh_due_at = now() - interval '2 months' WHERE external_id = 'air-e1-3';

SELECT pg_temp.older(:'old', '5 months');
SELECT pg_temp.shape(:'old') AS shape \gset
SELECT is(pg_temp.call('public.catalog_purge_expired()'), '0', 'nothing is purged at 5 months');
SELECT is(
  (SELECT concat_ws(' ', w.title, (SELECT count(*) FROM public.external_mappings m WHERE m.external_id = 'air-e1-3'), pg_temp.shape(:'air'),
    (SELECT string_agg(e.ordinal::text, ' ') FROM public.episodes e WHERE e.work_id = w.id AND e.air_date IS NULL AND e.runtime_minutes IS NULL))
   FROM public.works w WHERE id = :'air'),
  'Example air 0 1: 1=1 2=2 3=3 4=4, 2: 1=5 3', 'a dropped episode loses its mapping and dates alone; its work keeps its title'
);
UPDATE public.external_mappings SET fetched_at = now() - interval '6 months' + interval '3 days' + interval '1 hour', refresh_due_at = now()
WHERE provider = 'tmdb' AND external_id LIKE 'old%';
SELECT is(pg_temp.call('public.catalog_purge_expired()'), '0', 'nor an hour before the limit');
SELECT pg_temp.older(:'old', '2 days');
SELECT pg_temp.older(:'film', '6 months');
SELECT is(pg_temp.call('public.catalog_purge_expired()'), '2', 'past 6 months less 3 days, a series and a film are purged');
SELECT is(
  (SELECT concat_ws(' ', w.title, num_nonnulls(w.title_fr, w.original_title, w.first_date, w.poster_path, w.airing),
    (SELECT count(*) FROM public.episodes e WHERE e.work_id = w.id AND num_nonnulls(e.air_date, e.runtime_minutes) > 0),
    (SELECT string_agg(m.external_id, ' ') FROM public.external_mappings m WHERE m.external_id LIKE 'old%' OR m.external_id = 'Q0'))
   FROM public.works w WHERE id = :'old'),
  '? 0 0 Q0', 'its title, dates and TMDB IDs are gone; the Wikidata one stays'
);
SELECT is(
  (SELECT concat_ws(' ', w.title, e.ordinal, num_nonnulls(e.air_date, e.runtime_minutes)) FROM public.works w JOIN public.episodes e ON e.work_id = w.id WHERE w.id = :'film'),
  '? 1 0', 'so are those of the film'
);
SELECT is(ARRAY[pg_temp.shape(:'old'), pg_temp.recorded()], ARRAY[:'shape', :'recorded'], 'its numbers and what the room recorded stay');
SELECT is(pg_temp.call('public.catalog_work_ref(work_id => %L)', :'old'), NULL, 'it has no TMDB reference any more');
SELECT is(
  pg_temp.call('public.catalog_work_ref(work_id => %L)', :'air'),
  jsonb_build_object('provider', 'tmdb', 'external_kind', 'tv', 'external_id', 'air', 'fetched_at', now(), 'airing', false),
  'a work that is kept has one, with its date'
);

SELECT is(
  ARRAY[
    pg_temp.relink(:'old', pg_temp.series('86', '1:1')), pg_temp.relink(:'air', pg_temp.series('free', '1:1')),
    pg_temp.relink(:'old', pg_temp.series('old', '1:1-4')), pg_temp.relink(:'old', pg_temp.film('old')),
    pg_temp.relink(gen_random_uuid()::text, pg_temp.series('old', '1:1')), pg_temp.relink(:'old', '{}')
  ],
  ARRAY[
    '"catalog_already_linked: the work has a TMDB title, or the title has a work"', '"catalog_already_linked: the work has a TMDB title, or the title has a work"',
    '"catalog_renumbered: the stored structure does not match"', '"catalog_payload_invalid: kind of the work"', '"work_unavailable"', '"catalog_payload_invalid: shape"'
  ]::jsonb[],
  'relink refuses a title or a work already linked, another structure or kind, an unknown work, and a wrong payload'
);
SELECT is(pg_temp.relink(:'old', pg_temp.series('old', '0:1 1/1:1-2 1/2:3-5')), jsonb_build_object('work_id', :'old', 'created', false), 'a purged work is linked again');
SELECT is(
  ARRAY[(SELECT title FROM public.works WHERE id = :'old'), pg_temp.shape(:'old'), pg_temp.recorded(), (SELECT count(*)::text FROM public.external_mappings WHERE external_id LIKE 'old%')],
  ARRAY['Example old', '0: 1 1, 1/1: 1=1 2=2, 1/2: 3=3 4=4 5=5', :'recorded', '9'],
  'with its title, its new episode and the history of the room; a special comes back as a new row'
);
SELECT is(pg_temp.import(pg_temp.series('old', '1:1')) ->> 'work_id', :'old', 'a search now opens that work');

-- ---------------------------------------------------------------------------
-- 8. Payloads that are refused
-- ---------------------------------------------------------------------------

SELECT pg_temp.all_rows() AS before \gset
SELECT is(
  (SELECT string_agg(name || ': ' || COALESCE(r #>> '{}', 'null'), E'\n') FROM (
    SELECT name, why, pg_temp.import(p) AS r FROM (VALUES
      ('null', 'shape', NULL), ('array', 'shape', '[]'), ('no work', 'shape', pg_temp.series('p', '1:1') - 'work'), ('no episodes', 'shape', pg_temp.series('p', '1:1') - 'episodes'),
      ('unknown key', 'unknown key', pg_temp.series('p', '1:1') || '{"x": 1}'), ('unknown work key', 'unknown key', pg_temp.series('p', '1:1', '{"overview": "x"}')),
      ('unknown season key', 'unknown key', jsonb_set(pg_temp.series('p', '1:1'), '{segments,0,name}', '"x"')), ('unknown episode key', 'unknown key', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"name": "x"}')),
      ('provider', 'work', pg_temp.series('p', '1:1') || '{"provider": "mal"}'), ('kind', 'work', pg_temp.series('p', '1:1') || '{"external_kind": "movie"}'),
      ('film in tv', 'work', pg_temp.series('p', '', '{"kind": "film"}')), ('part 0', 'segments', pg_temp.series('p', '1/0:1 1/2:2 1/3:3')), ('no ID', 'work', pg_temp.series(' ', '')), ('no title', 'work', pg_temp.series('p', '1:1', '{"title": null}')), ('no airing', 'work', pg_temp.series('p', '1:1', '{"airing": null}')),
      ('long title', 'work', pg_temp.series('p', '1:1', jsonb_build_object('title', repeat('x', 501)))), ('long French title', 'work', pg_temp.series('p', '1:1', jsonb_build_object('title_fr', repeat('x', 501)))),
      ('blank original title', 'work', pg_temp.series('p', '1:1', '{"original_title": " "}')), ('title not a text', 'work', pg_temp.series('p', '1:1', '{"title": {"a": 1}}')),
      ('poster elsewhere', 'work', pg_temp.series('p', '1:1', '{"poster_path": "//example.test/x.jpg"}')), ('long ID', 'work', pg_temp.series(repeat('1', 65), '')),
      ('long episode ID', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, jsonb_build_object('external_id', repeat('1', 65)))),
      ('first date', 'type', pg_temp.series('p', '1:1', '{"first_date": "2021-13-01"}')),
      ('no date', 'work', pg_temp.series('p', '1:1') - 'fetched_at'), ('from the future', 'work', pg_temp.series('p', '1:1') || jsonb_build_object('fetched_at', now() + interval '1 hour')),
      ('part 2 alone', 'segments', pg_temp.series('p', '1/2:1')), ('part 1 alone', 'segments', pg_temp.series('p', '1/1:1')), ('part missing', 'segments', pg_temp.series('p', '1/1:1 1/3:2')),
      ('block and part', 'segments', pg_temp.series('p', '1:1 1/1:2 1/2:3')), ('parts of season 0', 'segments', pg_temp.series('p', '0/1:1 0/2:2')),
      ('season without ID', 'segments', pg_temp.series('p', '1:1') #- '{segments,0,external_id}'), ('part 1 without ID', 'segments', pg_temp.series('p', '1/1:1 1/2:2') #- '{segments,0,external_id}'), ('part 2 with ID', 'segments', jsonb_set(pg_temp.series('p', '1/1:1 1/2:2'), '{segments,1,external_id}', '"x"')),
      ('season ID twice', 'segments', jsonb_set(pg_temp.series('p', '1:1 2:1'), '{segments,1,external_id}', '"p-s1"')),
      ('season not sent', 'episodes', pg_temp.series('p', '1:1 2:1') #- '{segments,1}'), ('part not sent', 'episodes', pg_temp.but(pg_temp.series('p', '1:1-2'), 1, 2, '{"part_number": 2}')),
      ('parts mixed', 'episodes', pg_temp.but(pg_temp.series('p', '1/1:1-3 1/2:4'), 1, 2, '{"part_number": 2}')),
      ('number 0', 'episodes', pg_temp.series('p', '1:0-1')), ('special 0', 'episodes', pg_temp.series('p', '0:0 1:1')), ('no number', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"episode_number": null}')),
      ('number twice', 'segments', pg_temp.series('p', '1:1 1:1')), ('episode twice', 'episodes', pg_temp.but(pg_temp.series('p', '1:1-2'), 1, 2, '{"episode_number": 1, "external_id": "y"}')),
      ('episode ID twice', 'episodes', pg_temp.but(pg_temp.series('p', '1:1-2'), 1, 2, '{"external_id": "p-e1-1"}')), ('episode without ID', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"external_id": null}')),
      ('special in season 1', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"kind": "special"}')), ('regular in season 0', 'episodes', pg_temp.but(pg_temp.series('p', '0:1'), 0, 1, '{"kind": "regular"}')),
      ('film in a series', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"kind": "film"}')),
      ('not aired', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, jsonb_build_object('air_date', (now() AT TIME ZONE 'UTC')::date + 1))),
      ('undated last', 'episodes', pg_temp.but(pg_temp.series('p', '1:1-2'), 1, 2, '{"air_date": null}')), ('undated special', 'episodes', pg_temp.but(pg_temp.series('p', '0:1-2 1:1'), 0, 1, '{"air_date": null}')),
      ('length', 'episodes', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"runtime_minutes": -1}')), ('a word for a number', 'type', pg_temp.but(pg_temp.series('p', '1:1'), 1, 1, '{"runtime_minutes": "x"}')),
      ('film without unit', 'film unit', jsonb_set(pg_temp.film('p'), '{episodes}', '[]')), ('film with a season', 'film unit', jsonb_set(pg_temp.film('p'), '{segments}', '[{"season_number": 1, "external_id": "x"}]')),
      ('film with a number', 'film unit', jsonb_set(pg_temp.film('p'), '{episodes,0,episode_number}', '1')), ('film not released', 'film unit', jsonb_set(pg_temp.film('p'), '{episodes,0,air_date}', to_jsonb((now() AT TIME ZONE 'UTC')::date + 1)))
    ) v(name, why, p)) t WHERE r #>> '{}' IS DISTINCT FROM 'catalog_payload_invalid: ' || why),
  NULL, 'every one of these is refused, for its own reason'
);
SELECT is(pg_temp.all_rows(), :'before', 'and none wrote anything');

-- ---------------------------------------------------------------------------
-- 9. Who
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT string_agg(p.proname, ' ' ORDER BY p.proname) FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'catalog\_%'
     AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE'))),
  NULL, 'no client can execute any catalog operation'
);
SELECT is(
  (SELECT count(*)::integer FROM unnest(ARRAY['catalog_import_work(jsonb)', 'catalog_relink_work(uuid,jsonb)', 'catalog_work_ref(uuid)', 'catalog_due_works(integer)',
    'catalog_record_issue(uuid,text,timestamptz)', 'catalog_open_issues()', 'catalog_purge_expired()']) f WHERE has_function_privilege('service_role', 'public.' || f, 'EXECUTE')),
  7, 'the service role can execute the seven'
);
SELECT is(
  ARRAY(SELECT has_any_column_privilege(r, 'public.catalog_refresh_issues', 'SELECT') FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r),
  ARRAY[false, false, true], 'only the service role reads the issues'
);
SELECT is(
  has_column_privilege('authenticated', 'public.works', 'structure_locked_at', 'SELECT'), false, 'members do not see the lock'
);

SELECT * FROM finish();

ROLLBACK;
