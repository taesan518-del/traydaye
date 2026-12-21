// Client-side checks for the sign-in screens. The database constraints are the source of truth;
// these only give fast feedback. Keep the alphabet in step with
// supabase/migrations/20261222000100_profiles_and_invites.sql.

/** Digits 2-9 and A-Z without I, L and O. */
export const CODE_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
export const INVITE_CODE_LENGTH = 10;
export const OTP_LENGTH = 6;

const INVITE_CODE_PATTERN = new RegExp(`^[${CODE_ALPHABET}]{${INVITE_CODE_LENGTH}}$`);
const OTP_PATTERN = new RegExp(`^[0-9]{${OTP_LENGTH}}$`);
// Deliberately simple: one @, no spaces, a dot in the domain. Supabase Auth does the real check.
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const MAX_EMAIL_LENGTH = 254;

/** Uppercases and removes spaces and dashes (including typographic dashes). */
export function normalizeInviteCode(input: string): string {
  return input.toUpperCase().replace(/[\s\-\u2010-\u2015]/g, '');
}

/** Expects a normalized code. */
export function isValidInviteCode(code: string): boolean {
  return INVITE_CODE_PATTERN.test(code);
}

/** Shows a code as two groups of five, e.g. ABCDE-23456. */
export function formatInviteCode(input: string): string {
  const code = normalizeInviteCode(input);
  return code.length > 5 ? `${code.slice(0, 5)}-${code.slice(5)}` : code;
}

export function normalizeEmail(input: string): string {
  return input.trim().toLowerCase();
}

/** Expects a normalized address. */
export function isValidEmail(email: string): boolean {
  return email.length <= MAX_EMAIL_LENGTH && EMAIL_PATTERN.test(email);
}

export function normalizeOtp(input: string): string {
  return input.replace(/\D/g, '');
}

export function isValidOtp(code: string): boolean {
  return OTP_PATTERN.test(code);
}
