BEGIN;

CREATE OR REPLACE FUNCTION public.dsk_moderate_artist(
  p_id uuid,
  p_status text,
  p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $dsk_moderate_artist$
BEGIN
  IF auth.uid() IS NULL OR NOT private.has_role('admin') THEN
    RAISE EXCEPTION 'Admin requis' USING errcode = '42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('published','rejected','suspended') THEN
    RAISE EXCEPTION 'Statut invalide' USING errcode = '22023';
  END IF;
  IF p_status IN ('rejected','suspended')
     AND nullif(trim(coalesce(p_reason,'')),'') IS NULL THEN
    RAISE EXCEPTION 'Motif requis' USING errcode = '22023';
  END IF;
  PERFORM set_config('dsk.audit_reason',left(coalesce(p_reason,''),500),true);
  UPDATE public.artist_profiles SET publication_status=p_status WHERE id=p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Artiste introuvable' USING errcode = 'P0002';
  END IF;
END;
$dsk_moderate_artist$;

CREATE OR REPLACE FUNCTION public.dsk_moderate_media(
  p_id uuid,
  p_status text,
  p_reason text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $dsk_moderate_media$
BEGIN
  IF auth.uid() IS NULL OR NOT (private.has_role('admin') OR private.has_role('moderator')) THEN
    RAISE EXCEPTION 'Modération requise' USING errcode = '42501';
  END IF;
  IF p_status IS NULL OR p_status NOT IN ('approved','rejected','suspended') THEN
    RAISE EXCEPTION 'Statut invalide' USING errcode = '22023';
  END IF;
  IF p_status IN ('rejected','suspended')
     AND nullif(trim(coalesce(p_reason,'')),'') IS NULL THEN
    RAISE EXCEPTION 'Motif requis' USING errcode = '22023';
  END IF;
  PERFORM set_config('dsk.audit_reason',left(coalesce(p_reason,''),500),true);
  UPDATE public.media_items SET publication_status=p_status WHERE id=p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Œuvre introuvable' USING errcode = 'P0002';
  END IF;
END;
$dsk_moderate_media$;

CREATE OR REPLACE FUNCTION public.confirm_payment_manual(
  p_payment uuid,
  p_reference text,
  p_amount bigint,
  p_currency text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $dsk_confirm_payment$
DECLARE
  v public.payment_transactions;
  v_subscription uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT (private.has_role('admin') OR private.has_role('finance')) THEN
    RAISE EXCEPTION 'Finance/admin requis' USING errcode = '42501';
  END IF;
  IF nullif(trim(coalesce(p_reference,'')),'') IS NULL OR length(p_reference)>200 THEN
    RAISE EXCEPTION 'Référence obligatoire' USING errcode = '22023';
  END IF;
  IF p_amount IS NULL OR p_amount<=0 OR p_currency IS DISTINCT FROM 'AOA' THEN
    RAISE EXCEPTION 'Montant/devise invalides' USING errcode = '22023';
  END IF;
  p_reference:=trim(p_reference);
  SELECT * INTO v FROM public.payment_transactions WHERE id=p_payment FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Paiement introuvable' USING errcode = 'P0002';
  END IF;
  IF v.amount_minor<>p_amount OR v.currency_code<>p_currency THEN
    RAISE EXCEPTION 'Montant/devise non concordants' USING errcode = '22023';
  END IF;
  IF v.status='confirmed' AND v.provider_reference=p_reference THEN
    RETURN v.subscription_id;
  END IF;
  IF v.status<>'pending' THEN
    RAISE EXCEPTION 'État incompatible' USING errcode = '23505';
  END IF;
  IF v.plan_id IS NULL THEN
    RAISE EXCEPTION 'Plan historique non relié : réconciliation manuelle' USING errcode = '22023';
  END IF;
  PERFORM set_config('dsk.audit_reason','confirmation manuelle : référence vérifiée',true);
  v_subscription:=public.dsk_activate_subscription(v.user_id,v.plan_id);
  UPDATE public.payment_transactions
  SET provider_reference=p_reference,status='confirmed',confirmed_at=now(),subscription_id=v_subscription
  WHERE id=p_payment;
  RETURN v_subscription;
END;
$dsk_confirm_payment$;

REVOKE ALL ON FUNCTION public.dsk_moderate_artist(uuid,text,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.dsk_moderate_media(uuid,text,text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.confirm_payment_manual(uuid,text,bigint,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dsk_moderate_artist(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.dsk_moderate_media(uuid,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_payment_manual(uuid,text,bigint,text) TO authenticated;

COMMIT;
