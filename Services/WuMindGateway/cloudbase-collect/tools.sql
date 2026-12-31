-- Testing only. Enable DEPARTMENT_TOOLS=testing-v1 only after provisioning.
BEGIN;
CREATE TABLE public.department_tools_v1 (
 task uuid PRIMARY KEY,
 owner text NOT NULL CHECK (owner ~ '^[a-f0-9]{64}$'),
 revision integer NOT NULL CHECK (revision > 0),
 deadline bigint NOT NULL CHECK (deadline > 0 AND deadline < 1811520000),
 snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot)='object'
   AND jsonb_typeof(snapshot->'items')='array' AND jsonb_array_length(snapshot->'items')<=200
   AND (snapshot->'form'->>'id')=task::text AND (snapshot->'form'->>'deadline')::bigint=deadline)
);
CREATE INDEX department_tools_expiry ON public.department_tools_v1(deadline);
CREATE INDEX department_tools_owner ON public.department_tools_v1(owner);
ALTER TABLE public.department_tools_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.department_tools_v1 FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE (revision,snapshot) ON public.department_tools_v1 TO service_role;
CREATE POLICY department_tools_service ON public.department_tools_v1 TO service_role USING(true) WITH CHECK(true);
CREATE FUNCTION public.department_tools_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  stamp bigint := floor(extract(epoch FROM clock_timestamp()))::bigint;
BEGIN
  IF NEW.deadline<=stamp THEN RAISE EXCEPTION 'expired'; END IF;
  IF TG_OP='INSERT' THEN
    PERFORM pg_advisory_xact_lock(hashtext('department_tools_v1'),hashtext(NEW.owner));
    DELETE FROM public.department_tools_v1 WHERE deadline<=stamp-2592000;
    IF NEW.revision<>1 OR (SELECT count(*) FROM public.department_tools_v1 WHERE owner=NEW.owner AND deadline>stamp)>=24
       THEN RAISE EXCEPTION 'creation limit'; END IF;
  ELSIF OLD.snapshot->'form' IS DISTINCT FROM NEW.snapshot->'form' OR OLD.snapshot->>'closed'='true'
    OR NEW.revision<>OLD.revision+1 THEN RAISE EXCEPTION 'stale form'; END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.department_tools_guard() FROM PUBLIC, anon, authenticated, service_role;
CREATE TRIGGER department_tools_check BEFORE INSERT OR UPDATE ON public.department_tools_v1
  FOR EACH ROW EXECUTE FUNCTION public.department_tools_guard();
COMMIT;
-- Reads expire at 30 days. For physical cleanup even when no new forms are
-- created, the test environment owner should also schedule the following SQL.
-- DELETE FROM public.department_tools_v1 WHERE deadline<=floor(extract(epoch FROM now()))::bigint-2592000;
