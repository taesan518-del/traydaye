import { admin, callerFrom, clientKey, json, logFailure, readBody } from '../_shared/http.ts';

// The only way to create a TrayDaye account (docs/data-model.md, cohort_invites > Redemption).
//
// Actions:
//   check    (signed out)  { code }          -> { status: valid | invalid_invite }
//   start    (signed out)  { code, email }
//            -> { status: started, email: sent | recently_sent | wait | client } | { status: invalid_invite }
//            A new email becomes an unconfirmed, invited Auth user, and Auth's invite email carries
//            the one-time code. Entering that code is what confirms the email (Codex finding 4).
//            The invite and the email are reserved in the database before Auth is contacted, so
//            overlapping starts send one email a minute per address, and each invite holds at most
//            one unconfirmed user. A corrected address takes over at once. `wait` means this
//            address had a code under a minute ago that no longer works. `client` means the email already has a confirmed account, so the app
//            asks Auth for the normal sign-in code. Users that never join are removed after an hour.
//   preview  (signed in)   { code }
//            -> { status: valid, display_name } | { status: invalid_invite | account_deleting | already_member }
//   complete (signed in)   { code, app_version, platform }
//            -> { status: redeemed | already_member | invalid_invite | email_unverified
//                         | invalid_client | account_deleting }
//            A frozen account never gets a display name back (Codex finding 1).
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

type Check =
  | { status: 'valid'; display_name: string }
  | { status: 'invalid_invite' | 'rate_limited' | 'account_deleting' | 'already_member' }
  | { status: 'no_account' | 'email_unverified' };

type Prepared =
  | { status: 'ok'; send: 'invite'; send_id: string }
  | { status: 'ok'; send: 'client' | 'none' | 'wait' }
  | { status: 'invalid_invite' | 'rate_limited' };

type Bound = { status: 'ok' | 'superseded' | 'invalid_invite' };

/** Auth answered that it failed. After a timeout or lost connection the email may still have gone. */
function definitelyNotSent(status: number | undefined): boolean {
  return status !== undefined && status >= 400 && ![408, 502, 503, 504].includes(status);
}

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

        const { data: prepared, error: prepareError } = await admin.rpc('prepare_signup', {
          p_client_key: key,
          p_code: code,
          p_email: email,
        });
        if (prepareError) throw prepareError;
        const plan = prepared as Prepared;
        if (plan.status === 'rate_limited') return rateLimited();
        if (plan.status !== 'ok') return json(200, { status: 'invalid_invite' });
        if (plan.send === 'client') return json(200, { status: 'started', email: 'client' });
        if (plan.send === 'none') return json(200, { status: 'started', email: 'recently_sent' });
        if (plan.send === 'wait') return json(200, { status: 'started', email: 'wait' });

        // The user stays unconfirmed until they enter the code from this email.
        const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email);
        if (inviteError?.code === 'email_exists') {
          // Confirmed between prepare_signup and here.
          return json(200, { status: 'started', email: 'client' });
        }
        if (inviteError || !invited.user) {
          logFailure('invite_user', inviteError);
          // Otherwise the reservation runs out by itself after a minute.
          if (definitelyNotSent(inviteError?.status)) {
            const { error } = await admin.rpc('release_signup_send', { p_send_id: plan.send_id });
            if (error) logFailure('release_send', error);
          }
          return json(500, { error: 'server_error' });
        }
        const { data: bound, error: bindError } = await admin.rpc('bind_signup', {
          p_code: code,
          p_user_id: invited.user.id,
        });
        if (bindError) throw bindError;
        const { status } = bound as Bound;
        if (status === 'invalid_invite') return json(200, { status });
        // Another address took the invite over while this email was being sent.
        if (status === 'superseded') return json(200, { status: 'started', email: 'wait' });
        return json(200, { status: 'started', email: 'sent' });
      }

      case 'preview': {
        const caller = await callerFrom(req);
        if (!caller) return json(401, { error: 'unauthorized' });
        const { data, error } = await admin.rpc('preview_invite_for', {
          p_client_key: key,
          p_user_id: caller.id,
          p_code: code,
        });
        if (error) throw error;
        const check = data as Check;
        if (check.status === 'rate_limited') return rateLimited();
        // Removed since Auth checked the token.
        if (check.status === 'no_account' || check.status === 'email_unverified') {
          return json(401, { error: 'unauthorized' });
        }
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
