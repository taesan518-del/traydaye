// Client-side checks for the sign-in screens. The database constraints are the source of truth
// (supabase/migrations/20261225000100_open_sign_up.sql); these only give fast feedback.

export const OTP_LENGTH = 6;
export const NAME_LENGTH = 30;
export const USERNAME_LENGTH = 20;

const OTP_PATTERN = new RegExp(`^[0-9]{${OTP_LENGTH}}$`);
// Deliberately simple: one @, no spaces, a dot in the domain. Supabase Auth does the real check.
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const MAX_EMAIL_LENGTH = 254;
const NAME_PATTERN = /^\p{L}[\p{L} '-]{0,29}$/u;
const USERNAME_PATTERN = /^[a-z0-9_]{3,20}$/;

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

/** Straight apostrophes, single spaces, none at the ends. iPhones type curly apostrophes. */
export function normalizeName(input: string): string {
  return input.normalize('NFC').replace(/[’‘ʼ]/g, "'").replace(/\s+/g, ' ').trim();
}

/** Expects a normalized name. */
export function isValidName(name: string): boolean {
  return NAME_PATTERN.test(name);
}

/** Usernames are kept in lower case, so Mina and mina can't be two people. */
export function normalizeUsername(input: string): string {
  return input.trim().toLowerCase();
}

/** Expects a normalized username. */
export function isValidUsername(username: string): boolean {
  return USERNAME_PATTERN.test(username);
}
