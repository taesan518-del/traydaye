import Constants from 'expo-constants';
import { FunctionsHttpError } from '@supabase/supabase-js';
import { Platform } from 'react-native';

import { supabase } from '@/lib/supabase';

// Calls to the redeem-invite and delete-account Edge Functions and to Supabase Auth.
// Business outcomes come back as a status; network and server failures throw.

type RedeemStatus =
  | 'valid'
  | 'started'
  | 'redeemed'
  | 'already_member'
  | 'invalid_invite'
  | 'email_unverified'
  | 'invalid_client'
  | 'account_deleting'
  | 'rate_limited';

type RedeemResponse = {
  status: RedeemStatus;
  display_name?: string;
  /** For `start`: who sends the code, or why none is sent right now. */
  email?: 'sent' | 'recently_sent' | 'wait' | 'client';
};

function httpStatus(error: unknown): number | null {
  if (!(error instanceof FunctionsHttpError)) return null;
  // On React Native the context is fetch's response, which isn't always the global Response
  // class, so read the status without instanceof.
  const status = (error.context as { status?: unknown } | null)?.status;
  return typeof status === 'number' ? status : null;
}

async function redeemInvite(body: Record<string, string>): Promise<RedeemResponse> {
  const { data, error } = await supabase.functions.invoke<RedeemResponse>('redeem-invite', { body });
  // Too many failed invite guesses from this network: 30 per 15 minutes.
  if (httpStatus(error) === 429) return { status: 'rate_limited' };
  if (error || !data) throw error ?? new Error('redeem-invite returned no data');
  return data;
}

export type InviteCheck = 'valid' | 'invalid' | 'rate_limited';

function toInviteCheck(status: RedeemStatus, ok: RedeemStatus): InviteCheck {
  if (status === ok) return 'valid';
  return status === 'rate_limited' ? 'rate_limited' : 'invalid';
}

/** Signed out: is this invite code unused and unexpired? */
export async function checkInvite(code: string): Promise<InviteCheck> {
  const { status } = await redeemInvite({ action: 'check', code });
  return toInviteCheck(status, 'valid');
}

/** `wait`: this address had a code under a minute ago that no longer works. */
export type StartResult = 'sent' | 'recently_sent' | 'wait' | 'invalid' | 'rate_limited';

/**
 * Signed out, new member: registers the email against a valid invite and gets a one-time code
 * emailed. A new email is sent Auth's invite email by the server and stays unconfirmed until the
 * code is entered. An email that already has an account gets the normal sign-in code instead.
 */
export async function startSignUp(code: string, email: string): Promise<StartResult> {
  const response = await redeemInvite({ action: 'start', code, email });
  if (response.status === 'rate_limited') return 'rate_limited';
  if (response.status !== 'started') return 'invalid';
  if (response.email === 'recently_sent' || response.email === 'wait') return response.email;
  if (response.email === 'client') await sendCode(email);
  return 'sent';
}

/** Signed out, returning member. Returns false if there is no account for this email. */
export async function sendSignInCode(email: string): Promise<boolean> {
  try {
    await sendCode(email);
    return true;
  } catch (error) {
    if (isNoAccountError(error)) return false;
    throw error;
  }
}

async function sendCode(email: string): Promise<void> {
  // Public sign-up is off: Auth never creates users here. Only redeem-invite can.
  const { error } = await supabase.auth.signInWithOtp({ email, options: { shouldCreateUser: false } });
  if (error) throw error;
}

function isNoAccountError(error: unknown): boolean {
  const code = (error as { code?: string } | null)?.code;
  return code === 'otp_disabled' || code === 'signup_disabled' || code === 'user_not_found';
}

/** Returns false if the code is wrong or expired. */
export async function verifyCode(email: string, token: string): Promise<boolean> {
  const { data, error } = await supabase.auth.verifyOtp({ email, token, type: 'email' });
  if (error) {
    if (error.status && error.status >= 400 && error.status < 500) return false;
    throw error;
  }
  return Boolean(data.session);
}

export type InvitePreview =
  | { status: 'valid'; displayName: string }
  | { status: 'invalid' | 'rate_limited' | 'account_deleting' | 'already_member' };

/** Signed in: the display name San set on this invite, if it can be used. */
export async function previewInvite(code: string): Promise<InvitePreview> {
  const { status, display_name } = await redeemInvite({ action: 'preview', code });
  if (status === 'valid' && display_name) return { status: 'valid', displayName: display_name };
  if (status === 'rate_limited' || status === 'account_deleting' || status === 'already_member') return { status };
  return { status: 'invalid' };
}

export type CompleteResult =
  | 'redeemed'
  | 'already_member'
  | 'invalid_invite'
  | 'rate_limited'
  | 'account_deleting'
  | 'failed';

/** Signed in: consumes the invite and creates the profile. */
export async function completeRedemption(code: string): Promise<CompleteResult> {
  const { status } = await redeemInvite({
    action: 'complete',
    code,
    app_version: Constants.expoConfig?.version ?? '',
    platform: Platform.OS,
  });
  if (
    status === 'redeemed' ||
    status === 'already_member' ||
    status === 'invalid_invite' ||
    status === 'rate_limited' ||
    status === 'account_deleting'
  ) {
    return status;
  }
  return 'failed';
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
