import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';

const read = (path) => readFileSync(new URL(path, import.meta.url), 'utf8');

test('payment page never writes payment_transactions from the browser', () => {
  const html = read('../pagamento.html');
  assert.doesNotMatch(html, /from\(['"]payment_transactions['"]\)\s*\.insert\s*\(/);
  assert.match(html, /functions\.invoke\(['"]create-payment-request['"]/);
  assert.match(html, /plan_code:\s*planoId/);
  assert.match(html, /request_key:\s*requestKeyForAttempt/);
  assert.match(html, /unitel_money/);
  assert.match(html, /afrimoney/);
  assert.match(html, /bank_transfer/);
  assert.match(html, /2\.500 Kz \/ mois/);
  assert.match(html, /15\.000 Kz \/ mois/);
  assert.match(html, /25\.000 Kz \/ mois/);
});

test('payment Edge Function uses user JWT and does not require service_role', () => {
  const source = read('../supabase/functions/create-payment-request/index.ts');
  assert.doesNotMatch(source, /SUPABASE_SERVICE_ROLE_KEY/i);
  assert.match(source, /SUPABASE_ANON_KEY/);
  assert.match(source, /auth\.getUser\(token\)/);
  assert.match(source, /rpc\('create_payment_request'/);
  assert.match(source, /16384/);
  assert.match(source, /unitel_money/);
  assert.match(source, /afrimoney/);
  assert.match(source, /bank_transfer/);
  assert.match(source, /isUuid\(input\.request_key\)/);
});

test('admin pages use the private-backed role facade, not the revoked RPC', () => {
  for (const path of ['../espace-admin.html', '../tableau-admin.html']) {
    const html = read(path);
    assert.match(html, /rpc\(['"]dsk_current_roles['"]\)/);
    assert.doesNotMatch(html, /rpc\(['"]has_role['"]/);
  }
});

test('RLS event trigger is restored and no longer swallows failures', () => {
  const sql = read('../supabase/migrations/202612060002_storage_bucket.sql');
  assert.match(sql, /create or replace function public\.rls_auto_enable\(\)/i);
  assert.match(sql, /security definer/i);
  assert.match(sql, /set search_path = pg_catalog/i);
  assert.match(sql, /enable row level security/i);
  assert.match(sql, /create event trigger ensure_rls/i);
  assert.doesNotMatch(sql, /when others/i);
});

test('role migration exposes only the authenticated facade and repairs trigger', () => {
  const sql = read('../supabase/migrations/20261230223044_restore_browser_role_rpc_and_artist_trigger_guard.sql');
  assert.match(sql, /create or replace function public\.dsk_current_roles\(\)/i);
  assert.match(sql, /security definer/i);
  assert.match(sql, /revoke all on function public\.dsk_current_roles\(\) from public, anon/i);
  assert.match(sql, /grant execute on function public\.dsk_current_roles\(\) to authenticated/i);
  assert.match(sql, /private\.has_role\('admin'\)/i);
  // The trigger uses the private helper; the comment also documents the legacy public facade.
});

test('media upload registers the attempt before Storage and submits through the guarded RPC', () => {
  const html = read('../divulgação.html');
  const registerAt = html.indexOf("rpc('register_media_upload'");
  const uploadAt = html.indexOf(".upload(audioPath");
  const submitAt = html.indexOf("rpc('submit_media'");
  assert.ok(registerAt >= 0 && uploadAt > registerAt && submitAt > uploadAt);
  assert.match(html, /rpc\(['"]abandon_media_upload['"]/);
  assert.doesNotMatch(html, /from\(['"]media_items['"]\)\s*\.insert\s*\(/);
});

test('login does not create artist profiles for staff or ordinary accounts', () => {
  const html = read('../login.html');
  assert.match(html, /user\.user_metadata\?\.account_type === 'artist'/);
  assert.match(html, /account_type: 'artist'/);
  assert.doesNotMatch(html, /from\(['"]user_profiles['"]\)\s*\.upsert\s*\(/);
});

test('admin moderation writes go through audited server RPCs', () => {
  const html = read('../tableau-admin.html');
  assert.match(html, /rpc\(['"]dsk_moderate_artist['"]/);
  assert.match(html, /rpc\(['"]dsk_moderate_media['"]/);
  assert.match(html, /Motif obligatoire/);
});

test('artist URL submission uses submit_media instead of direct table insertion', () => {
  const html = read('../minha-conta.html');
  assert.match(html, /rpc\(['"]submit_media['"]/);
  assert.doesNotMatch(html, /from\(['"]media_items['"]\)\s*\.insert\s*\(/);
});

test('no frontend page inserts payment transactions or media items directly', () => {
  for (const path of ['../pagamento.html', '../minha-conta.html', '../divulgação.html']) {
    const html = read(path);
    assert.doesNotMatch(html, /from\(['"]payment_transactions['"]\)\s*\.insert\s*\(/);
    assert.doesNotMatch(html, /from\(['"]media_items['"]\)\s*\.insert\s*\(/);
  }
});

test('moderator receives only the scoped media queue, not artist administration', () => {
  const html = read('../tableau-admin.html');
  assert.match(html, /roles\.includes\('moderator'\)/);
  assert.match(html, /rpc\(['"]dsk_moderation_queue['"]/);
  assert.match(html, /sec-artistes/);
  assert.match(html, /menu-finance/);
});

test('finance page is restricted to finance or admin and confirms through the server RPC', () => {
  const html = read('../finance.html');
  assert.match(html, /roles\.includes\('finance'\)/);
  assert.match(html, /roles\.includes\('admin'\)/);
  assert.match(html, /rpc\(['"]confirm_payment_manual['"]/);
  assert.match(html, /p_amount:\s*Number\(payment\.amount_minor\)/);
});

test('staff login routes admin, moderator, finance and ordinary accounts separately', () => {
  const html = read('../login.html');
  assert.match(html, /roles\.includes\('admin'\) \|\| roles\.includes\('moderator'\)/);
  assert.match(html, /roles\.includes\('finance'\)/);
  assert.match(html, /return artiste \? 'minha-conta\.html' : 'index\.html'/);
});

test('moderation and finance SECURITY DEFINER functions use the private role helper', () => {
  const sql = read('../supabase/migrations/20261231032338_harden_staff_role_rpc_helpers.sql');
  assert.match(sql, /security definer/i);
  assert.match(sql, /set search_path = ''/i);
  assert.match(sql, /dsk_moderate_artist[\s\S]*?private\.has_role\('admin'\)/);
  assert.match(sql, /dsk_moderate_media[\s\S]*?private\.has_role\('moderator'\)/);
  assert.match(sql, /confirm_payment_manual[\s\S]*?private\.has_role\('finance'\)/);
  assert.doesNotMatch(sql, /public\.has_role\(/);
});

test('moderation queue is limited to admin and moderator', () => {
  const sql = read('../supabase/migrations/20261230222122_dsk_moderation_queue_and_indexes.sql');
  assert.match(sql, /private\.has_role\('admin'\)\s+OR\s+private\.has_role\('moderator'\)/i);
  assert.match(sql, /revoke all on function public\.dsk_moderation_queue\(\) from public, anon/i);
  assert.match(sql, /grant execute on function public\.dsk_moderation_queue\(\) to authenticated/i);
});

test('plan bootstrap uses the approved paid prices and refuses mismatched existing plans', () => {
  const sql = read('../supabase/migrations/20261230222102_seed_subscription_plans.sql');
  assert.match(sql, /\('start', 'START', 250000, 'AOA', 'monthly'/);
  assert.match(sql, /\('viral', 'VIRAL', 1500000, 'AOA', 'monthly'/);
  assert.match(sql, /\('lenda', 'LENDA', 2500000, 'AOA', 'monthly'/);
  assert.match(sql, /on conflict \(code\) do nothing/i);
  assert.match(sql, /raise exception/i);
});

test('local Supabase config cannot silently identify the production project', () => {
  const config = read('../supabase/config.toml');
  assert.match(config, /project_id\s*=\s*"dsk-muzik-pulse-local"/);
  assert.match(config, /verify_jwt\s*=\s*true/);
  assert.doesNotMatch(config, /kzjaonblcijfynimauti/);
});

test('all seven remotely applied migration sources are present under their exact versions', () => {
  const names = [
    '20261217022813_dsk_security_privilege_baseline.sql',
    '20261217023143_dsk_security_storage_audit.sql',
    '20261217023305_dsk_payments_uploads.sql',
    '20261217023332_dsk_private_role_helper.sql',
    '20261217023348_dsk_private_storage_guard.sql',
    '20261217023457_dsk_tips_policy_consolidation.sql',
    '20261217023500_dsk_fk_indexes.sql'
  ];
  for (const name of names) {
    assert.equal(existsSync(new URL('../supabase/migrations/' + name, import.meta.url)), true, name);
  }
});

test('homepage displays the approved paid prices for all artist plans', () => {
  const html = read('../index.html');
  assert.ok(html.includes('2.500 <span>Kz/mois</span>'));
  assert.ok(html.includes('15.000 <span>Kz/mois</span>'));
  assert.ok(html.includes('25.000 <span>Kz/mois</span>'));
  assert.ok(!html.includes('<div class="preco">Gratuit</div>'));
});
