
begin;
create index if not exists dsk_audit_actor_idx on public.admin_audit_logs(actor_user_id);
create index if not exists dsk_media_submitter_idx on public.media_items(submitted_by);
create index if not exists dsk_payment_subscription_idx on public.payment_transactions(subscription_id);
create index if not exists dsk_campaign_creator_idx on public.promotion_campaigns(created_by);
create index if not exists dsk_subscription_plan_idx on public.subscriptions(plan_id);
create index if not exists dsk_tip_sender_idx on public.tips(sender_user_id);
commit;
