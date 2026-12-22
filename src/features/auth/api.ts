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
  | 'rate_limited';

type RedeemResponse = { status: RedeemStatus; display_name?: string };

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

/**
 * Signed out, new member: registers the email against a valid invite, then emails a one-time code.
 */
export async function startSignUp(code: string, email: string): Promise<InviteCheck> {
  const { status } = await redeemInvite({ action: 'start', code, email });
  const result = toInviteCheck(status, 'started');
  if (result === 'valid') await sendCode(email);
  return result;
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

export type InvitePreview = { status: 'valid'; displayName: string } | { status: 'invalid' | 'rate_limited' };

/** Signed in: the display name San set on this invite, if it can be used. */
export async function previewInvite(code: string): Promise<InvitePreview> {
  const { status, display_name } = await redeemInvite({ action: 'preview', code });
  if (status === 'valid' && display_name) return { status: 'valid', displayName: display_name };
  return { status: status === 'rate_limited' ? 'rate_limited' : 'invalid' };
}

export type CompleteResult = 'redeemed' | 'already_member' | 'invalid_invite' | 'rate_limited' | 'failed';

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
    status === 'rate_limited'
  ) {
    return status;
  }
  return 'failed';
}

/** Signed in: removes the profile and the Auth user, then clears the local session. */
export async function deleteAccount(): Promise<void> {
  const { error } = await supabase.functions.invoke('delete-account', { body: {} });
  // A 401 means the session no longer exists, for example because an earlier attempt already
  // removed the user. Either way the local session is cleared.
  if (error && httpStatus(error) !== 401) throw error;
  await supabase.auth.signOut({ scope: 'local' });
}
