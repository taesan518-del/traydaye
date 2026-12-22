import { admin, callerFrom, clientKey, json, logFailure, readBody } from '../_shared/http.ts';

// The only way to create a TrayDaye account (docs/data-model.md, cohort_invites > Redemption).
//
// Actions:
//   check    (signed out)  { code }          -> { status: valid | invalid_invite }
//   start    (signed out)  { code, email }   -> { status: started | invalid_invite }
//            Creates the Auth user for the email if it doesn't exist yet (idempotent). The app then
//            asks Auth to email a one-time code, and only that code gives a session. The user has
//            no access to pilot data until `complete`; Auth users that never complete are removed
//            after an hour.
//   preview  (signed in)   { code }          -> { status: valid | invalid_invite, display_name? }
//   complete (signed in)   { code, app_version, platform }
//            -> { status: redeemed | already_member | invalid_invite | email_unverified | invalid_client }
//            Consumes the invite and creates the profile and sign_up event in one transaction.
//
// Missing, used and expired codes all give invalid_invite.
//
// Every action goes through check_invite, which allows 30 failed guesses per client (a keyed hash
// of the caller's IP) per 15 minutes. While a client is limited, every action answers
// { status: rate_limited } with HTTP 429, whatever the code.

const MAX_CODE_LENGTH = 32;
const MAX_EMAIL_LENGTH = 254;
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type Check = { status: 'valid'; display_name: string } | { status: 'invalid_invite' | 'rate_limited' };

async function checkInvite(key: string, code: string): Promise<Check> {
  const { data, error } = await admin.rpc('check_invite', { p_client_key: key, p_code: code });
  if (error) throw error;
  return data as Check;
}

const rateLimited = () => json(429, { status: 'rate_limited' });

function text(value: unknown, maxLength: number): string | null {
  return typeof value === 'string' && value.length > 0 && value.length <= maxLength ? value : null;
}

Deno.serve(async (req) => {
  const body = await readBody(req);
  if (!body) return json(400, { error: 'bad_request' });

  const code = text(body.code, MAX_CODE_LENGTH);
  if (!code) return json(400, { error: 'bad_request' });

  try {
    const key = await clientKey(req);
    switch (body.action) {
      case 'check': {
        const check = await checkInvite(key, code);
        if (check.status === 'rate_limited') return rateLimited();
        return json(200, { status: check.status });
      }

      case 'start': {
        const rawEmail = text(body.email, MAX_EMAIL_LENGTH);
        const email = rawEmail?.trim().toLowerCase();
        if (!email || !EMAIL_PATTERN.test(email)) return json(400, { error: 'bad_request' });

        const check = await checkInvite(key, code);
        if (check.status === 'rate_limited') return rateLimited();
        if (check.status !== 'valid') return json(200, { status: 'invalid_invite' });

        // Created as confirmed because public sign-up is off, and Auth won't email a code to an
        // unconfirmed user then. Nobody has a password, so the only way to get a session for this
        // user is the emailed one-time code: holding a session still proves the email.
        const { error } = await admin.auth.admin.createUser({ email, email_confirm: true });
        // An existing user is fine: the same answer either way, so this doesn't reveal accounts.
        if (error && error.code !== 'email_exists') {
          logFailure('create_user', error);
          return json(500, { error: 'server_error' });
        }
        return json(200, { status: 'started' });
      }

      case 'preview': {
        const caller = await callerFrom(req);
        if (!caller) return json(401, { error: 'unauthorized' });
        const check = await checkInvite(key, code);
        if (check.status === 'rate_limited') return rateLimited();
        return json(200, check);
      }

      case 'complete': {
        const caller = await callerFrom(req);
        if (!caller) return json(401, { error: 'unauthorized' });
        // Counts a guess and applies the limit. An invalid result still goes to redeem_invite, which
        // answers already_member for someone who has joined and invalid_invite otherwise.
        const check = await checkInvite(key, code);
        if (check.status === 'rate_limited') return rateLimited();
        const appVersion = text(body.app_version, 32);
        const platform = text(body.platform, 16);
        const { data, error } = await admin.rpc('redeem_invite', {
          p_user_id: caller.id,
          p_code: code,
          p_app_version: appVersion,
          p_platform: platform,
        });
        if (error) throw error;
        return json(200, data as Record<string, unknown>);
      }

      default:
        return json(400, { error: 'bad_request' });
    }
  } catch (error) {
    logFailure(String(body.action), error);
    return json(500, { error: 'server_error' });
  }
});
