BEGIN;

-- Fail closed: if a public table cannot have RLS enabled, abort its DDL.
CREATE OR REPLACE FUNCTION public.rls_auto_enable()
RETURNS event_trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $dsk_rls$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_catalog.pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
    IF cmd.schema_name = 'public' THEN
      SELECT c.relname
        INTO tbl
        FROM pg_catalog.pg_class c
       WHERE c.oid = cmd.objid;

      IF tbl IS NULL THEN
        RAISE EXCEPTION 'Unable to identify newly created public table'
          USING errcode = 'P0001';
      END IF;

      EXECUTE format(
        'ALTER TABLE %I.%I ENABLE ROW LEVEL SECURITY',
        cmd.schema_name,
        tbl
      );
      RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
    END IF;
  END LOOP;
END;
$dsk_rls$;

COMMIT;
