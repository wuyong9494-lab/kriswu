-- Run once in the isolated CloudBase PostgreSQL test environment, as schema owner.
-- Never replace or migrate the existing sample table. A collision must abort.
BEGIN;
CREATE TABLE public.hours_wx_collect (
  task text PRIMARY KEY CHECK (task ~ '^[a-f0-9]{32}$'),
  owner text NOT NULL CHECK (owner ~ '^[a-f0-9]{64}$'),
  revision integer NOT NULL CHECK (revision > 0),
  deadline bigint NOT NULL CHECK (deadline > 0),
  tombstone boolean NOT NULL,
  snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot) = 'object')
);
CREATE INDEX hours_wx_collect_expiry ON public.hours_wx_collect(deadline);
CREATE INDEX hours_wx_collect_active ON public.hours_wx_collect(owner) WHERE NOT tombstone;
ALTER TABLE public.hours_wx_collect ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.hours_wx_collect FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE (revision, deadline, tombstone, snapshot)
  ON public.hours_wx_collect TO service_role;
CREATE POLICY hours_wx_collect_service ON public.hours_wx_collect TO service_role USING (true) WITH CHECK (true);

-- Serialize concurrent creations by the same organizer. Empty tombstones protect
-- deleted invitations against delayed create requests through the retention window.
CREATE FUNCTION public.hours_wx_collect_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  cutoff bigint := floor(extract(epoch FROM clock_timestamp()))::bigint - 2592000;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.revision <> 1 OR NEW.tombstone OR NEW.deadline <= cutoff THEN
      RAISE EXCEPTION 'invalid initial state' USING ERRCODE = '23514';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('hours_wx_collect'), hashtext(NEW.owner));
  ELSIF OLD.tombstone OR OLD.deadline <= cutoff OR NEW.deadline < OLD.deadline
      OR NEW.revision <> OLD.revision + 1 OR NEW.task <> OLD.task OR NEW.owner <> OLD.owner THEN
    RAISE EXCEPTION 'stale task' USING ERRCODE = '23505';
  END IF;
  DELETE FROM public.hours_wx_collect WHERE deadline <= cutoff;
  IF TG_OP = 'INSERT' AND
      (SELECT count(*) FROM public.hours_wx_collect WHERE owner = NEW.owner AND NOT tombstone) >= 24 THEN
    RAISE EXCEPTION 'task limit reached' USING ERRCODE = '23505';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.hours_wx_collect_guard() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER hours_wx_collect_before_write BEFORE INSERT OR UPDATE ON public.hours_wx_collect
  FOR EACH ROW EXECUTE FUNCTION public.hours_wx_collect_guard();
COMMIT;
-- Reads exclude expired rows even when idle. For physical cleanup during idle
-- periods the database owner can also schedule this same indexed operation:
-- DELETE FROM public.hours_wx_collect WHERE deadline <= floor(extract(epoch FROM now()))::bigint - 2592000;
