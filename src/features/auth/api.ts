import Constants from 'expo-constants';
import { FunctionsHttpError } from '@supabase/supabase-js';
import { Platform } from 'react-native';

import { supabase } from '@/lib/supabase';

// Calls to the join and delete-account Edge Functions and to Supabase Auth.
// Business outcomes come back as a status; network and server failures throw.

/**
 * `recently_sent`: a code went to this address under a minute ago, and still works.
 * `address_limit`: the address had several this hour. The latest one still works.
 * `network_limit`: too many requests from this network this hour.
 * `wait`: a member was sent a code under a minute ago.
 * `busy`: Auth, which sends members' codes, is refusing this network for a few minutes.
 */
export type CodeResult = 'sent' | 'recently_sent' | 'address_limit' | 'network_limit' | 'wait' | 'busy' | 'invalid_email';

const SERVER_ANSWERS = ['sent', 'recently_sent', 'address_limit', 'network_limit'] as const;

/**
 * Signed out: emails a 6-digit code, for new and returning members alike. A new address becomes an
 * unconfirmed account until the code is entered, and the server sends its first code. An address
 * that already has an account gets Auth's normal sign-in code.
 */
export async function requestCode(email: string): Promise<CodeResult> {
  const { data, error } = await supabase.functions.invoke<{ email?: string }>('join', {
    body: { action: 'start', email },
  });
  if (error) {
    if (httpStatus(error) === 400) return 'invalid_email';
    throw error;
  }
  const answer = SERVER_ANSWERS.find((known) => known === data?.email);
  if (answer) return answer;
  if (data?.email !== 'client') throw new Error('join returned no answer');

  // Public sign-up is off: Auth never creates users here. Only join can.
  const { error: codeError } = await supabase.auth.signInWithOtp({ email, options: { shouldCreateUser: false } });
  if (!codeError) return 'sent';
  if (codeError.code === 'over_email_send_rate_limit') return 'wait';
  if (codeError.code === 'over_request_rate_limit') return 'busy';
  throw codeError;
}

function httpStatus(error: unknown): number | null {
  if (!(error instanceof FunctionsHttpError)) return null;
  // On React Native the context is fetch's response, which isn't always the global Response
  // class, so read the status without instanceof.
  const status = (error.context as { status?: unknown } | null)?.status;
  return typeof status === 'number' ? status : null;
}

/** Auth stopped checking codes from this network for a few minutes. The code itself may be right. */
export class TooManyTriesError extends Error {
  constructor() {
    super('Too many codes were tried from this network');
    this.name = 'TooManyTriesError';
  }
}

/** Returns false if the code is wrong or expired. */
export async function verifyCode(email: string, token: string): Promise<boolean> {
  const { data, error } = await supabase.auth.verifyOtp({ email, token, type: 'email' });
  if (error) {
    if (error.status === 429) throw new TooManyTriesError();
    if (error.status && error.status >= 400 && error.status < 500) return false;
    throw error;
  }
  return Boolean(data.session);
}

const JOIN_RESULTS = [
  'joined',
  'already_member',
  'invalid_name',
  'invalid_username',
  'username_taken',
  'email_unverified',
  'invalid_client',
  'account_deleting',
] as const;
export type JoinResult = (typeof JOIN_RESULTS)[number];

export type Names = { firstName: string; lastName: string; username: string };

/** Signed in: creates the profile, or adds the names missing from one made with an invite. */
export async function joinTrayDaye(names: Names): Promise<JoinResult> {
  const { data, error } = await supabase.functions.invoke<{ status?: JoinResult }>('join', {
    body: {
      action: 'complete',
      first_name: names.firstName,
      last_name: names.lastName,
      username: names.username,
      app_version: Constants.expoConfig?.version ?? '',
      platform: Platform.OS,
    },
  });
  if (error) {
    // The account behind this session is gone, or the session is: signing in again is the way on.
    if (httpStatus(error) === 401) return 'email_unverified';
    throw error;
  }
  if (!data?.status || !JOIN_RESULTS.includes(data.status)) throw new Error('join returned no answer');
  return data.status;
}

/** Deletion may or may not have happened: the server didn't confirm the account is gone. */
export class DeletionUnconfirmedError extends Error {
  constructor() {
    super('Account deletion was not confirmed');
    this.name = 'DeletionUnconfirmedError';
  }
}

/**
 * Signed in: removes the account. Resolves, and clears the local session, only when the server
 * confirms the account is gone. Every other outcome, including a 401, throws
 * DeletionUnconfirmedError and leaves the user signed in so they can retry (Codex finding 3).
 */
export async function deleteAccount(): Promise<void> {
  let confirmed = false;
  try {
    const { data, error } = await supabase.functions.invoke<{ status?: string }>('delete-account', {
      body: {},
    });
    confirmed = !error && data?.status === 'deleted';
  } catch {
    confirmed = false;
  }
  if (!confirmed) throw new DeletionUnconfirmedError();
  await supabase.auth.signOut({ scope: 'local' });
}

export type AccountState = 'member' | 'deleting' | 'none';

/** Signed in: whether this account is a member, being deleted, or has not joined yet. */
export async function fetchAccountState(): Promise<AccountState> {
  const { data, error } = await supabase.rpc('account_state');
  if (error) throw error;
  return data === 'member' || data === 'deleting' ? data : 'none';
}
