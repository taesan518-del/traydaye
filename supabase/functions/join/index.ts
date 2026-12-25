import { admin, callerFrom, json, logFailure, networkKey, readBody } from '../_shared/http.ts';
import { mustRelease, sendOutcome } from '../_shared/send.ts';

// The only way to create a TrayDaye account (docs/data-model.md, "Open sign-up slice").
//
// Actions:
//   start    (signed out)  { email } -> { status: started, email: sent | recently_sent | client
//                                                              | address_limit | network_limit | busy }
//            A new address becomes an unconfirmed, invited Auth user, and Auth's invite email carries
//            the 6-digit code. Entering that code is what confirms the address. The email is
//            reserved in the database before Auth is contacted, so overlapping starts send one a
//            minute per address. `client` means the address already has a confirmed account, so the
//            app asks Auth for the normal sign-in code. Auth's own public endpoint gives the same
//            answer to anyone who asks for a sign-in code. Accounts that never join are removed
//            after an hour. An address gets at most 6 emails an hour, and a network can ask
//            for 150 different addresses an hour, members' included (San, 25 Dec 2026).
//   complete (signed in)   { first_name, last_name, username, app_version, platform }
//            -> { status: joined | already_member | invalid_name | invalid_username | username_taken
//                         | email_unverified | invalid_client | account_deleting }
//            Creates the profile and the sign_up event in one transaction.

const MAX_EMAIL_LENGTH = 254;
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type Prepared = { send: 'invite'; send_id: string } | { send: 'client' | 'none' | 'address_limit' | 'network_limit' };

/** A string the database can judge, or null. */
function text(value: unknown, maxLength: number): string | null {
  return typeof value === 'string' && value.length <= maxLength ? value : null;
}

Deno.serve(async (req) => {
  const body = await readBody(req);
  if (!body) return json(400, { error: 'bad_request' });

  try {
    switch (body.action) {
      case 'start': {
        const email = text(body.email, MAX_EMAIL_LENGTH)?.trim().toLowerCase();
        if (!email || !EMAIL_PATTERN.test(email)) return json(400, { error: 'bad_request' });

        const { data, error } = await admin.rpc('prepare_signup', { p_email: email, p_network: await networkKey(req) });
        if (error) throw error;
        const plan = data as Prepared;
        if (plan.send === 'client') return json(200, { status: 'started', email: 'client' });
        if (plan.send === 'none') return json(200, { status: 'started', email: 'recently_sent' });
        if (plan.send !== 'invite') return json(200, { status: 'started', email: plan.send });

        const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email);
        const outcome = sendOutcome(inviteError, Boolean(invited?.user));
        if (mustRelease(outcome)) {
          // Nothing was sent: forget the hashed address now. An unknown outcome runs out by itself.
          const { error: releaseError } = await admin.rpc('release_signup_send', { p_send_id: plan.send_id });
          if (releaseError) logFailure('release_send', releaseError);
        }
        // Verified between prepare_signup and here.
        if (outcome === 'already_verified') return json(200, { status: 'started', email: 'client' });
        if (outcome === 'busy') {
          // Worth knowing about: the hosted hourly limit is too low (docs/before-launch.md).
          logFailure('invite_user', inviteError);
          return json(200, { status: 'started', email: 'busy' });
        }
        if (outcome !== 'sent') {
          logFailure('invite_user', inviteError);
          return json(500, { error: 'server_error' });
        }
        return json(200, { status: 'started', email: 'sent' });
      }

      case 'complete': {
        const caller = await callerFrom(req);
        if (!caller) return json(401, { error: 'unauthorized' });
        const { data, error } = await admin.rpc('join_traydaye', {
          p_user_id: caller.id,
          p_first_name: text(body.first_name, 200),
          p_last_name: text(body.last_name, 200),
          p_username: text(body.username, 200),
          p_app_version: text(body.app_version, 32),
          p_platform: text(body.platform, 16),
        });
        if (error) throw error;
        return json(200, data as Record<string, unknown>);
      }

      default:
        return json(400, { error: 'bad_request' });
    }
  } catch (error) {
    logFailure(body.action === 'start' ? 'start' : 'complete', error);
    return json(500, { error: 'server_error' });
  }
});
