-- #32, slice 2: fill the catalog from TMDB, refresh it, and drop what was not
-- refreshed within 6 months. The `catalog` and `catalog-maintenance` functions
-- read TMDB and call these operations with the service role; clients only read.
-- Rules: the plan on #32, revision 7. Refusals start with their code and never
-- repeat a TMDB value.
-- To undo by hand: drop the functions and the table below, then the new columns.
-- The works already imported stay, without their dates, posters and French titles.
-- The three triggers on episodes can stay, or go back to the one of 20261222060000.

-- ---------------------------------------------------------------------------
-- 1. What a title page shows, dated by the mapping of the work
-- ---------------------------------------------------------------------------

ALTER TABLE public.works
  ADD COLUMN title_fr text,
  ADD COLUMN original_title text,
  ADD COLUMN first_date date,
  ADD COLUMN poster_path text,
  ADD COLUMN airing boolean,
  -- Set by Philippe on a work he corrected: imports leave its structure alone.
  ADD COLUMN structure_locked_at timestamptz;

ALTER TABLE public.episodes
  ADD COLUMN air_date date,
  ADD COLUMN runtime_minutes integer CHECK (runtime_minutes > 0);

GRANT SELECT (title_fr, original_title, first_date, poster_path, airing)
  ON public.works TO authenticated;
GRANT SELECT (air_date, runtime_minutes) ON public.episodes TO authenticated;

-- check_work_units counts the units of the work for each episode written, which
-- takes seconds for a long series. Only a film unit can break its rule: the
-- others are checked one by one in check_episode_work_rules.
DROP TRIGGER episodes_units_trg ON public.episodes;
CREATE CONSTRAINT TRIGGER episodes_units_trg
  AFTER INSERT ON public.episodes
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW WHEN (NEW.kind = 'film')
  EXECUTE FUNCTION public.check_work_units();
CREATE CONSTRAINT TRIGGER episodes_units_changed_trg
  AFTER UPDATE ON public.episodes
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW WHEN (OLD.kind = 'film' OR NEW.kind = 'film')
  EXECUTE FUNCTION public.check_work_units();
CREATE CONSTRAINT TRIGGER episodes_units_deleted_trg
  AFTER DELETE ON public.episodes
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW WHEN (OLD.kind = 'film')
  EXECUTE FUNCTION public.check_work_units();

-- ---------------------------------------------------------------------------
-- 2. Works whose refresh needs Philippe: one open issue each
-- ---------------------------------------------------------------------------

CREATE TABLE public.catalog_refresh_issues (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  reason text NOT NULL CHECK (reason IN ('renumbered', 'not_found', 'upstream', 'locked_difference')),
  refresh_due_at timestamptz NOT NULL,
  purge_at timestamptz NOT NULL,
  detected_at timestamptz NOT NULL DEFAULT now(),
  resolved_at timestamptz
);
CREATE UNIQUE INDEX catalog_refresh_issues_open_uidx
  ON public.catalog_refresh_issues (work_id) WHERE resolved_at IS NULL;
ALTER TABLE public.catalog_refresh_issues ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.catalog_refresh_issues TO service_role;

-- Three days before the 6 months TMDB allows.
CREATE FUNCTION public.catalog_purge_at(p_fetched_at timestamptz)
RETURNS timestamptz LANGUAGE sql STABLE SET search_path = ''
AS $$ SELECT p_fetched_at + interval '6 months' - interval '3 days' $$;

-- p_written: the import wrote TMDB's values, so an earlier stop is over.
-- Otherwise a stop (renumbered, not_found) is not hidden by a lesser reason.
CREATE FUNCTION public.catalog_open_issue(p_work_id uuid, p_reason text, p_written boolean)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  INSERT INTO public.catalog_refresh_issues AS i (work_id, reason, refresh_due_at, purge_at)
  SELECT m.work_id, p_reason, m.refresh_due_at, public.catalog_purge_at(m.fetched_at)
  FROM public.external_mappings m
  WHERE m.work_id = p_work_id AND m.provider = 'tmdb'
  ON CONFLICT (work_id) WHERE resolved_at IS NULL DO UPDATE SET
    refresh_due_at = EXCLUDED.refresh_due_at,
    purge_at = EXCLUDED.purge_at,
    (reason, detected_at) = (
      SELECT
        CASE WHEN r.replaced THEN EXCLUDED.reason ELSE i.reason END,
        CASE WHEN r.replaced THEN EXCLUDED.detected_at ELSE i.detected_at END
      FROM (SELECT i.reason <> EXCLUDED.reason AND (
        p_written
        OR EXCLUDED.reason IN ('renumbered', 'not_found')
        OR i.reason IN ('upstream', 'locked_difference')
      ) AS replaced) r
    );
$$;

-- ---------------------------------------------------------------------------
-- 3. Reading the payload
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.catalog_payload_segments(p_payload jsonb)
RETURNS TABLE (season_number integer, part_number integer, external_id text)
LANGUAGE sql IMMUTABLE SET search_path = ''
AS $$
  SELECT * FROM jsonb_to_recordset(p_payload -> 'segments')
    AS s(season_number integer, part_number integer, external_id text)
$$;

CREATE FUNCTION public.catalog_payload_episodes(p_payload jsonb)
RETURNS TABLE (
  external_id text, kind text, season_number integer, part_number integer,
  episode_number integer, air_date date, runtime_minutes integer
)
LANGUAGE sql STABLE SET search_path = ''
AS $$
  -- TMDB writes 0 for an unknown length.
  SELECT e.external_id, e.kind, e.season_number, e.part_number, e.episode_number,
    e.air_date, NULLIF(e.runtime_minutes, 0)
  FROM jsonb_to_recordset(p_payload -> 'episodes') AS e(
    external_id text, kind text, season_number integer, part_number integer,
    episode_number integer, air_date date, runtime_minutes integer
  )
$$;

CREATE FUNCTION public.catalog_check_payload(p_payload jsonb)
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path = ''
AS $$
DECLARE
  v_problem text;
  v_series boolean := p_payload ->> 'external_kind' = 'tv';
  v_today date;
  v_id CONSTANT text := '^[A-Za-z0-9-]{1,64}$';
BEGIN
  IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
    OR jsonb_typeof(p_payload -> 'work') IS DISTINCT FROM 'object'
    OR jsonb_typeof(p_payload -> 'segments') IS DISTINCT FROM 'array'
    OR jsonb_typeof(p_payload -> 'episodes') IS DISTINCT FROM 'array'
  THEN
    RAISE EXCEPTION 'catalog_payload_invalid: shape' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  BEGIN
    v_today := ((p_payload ->> 'fetched_at')::timestamptz AT TIME ZONE 'UTC')::date;

    IF EXISTS (
      SELECT 1 FROM jsonb_object_keys(p_payload) k
      WHERE k <> ALL (ARRAY['provider', 'external_kind', 'external_id', 'fetched_at', 'work', 'segments', 'episodes'])
      UNION ALL
      SELECT 1 FROM jsonb_object_keys(p_payload -> 'work') k
      WHERE k <> ALL (ARRAY['kind', 'title', 'title_fr', 'original_title', 'first_date', 'poster_path', 'airing'])
      UNION ALL
      SELECT 1 FROM jsonb_array_elements(p_payload -> 'segments') s, jsonb_object_keys(s) k
      WHERE k <> ALL (ARRAY['season_number', 'part_number', 'external_id'])
      UNION ALL
      SELECT 1 FROM jsonb_array_elements(p_payload -> 'episodes') e, jsonb_object_keys(e) k
      WHERE k <> ALL (ARRAY['external_id', 'kind', 'season_number', 'part_number', 'episode_number', 'air_date', 'runtime_minutes'])
    ) THEN
      v_problem := 'unknown key';

    ELSIF (
      p_payload ->> 'provider' = 'tmdb'
      AND p_payload ->> 'external_id' ~ v_id
      AND (p_payload ->> 'fetched_at')::timestamptz <= now() + interval '5 minutes'
      AND p_payload ->> 'external_kind' IN ('tv', 'movie')
      AND p_payload -> 'work' ->> 'kind' = CASE WHEN v_series THEN 'series' ELSE 'film' END
      AND jsonb_typeof(p_payload -> 'work' -> 'title') = 'string'
      -- Anyone can edit TMDB: a poster is a file name, never another address.
      AND COALESCE(p_payload -> 'work' ->> 'poster_path', '/x') ~ '^/[A-Za-z0-9._-]{1,100}$'
      AND NOT EXISTS (
        SELECT 1 FROM jsonb_each_text(p_payload -> 'work') t
        WHERE t.key IN ('title', 'title_fr', 'original_title')
          AND (btrim(t.value) = '' OR char_length(t.value) > 500)
      )
      AND jsonb_typeof(p_payload -> 'work' -> 'airing') = 'boolean'
      AND COALESCE((p_payload -> 'work' ->> 'first_date')::date, 'epoch') IS NOT NULL
    ) IS NOT TRUE THEN
      v_problem := 'work';

    -- A season is one block, or parts 1, 2… of which only the first has TMDB's ID.
    ELSIF EXISTS (
      SELECT 1 FROM public.catalog_payload_segments(p_payload) s
      GROUP BY s.season_number
      HAVING (
        s.season_number >= 0
        AND CASE WHEN count(s.part_number) = 0 THEN count(*) = 1
          ELSE s.season_number > 0 AND count(*) >= 2 AND count(DISTINCT s.part_number) = count(*)
            AND min(s.part_number) = 1 AND max(s.part_number) = count(*) END
        AND bool_and(CASE WHEN COALESCE(s.part_number, 1) = 1 THEN (s.external_id ~ v_id) IS TRUE ELSE s.external_id IS NULL END)
      ) IS NOT TRUE
    ) OR EXISTS (
      SELECT 1 FROM public.catalog_payload_segments(p_payload) s
      WHERE s.external_id IS NOT NULL GROUP BY s.external_id HAVING count(*) > 1
    ) THEN
      v_problem := 'segments';

    ELSIF NOT v_series THEN
      IF jsonb_array_length(p_payload -> 'segments') <> 0
        OR jsonb_array_length(p_payload -> 'episodes') <> 1
        OR (SELECT e.kind = 'film' AND e.air_date <= v_today AND COALESCE(e.runtime_minutes, 1) > 0
              AND num_nonnulls(e.external_id, e.season_number, e.part_number, e.episode_number) = 0
            FROM public.catalog_payload_episodes(p_payload) e) IS NOT TRUE
      THEN
        v_problem := 'film unit';
      END IF;

    ELSIF EXISTS (
      SELECT 1
      FROM (
        SELECT e.*,
          -- Parts follow the numbers; an undated episode needs a later dated one.
          lag(e.part_number) OVER in_season AS previous_part,
          max(e.air_date) OVER (
            PARTITION BY e.kind ORDER BY e.season_number DESC, e.episode_number DESC
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
          ) AS later_date
        FROM public.catalog_payload_episodes(p_payload) e
        WINDOW in_season AS (PARTITION BY e.kind, e.season_number ORDER BY e.episode_number)
      ) e
      LEFT JOIN public.catalog_payload_segments(p_payload) s
        ON s.season_number = e.season_number AND COALESCE(s.part_number, 0) = COALESCE(e.part_number, 0)
      WHERE (
        e.external_id ~ v_id
        AND s.season_number IS NOT NULL
        AND e.kind = CASE WHEN e.season_number = 0 THEN 'special' ELSE 'regular' END
        AND e.episode_number >= 1
        AND COALESCE(e.previous_part, 0) <= COALESCE(e.part_number, 0)
        AND CASE WHEN e.air_date IS NULL THEN e.kind = 'regular' AND e.later_date IS NOT NULL
          ELSE e.air_date <= v_today END
        AND COALESCE(e.runtime_minutes, 1) > 0
      ) IS NOT TRUE
    ) OR EXISTS (
      SELECT 1 FROM public.catalog_payload_episodes(p_payload) e
      GROUP BY GROUPING SETS ((e.external_id), (e.season_number, e.episode_number)) HAVING count(*) > 1
    ) THEN
      v_problem := 'episodes';
    END IF;
  EXCEPTION WHEN data_exception THEN
    v_problem := 'type';
  END;

  IF v_problem IS NOT NULL THEN
    RAISE EXCEPTION 'catalog_payload_invalid: %', v_problem USING ERRCODE = 'invalid_parameter_value';
  END IF;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Which stored row each part of the payload is
-- ---------------------------------------------------------------------------

-- By TMDB ID; else by season and number, when the ID stored there is not sent
-- any more. A special is only found by ID: TMDB reorders season 0.
-- mapped_elsewhere: the ID belongs to another work.
CREATE FUNCTION public.catalog_match_episodes(p_work_id uuid, p_payload jsonb)
RETURNS TABLE (
  external_id text, kind text, season_number integer, part_number integer,
  episode_number integer, air_date date, runtime_minutes integer,
  episode_id uuid, mapped_elsewhere boolean
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
-- Right after a first import, the planner knows nothing of the new rows and
-- would compare all of them two by two.
SET enable_nestloop = off
AS $$
  WITH sent AS MATERIALIZED (
    SELECT * FROM public.catalog_payload_episodes(p_payload)
  ), stored AS MATERIALIZED (
    SELECT e.id, e.kind, e.season_number, e.episode_number, m.external_id,
      COALESCE(m.external_id IN (SELECT s.external_id FROM sent s WHERE s.external_id IS NOT NULL), false) AS still_sent
    FROM public.episodes e
    LEFT JOIN public.external_mappings m
      ON m.episode_id = e.id AND m.provider = 'tmdb' AND m.external_kind = 'episode'
    WHERE e.work_id = p_work_id
  )
  SELECT s.external_id, s.kind, s.season_number, s.part_number, s.episode_number,
    s.air_date, s.runtime_minutes,
    COALESCE(by_id.id, by_number.id),
    by_id.id IS NULL AND EXISTS (
      SELECT 1 FROM public.external_mappings x
      WHERE x.provider = 'tmdb' AND x.external_kind = 'episode' AND x.external_id = s.external_id
    )
  FROM sent s
  LEFT JOIN stored by_id ON by_id.external_id = s.external_id
  LEFT JOIN stored by_number
    ON by_id.id IS NULL
    AND NOT by_number.still_sent
    AND s.kind <> 'special'
    AND by_number.kind = s.kind
    AND COALESCE(by_number.season_number, 0) = COALESCE(s.season_number, 0)
    AND COALESCE(by_number.episode_number, 0) = COALESCE(s.episode_number, 0)
$$;

-- The same for the first block of each season, the one that has TMDB's ID.
CREATE FUNCTION public.catalog_match_seasons(p_work_id uuid, p_payload jsonb)
RETURNS TABLE (external_id text, season_number integer, segment_id uuid, mapped_elsewhere boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH sent AS MATERIALIZED (
    SELECT s.external_id, s.season_number
    FROM public.catalog_payload_segments(p_payload) s
    WHERE s.external_id IS NOT NULL
  ), stored AS MATERIALIZED (
    SELECT g.id, g.season_number, COALESCE(g.part_number, 1) AS part, m.external_id,
      COALESCE(m.external_id IN (SELECT s.external_id FROM sent s), false) AS still_sent
    FROM public.segments g
    LEFT JOIN public.external_mappings m
      ON m.segment_id = g.id AND m.provider = 'tmdb' AND m.external_kind = 'season'
    WHERE g.work_id = p_work_id
  )
  SELECT s.external_id, s.season_number,
    COALESCE(by_id.id, by_number.id), by_id.id IS NULL AND x.id IS NOT NULL
  FROM sent s
  LEFT JOIN stored by_id ON by_id.external_id = s.external_id
  LEFT JOIN stored by_number
    ON by_id.id IS NULL
    AND NOT by_number.still_sent
    AND by_number.season_number = s.season_number
    AND by_number.part = 1
  LEFT JOIN public.external_mappings x
    ON x.provider = 'tmdb' AND x.external_kind = 'season' AND x.external_id = s.external_id
$$;

-- True when the payload cannot be placed without moving what rooms recorded.
CREATE FUNCTION public.catalog_is_renumbered(p_work_id uuid, p_payload jsonb)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  WITH seasons AS (
    SELECT g.season_number, max(COALESCE(g.part_number, 1)) AS last_part,
      bool_or(g.part_number IS NOT NULL) AS in_parts
    FROM public.segments g WHERE g.work_id = p_work_id GROUP BY g.season_number
  ), last_known AS (
    SELECT e.season_number, e.episode_number FROM public.episodes e
    WHERE e.work_id = p_work_id AND e.kind = 'regular'
    ORDER BY e.season_number DESC, e.episode_number DESC LIMIT 1
  ), matched AS MATERIALIZED (
    SELECT m.*, e.kind AS known_kind, e.season_number AS known_season, e.episode_number AS known_number,
      COALESCE(m.part_number, 1) AS sent_part, COALESCE(g.part_number, 1) AS known_part,
      COALESCE(s.last_part, 1) AS last_part
    FROM public.catalog_match_episodes(p_work_id, p_payload) m
    LEFT JOIN public.episodes e ON e.id = m.episode_id
    LEFT JOIN public.segments g ON g.id = e.segment_id
    LEFT JOIN seasons s ON s.season_number = m.season_number
  )
  SELECT EXISTS (
    SELECT 1 FROM matched m LEFT JOIN last_known l ON true
    WHERE m.mapped_elsewhere
      OR CASE WHEN m.episode_id IS NULL
        -- A new episode comes after every known one.
        THEN m.kind = 'regular' AND (m.season_number, m.episode_number) < (l.season_number, l.episode_number)
        ELSE m.known_kind <> m.kind
          OR m.kind = 'regular' AND (
            (m.known_season, m.known_number) <> (m.season_number, m.episode_number)
            -- A new break only cuts the last part.
            OR m.sent_part <> m.known_part AND m.known_part < m.last_part
          )
        END
  ) OR EXISTS (
    -- The last part still starts where it did.
    SELECT 1 FROM matched m
    WHERE m.episode_id IS NOT NULL AND m.kind = 'regular' AND m.known_part = m.last_part
    GROUP BY m.season_number, m.last_part HAVING min(m.sent_part) <> m.last_part
  ) OR EXISTS (
    -- A season lost a break.
    SELECT 1 FROM public.catalog_payload_segments(p_payload) s
    JOIN seasons k ON k.season_number = s.season_number
    GROUP BY k.season_number, k.last_part, k.in_parts
    HAVING max(COALESCE(s.part_number, 1)) < k.last_part OR k.in_parts AND max(s.part_number) IS NULL
  ) OR EXISTS (
    SELECT 1 FROM public.catalog_match_seasons(p_work_id, p_payload) s
    LEFT JOIN public.segments g ON g.id = s.segment_id
    WHERE s.mapped_elsewhere OR g.season_number <> s.season_number
  );
$$;

-- ---------------------------------------------------------------------------
-- 5. Writing a checked payload into a work
-- ---------------------------------------------------------------------------

-- The caller holds the lock of the TMDB title. A locked work gets its display
-- values and mappings only. Returns whether a locked work differs, else NULL.
CREATE FUNCTION public.catalog_write_work(p_work_id uuid, p_payload jsonb)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_fetched_at timestamptz := (p_payload ->> 'fetched_at')::timestamptz;
  v_due_at timestamptz := v_fetched_at + interval '5 months';
  v_locked boolean;
  v_differs boolean;
BEGIN
  UPDATE public.works w SET
    title = p_payload -> 'work' ->> 'title',
    title_fr = p_payload -> 'work' ->> 'title_fr',
    original_title = p_payload -> 'work' ->> 'original_title',
    first_date = (p_payload -> 'work' ->> 'first_date')::date,
    poster_path = p_payload -> 'work' ->> 'poster_path',
    airing = (p_payload -> 'work' ->> 'airing')::boolean
  WHERE w.id = p_work_id
  RETURNING w.structure_locked_at IS NOT NULL INTO v_locked;

  INSERT INTO public.external_mappings
    (entity_type, work_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
  VALUES ('work', p_work_id, 'tmdb', p_payload ->> 'external_kind', p_payload ->> 'external_id', 'tmdb_api', v_fetched_at, v_due_at)
  ON CONFLICT (provider, external_kind, external_id) DO UPDATE SET
    source = EXCLUDED.source, fetched_at = EXCLUDED.fetched_at, refresh_due_at = EXCLUDED.refresh_due_at;

  IF NOT v_locked THEN
    -- A season that gets its first break: its single block becomes part 1.
    UPDATE public.segments g SET part_number = 1
    FROM public.catalog_payload_segments(p_payload) s
    WHERE g.work_id = p_work_id AND g.season_number = s.season_number
      AND g.part_number IS NULL AND s.part_number = 1;

    INSERT INTO public.segments (work_id, season_number, part_number)
    SELECT p_work_id, s.season_number, s.part_number
    FROM public.catalog_payload_segments(p_payload) s
    ON CONFLICT ON CONSTRAINT segments_work_season_part_uidx DO NOTHING;
  END IF;

  INSERT INTO public.external_mappings
    (entity_type, segment_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
  SELECT 'segment', s.segment_id, 'tmdb', 'season', s.external_id, 'tmdb_api', v_fetched_at, v_due_at
  FROM public.catalog_match_seasons(p_work_id, p_payload) s
  WHERE s.segment_id IS NOT NULL AND NOT s.mapped_elsewhere
  ON CONFLICT (segment_id, provider, external_kind) WHERE segment_id IS NOT NULL DO UPDATE SET
    external_id = EXCLUDED.external_id, source = EXCLUDED.source,
    fetched_at = EXCLUDED.fetched_at, refresh_due_at = EXCLUDED.refresh_due_at;

  -- Known episodes. Their Tied ID and ordinal never change.
  UPDATE public.episodes e SET air_date = m.air_date, runtime_minutes = m.runtime_minutes
  FROM public.catalog_match_episodes(p_work_id, p_payload) m
  WHERE e.id = m.episode_id AND NOT m.mapped_elsewhere
    AND (e.air_date, e.runtime_minutes) IS DISTINCT FROM (m.air_date, m.runtime_minutes);

  IF NOT v_locked THEN
    UPDATE public.episodes e SET segment_id = g.id, episode_number = m.episode_number
    FROM public.catalog_match_episodes(p_work_id, p_payload) m
    JOIN public.segments g
      ON g.work_id = p_work_id AND g.season_number = m.season_number
      AND COALESCE(g.part_number, 0) = COALESCE(m.part_number, 0)
    WHERE e.id = m.episode_id
      AND (e.segment_id, e.episode_number) IS DISTINCT FROM (g.id, m.episode_number);

    -- An episode TMDB dropped follows a new break like its neighbours.
    UPDATE public.episodes e SET segment_id = moved.segment_id
    FROM (
      SELECT DISTINCT ON (k.id) k.id, g.id AS segment_id, g.part_number, was.part_number AS part_before
      FROM (
        SELECT p.season_number, p.part_number, min(p.episode_number) AS starts_at
        FROM public.catalog_payload_episodes(p_payload) p
        WHERE p.part_number > 1 GROUP BY p.season_number, p.part_number
      ) s
      JOIN public.segments g
        ON g.work_id = p_work_id AND g.season_number = s.season_number AND g.part_number = s.part_number
      JOIN public.episodes k
        ON k.work_id = p_work_id AND k.kind = 'regular'
        AND k.season_number = s.season_number AND k.episode_number >= s.starts_at
      JOIN public.segments was ON was.id = k.segment_id
      ORDER BY k.id, g.part_number DESC
    ) moved
    WHERE e.id = moved.id AND moved.part_before < moved.part_number;
  END IF;

  INSERT INTO public.external_mappings
    (entity_type, episode_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
  SELECT 'episode', m.episode_id, 'tmdb', 'episode', m.external_id, 'tmdb_api', v_fetched_at, v_due_at
  FROM public.catalog_match_episodes(p_work_id, p_payload) m
  WHERE m.episode_id IS NOT NULL AND m.external_id IS NOT NULL AND NOT m.mapped_elsewhere
  ON CONFLICT (episode_id, provider, external_kind) WHERE episode_id IS NOT NULL DO UPDATE SET
    external_id = EXCLUDED.external_id, source = EXCLUDED.source,
    fetched_at = EXCLUDED.fetched_at, refresh_due_at = EXCLUDED.refresh_due_at;

  IF NOT v_locked THEN
    WITH added AS MATERIALIZED (
      SELECT gen_random_uuid() AS id, m.*, g.id AS segment_id,
        CASE WHEN m.kind <> 'special' THEN
          (SELECT COALESCE(max(e.ordinal), 0) FROM public.episodes e WHERE e.work_id = p_work_id)
          + row_number() OVER (PARTITION BY m.kind ORDER BY m.season_number, m.episode_number)
        END AS ordinal
      FROM public.catalog_match_episodes(p_work_id, p_payload) m
      LEFT JOIN public.segments g
        ON g.work_id = p_work_id AND g.season_number = m.season_number
        AND COALESCE(g.part_number, 0) = COALESCE(m.part_number, 0)
      WHERE m.episode_id IS NULL
    ), inserted AS (
      INSERT INTO public.episodes
        (id, work_id, segment_id, kind, season_number, episode_number, ordinal, air_date, runtime_minutes)
      SELECT a.id, p_work_id, a.segment_id, a.kind, a.season_number, a.episode_number, a.ordinal, a.air_date, a.runtime_minutes
      FROM added a
    )
    INSERT INTO public.external_mappings
      (entity_type, episode_id, provider, external_kind, external_id, source, fetched_at, refresh_due_at)
    SELECT 'episode', a.id, 'tmdb', 'episode', a.external_id, 'tmdb_api', v_fetched_at, v_due_at
    FROM added a WHERE a.external_id IS NOT NULL;
  ELSE
    -- After the mappings above, so a new TMDB ID alone is not a difference.
    WITH sent AS (
      SELECT p.external_id, p.kind, p.season_number, p.part_number, p.episode_number
      FROM public.catalog_payload_episodes(p_payload) p
    ), stored AS (
      SELECT m.external_id, e.kind, e.season_number, g.part_number, e.episode_number
      FROM public.episodes e
      LEFT JOIN public.segments g ON g.id = e.segment_id
      LEFT JOIN public.external_mappings m
        ON m.episode_id = e.id AND m.provider = 'tmdb' AND m.external_kind = 'episode'
      WHERE e.work_id = p_work_id AND (m.id IS NOT NULL OR e.kind = 'film')
    )
    SELECT EXISTS ((TABLE sent EXCEPT TABLE stored) UNION ALL (TABLE stored EXCEPT TABLE sent))
    INTO v_differs;
  END IF;

  IF v_differs THEN
    PERFORM public.catalog_open_issue(p_work_id, 'locked_difference', true);
  ELSE
    UPDATE public.catalog_refresh_issues i SET resolved_at = now()
    WHERE i.work_id = p_work_id AND i.resolved_at IS NULL;
  END IF;

  RETURN v_differs;
END;
$$;

-- ---------------------------------------------------------------------------
-- 6. What the service role calls. Argument names are part of the contract.
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.catalog_lock_title(p_payload jsonb)
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT pg_advisory_xact_lock(hashtextextended(
    'catalog:' || (p_payload ->> 'external_kind') || ':' || (p_payload ->> 'external_id'), 0))
$$;

-- Imports a title, or refreshes it when it is due. A known title that TMDB
-- renumbered is left as it is, with an issue for Philippe.
CREATE FUNCTION public.catalog_import_work(payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_work_id uuid;
  v_due boolean;
  v_created boolean;
  v_differs boolean;
BEGIN
  PERFORM public.catalog_check_payload(payload);
  PERFORM public.catalog_lock_title(payload);

  -- Locked against the purge, and against a change of the structure lock.
  SELECT m.work_id, m.fetched_at < (payload ->> 'fetched_at')::timestamptz AND (
      m.refresh_due_at <= now()
      OR COALESCE(w.airing, false) AND m.fetched_at < now() - interval '24 hours'
    )
  INTO v_work_id, v_due
  FROM public.external_mappings m
  JOIN public.works w ON w.id = m.work_id
  WHERE m.provider = 'tmdb'
    AND m.external_kind = payload ->> 'external_kind'
    AND m.external_id = payload ->> 'external_id'
  FOR UPDATE OF m FOR NO KEY UPDATE OF w;
  v_created := NOT FOUND;

  IF v_created THEN
    INSERT INTO public.works (kind, title)
    VALUES (payload -> 'work' ->> 'kind', payload -> 'work' ->> 'title')
    RETURNING id INTO v_work_id;
  ELSIF NOT v_due THEN
    RETURN jsonb_build_object('work_id', v_work_id, 'created', false);
  END IF;

  -- A locked work is written whatever its structure: it is not touched.
  IF public.catalog_is_renumbered(v_work_id, payload)
    AND NOT EXISTS (SELECT 1 FROM public.works w WHERE w.id = v_work_id AND w.structure_locked_at IS NOT NULL)
  THEN
    IF v_created THEN
      RAISE EXCEPTION 'catalog_renumbered: part of this title belongs to another work'
        USING ERRCODE = 'check_violation';
    END IF;
    PERFORM public.catalog_open_issue(v_work_id, 'renumbered', false);
    RETURN jsonb_build_object('work_id', v_work_id, 'created', false, 'renumbered', true);
  END IF;

  v_differs := public.catalog_write_work(v_work_id, payload);
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'work_id', v_work_id, 'created', v_created, 'locked_difference', v_differs));
END;
$$;

-- By hand, for a purged work: gives it back its TMDB title, and its history.
CREATE FUNCTION public.catalog_relink_work(work_id uuid, payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_work_id ALIAS FOR $1;
  v_kind text;
  v_locked boolean;
  v_differs boolean;
BEGIN
  PERFORM public.catalog_check_payload(payload);
  PERFORM public.catalog_lock_title(payload);

  SELECT w.kind, w.structure_locked_at IS NOT NULL INTO v_kind, v_locked
  FROM public.works w WHERE w.id = v_work_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'work_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF v_kind <> payload -> 'work' ->> 'kind' THEN
    RAISE EXCEPTION 'catalog_payload_invalid: kind of the work' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.external_mappings m
    WHERE m.provider = 'tmdb' AND (
      m.work_id = v_work_id
      OR m.external_kind = payload ->> 'external_kind' AND m.external_id = payload ->> 'external_id'
    )
  ) THEN
    RAISE EXCEPTION 'catalog_already_linked: the work has a TMDB title, or the title has a work'
      USING ERRCODE = 'unique_violation';
  END IF;
  IF NOT v_locked AND public.catalog_is_renumbered(v_work_id, payload) THEN
    RAISE EXCEPTION 'catalog_renumbered: the stored structure does not match'
      USING ERRCODE = 'check_violation';
  END IF;

  v_differs := public.catalog_write_work(v_work_id, payload);
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'work_id', v_work_id, 'created', false, 'locked_difference', v_differs));
END;
$$;

-- NULL for an unknown or purged work.
CREATE FUNCTION public.catalog_work_ref(work_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT jsonb_build_object(
    'provider', m.provider, 'external_kind', m.external_kind, 'external_id', m.external_id,
    'fetched_at', m.fetched_at, 'airing', COALESCE(w.airing, false))
  FROM public.external_mappings m
  JOIN public.works w ON w.id = m.work_id
  WHERE w.id = $1 AND m.provider = 'tmdb'
$$;

-- Works that already have an open issue come last.
CREATE FUNCTION public.catalog_due_works("limit" integer)
RETURNS TABLE (work_id uuid, external_kind text, external_id text, refresh_due_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT m.work_id, m.external_kind, m.external_id, m.refresh_due_at
  FROM public.external_mappings m
  LEFT JOIN public.catalog_refresh_issues i ON i.work_id = m.work_id AND i.resolved_at IS NULL
  WHERE m.provider = 'tmdb' AND m.entity_type = 'work' AND m.refresh_due_at <= now()
  ORDER BY i.id IS NOT NULL, m.refresh_due_at, m.work_id
  LIMIT $1
$$;

-- For a refresh that could not be written. refresh_due_at is what the caller
-- read in catalog_due_works: if it changed, someone refreshed the work since.
CREATE FUNCTION public.catalog_record_issue(work_id uuid, reason text, refresh_due_at timestamptz)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF ($2 IN ('renumbered', 'not_found', 'upstream')) IS NOT TRUE THEN
    RAISE EXCEPTION 'catalog_reason_invalid' USING ERRCODE = 'invalid_parameter_value';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.external_mappings m
    WHERE m.work_id = $1 AND m.provider = 'tmdb' AND m.refresh_due_at = $3
  ) THEN
    PERFORM public.catalog_open_issue($1, $2, false);
  END IF;
END;
$$;

CREATE FUNCTION public.catalog_open_issues()
RETURNS TABLE (work_id uuid, reason text, refresh_due_at timestamptz, purge_at timestamptz, detected_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT i.work_id, i.reason, i.refresh_due_at, i.purge_at, i.detected_at
  FROM public.catalog_refresh_issues i
  WHERE i.resolved_at IS NULL
  ORDER BY i.purge_at, i.work_id
$$;

-- Removes what TMDB no longer allows Tied to keep, and returns how many works
-- lost their title. Tied IDs, numbers, ordinals and everything recorded stay.
CREATE FUNCTION public.catalog_purge_expired()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_work_ids uuid[];
  v_episode_ids uuid[];
BEGIN
  -- Waits for an import in progress, and then sees its new date.
  SELECT COALESCE(array_agg(expired.work_id) FILTER (WHERE expired.work_id IS NOT NULL), '{}'),
    COALESCE(array_agg(expired.episode_id) FILTER (WHERE expired.episode_id IS NOT NULL), '{}')
  INTO v_work_ids, v_episode_ids
  FROM (
    SELECT m.work_id, m.episode_id FROM public.external_mappings m
    WHERE m.provider = 'tmdb' AND public.catalog_purge_at(m.fetched_at) <= now()
    ORDER BY m.entity_type DESC, m.id
    FOR UPDATE
  ) expired;

  UPDATE public.works w SET title = '?', title_fr = NULL, original_title = NULL,
    first_date = NULL, poster_path = NULL, airing = NULL
  WHERE w.id = ANY (v_work_ids);

  -- Seasons and episodes are never dated later than their work. One that TMDB
  -- dropped expires alone, in a work that is still refreshed.
  UPDATE public.episodes e SET air_date = NULL, runtime_minutes = NULL
  WHERE num_nonnulls(e.air_date, e.runtime_minutes) > 0 AND (
    e.work_id = ANY (v_work_ids)
    OR e.id = ANY (v_episode_ids)
  );

  DELETE FROM public.external_mappings m
  WHERE m.provider = 'tmdb' AND public.catalog_purge_at(m.fetched_at) <= now();

  RETURN cardinality(v_work_ids);
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.catalog_import_work(jsonb),
  public.catalog_relink_work(uuid, jsonb),
  public.catalog_work_ref(uuid),
  public.catalog_due_works(integer),
  public.catalog_record_issue(uuid, text, timestamptz),
  public.catalog_open_issues(),
  public.catalog_purge_expired()
TO service_role;
