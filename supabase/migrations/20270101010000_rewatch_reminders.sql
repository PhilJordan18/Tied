-- #25: the titles a person pins as "À revoir", to watch again some day.
--
-- A pin is a note to oneself: no viewing, no status, no progress, and nothing else reads it.
-- No date either: the list is shown by name.
-- To undo by hand: drop the three functions, then the table. The pins are lost.

CREATE TABLE public.rewatch_reminders (
  member_id uuid NOT NULL REFERENCES public.profiles (id) ON DELETE RESTRICT,
  work_id uuid NOT NULL REFERENCES public.works (id) ON DELETE RESTRICT,
  PRIMARY KEY (member_id, work_id)
);
ALTER TABLE public.rewatch_reminders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.rewatch_reminders FROM PUBLIC, anon, authenticated;

-- Pins a title, seen in Tied or not, in the person's list or not. Sent twice, one pin.
CREATE FUNCTION public.add_rewatch_reminder(p_work_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.works w WHERE w.id = p_work_id) THEN
    RAISE EXCEPTION 'work_unavailable' USING ERRCODE = 'invalid_parameter_value';
  END IF;

  INSERT INTO public.rewatch_reminders (member_id, work_id)
  VALUES (v_actor_id, p_work_id)
  ON CONFLICT DO NOTHING;
END;
$$;

-- False when the title was not pinned.
CREATE FUNCTION public.remove_rewatch_reminder(p_work_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  DELETE FROM public.rewatch_reminders r
  WHERE r.member_id = v_actor_id AND r.work_id = p_work_id;
  RETURN FOUND;
END;
$$;

-- The caller's pinned titles, or one of them. p_work_id: NULL for all.
CREATE FUNCTION public.list_rewatch_reminders(p_work_id uuid)
RETURNS TABLE (work_id uuid)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_actor_id uuid := public.require_actor_id();
BEGIN
  RETURN QUERY
  SELECT r.work_id FROM public.rewatch_reminders r
  WHERE r.member_id = v_actor_id
    AND (p_work_id IS NULL OR r.work_id = p_work_id)
  ORDER BY r.work_id;
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.add_rewatch_reminder(uuid),
  public.remove_rewatch_reminder(uuid),
  public.list_rewatch_reminders(uuid)
TO authenticated;
