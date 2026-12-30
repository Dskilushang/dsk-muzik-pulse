BEGIN;

-- The live admin, moderator and finance pages call this RPC after login.
CREATE OR REPLACE FUNCTION public.dsk_current_roles()
RETURNS text[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $dsk_roles$
  SELECT COALESCE(
    array_agg(ur.role ORDER BY ur.role),
    ARRAY[]::text[]
  )
  FROM public.user_roles ur
  WHERE ur.user_id = (SELECT auth.uid());
$dsk_roles$;

REVOKE ALL ON FUNCTION public.dsk_current_roles() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dsk_current_roles() TO authenticated;

-- The trigger runs as the invoking user. Its role check must use the
-- private helper explicitly granted to authenticated, not the service-only
-- public.has_role facade.
CREATE OR REPLACE FUNCTION public.prevent_artist_status_escalation()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $dsk_artist_guard$
BEGIN
  IF OLD.user_id = (SELECT auth.uid())
     AND NEW.publication_status IS DISTINCT FROM OLD.publication_status
     AND NOT private.has_role('admin') THEN
    RAISE EXCEPTION 'Only an administrator can change artist publication status'
      USING errcode = '42501';
  END IF;
  RETURN NEW;
END;
$dsk_artist_guard$;

COMMIT;
