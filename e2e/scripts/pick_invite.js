// Finds an unused local test invite from supabase/seed.sql by asking redeem-invite.
// Local stack only. Outputs: output.inviteCode
//
// Codes of deleted test accounts no longer exist, so checking one counts as a failed guess for
// the rate limit. Starting at a random code keeps that rare. If the limit is reached anyway,
// run `supabase db reset` (or wait 15 minutes).
const base = 'http://127.0.0.1:54321';
const alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
const total = 200;
const start = Math.floor(Math.random() * total);
let found = null;
for (let i = 0; i < total && found === null; i++) {
  const n = (start + i) % total;
  const code =
    'E2ETEST' +
    alphabet.charAt(Math.floor(n / 961) % 31) +
    alphabet.charAt(Math.floor(n / 31) % 31) +
    alphabet.charAt(n % 31);
  const response = http.post(base + '/functions/v1/redeem-invite', {
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ action: 'check', code: code }),
  });
  if (response.status === 429) {
    throw new Error('Invite checks are rate-limited. Run `supabase db reset` or wait 15 minutes.');
  }
  if (response.ok && json(response.body).status === 'valid') found = code;
}
if (found === null) throw new Error('No unused test invites left. Run `supabase db reset`.');
output.inviteCode = found;
