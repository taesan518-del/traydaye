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
  | 'invalid_client';

type RedeemResponse = { status: RedeemStatus; display_name?: string };

async function redeemInvite(body: Record<string, string>): Promise<RedeemResponse> {
  const { data, error } = await supabase.functions.invoke<RedeemResponse>('redeem-invite', { body });
  if (error || !data) throw error ?? new Error('redeem-invite returned no data');
  return data;
}

/** Signed out: is this invite code unused and unexpired? */
export async function checkInvite(code: string): Promise<boolean> {
  const { status } = await redeemInvite({ action: 'check', code });
  return status === 'valid';
}

/**
 * Signed out, new member: registers the email against a valid invite, then emails a one-time code.
 * Returns false if the invite is no longer valid.
 */
export async function startSignUp(code: string, email: string): Promise<boolean> {
  const { status } = await redeemInvite({ action: 'start', code, email });
  if (status !== 'started') return false;
  await sendCode(email);
  return true;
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

/** Signed in: the display name San set on this invite, or null if it can't be used. */
export async function previewInvite(code: string): Promise<string | null> {
  const { status, display_name } = await redeemInvite({ action: 'preview', code });
  return status === 'valid' && display_name ? display_name : null;
}

export type CompleteResult = 'redeemed' | 'already_member' | 'invalid_invite' | 'failed';

/** Signed in: consumes the invite and creates the profile. */
export async function completeRedemption(code: string): Promise<CompleteResult> {
  const { status } = await redeemInvite({
    action: 'complete',
    code,
    app_version: Constants.expoConfig?.version ?? '',
    platform: Platform.OS,
  });
  if (status === 'redeemed' || status === 'already_member' || status === 'invalid_invite') return status;
  return 'failed';
}

/** Signed in: removes the profile and the Auth user, then clears the local session. */
export async function deleteAccount(): Promise<void> {
  const { error } = await supabase.functions.invoke('delete-account', { body: {} });
  // A 401 means the session no longer exists, for example because an earlier attempt already
  // removed the user. Either way the local session is cleared.
  const alreadyGone = error instanceof FunctionsHttpError && error.context instanceof Response
    ? error.context.status === 401
    : false;
  if (error && !alreadyGone) throw error;
  await supabase.auth.signOut({ scope: 'local' });
}
