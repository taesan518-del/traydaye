import {
  formatInviteCode,
  isValidEmail,
  isValidInviteCode,
  isValidOtp,
  normalizeEmail,
  normalizeInviteCode,
  normalizeOtp,
} from '../validation';

describe('invite codes', () => {
  it('normalizes case, spaces and dashes', () => {
    expect(normalizeInviteCode(' abcde-23456 ')).toBe('ABCDE23456');
    expect(normalizeInviteCode('abc de 234 56')).toBe('ABCDE23456');
    expect(normalizeInviteCode('ABCDE\u201323456')).toBe('ABCDE23456');
  });

  it('accepts a 10-symbol code from the unambiguous alphabet', () => {
    expect(isValidInviteCode('ABCDE23456')).toBe(true);
    expect(isValidInviteCode(normalizeInviteCode('abcde-23456'))).toBe(true);
    expect(isValidInviteCode('ZZZZZ99999')).toBe(true);
  });

  it('rejects codes of the wrong length', () => {
    expect(isValidInviteCode('')).toBe(false);
    expect(isValidInviteCode('ABCDE2345')).toBe(false);
    expect(isValidInviteCode('ABCDE234567')).toBe(false);
  });

  it('rejects ambiguous and non-alphanumeric symbols', () => {
    // 0, 1, I, L and O are never issued.
    expect(isValidInviteCode('ABCDE23450')).toBe(false);
    expect(isValidInviteCode('ABCDE23451')).toBe(false);
    expect(isValidInviteCode('ABCDI23456')).toBe(false);
    expect(isValidInviteCode('ABCDL23456')).toBe(false);
    expect(isValidInviteCode('ABCDO23456')).toBe(false);
    expect(isValidInviteCode('ABCD_23456')).toBe(false);
    expect(isValidInviteCode('ABCDÉ23456')).toBe(false);
  });

  it('expects a normalized code', () => {
    expect(isValidInviteCode('abcde23456')).toBe(false);
    expect(isValidInviteCode('ABCDE-23456')).toBe(false);
  });

  it('formats a code in two groups of five for display', () => {
    expect(formatInviteCode('ABCDE23456')).toBe('ABCDE-23456');
    expect(formatInviteCode('abc')).toBe('ABC');
    expect(formatInviteCode('abcde2')).toBe('ABCDE-2');
  });
});

describe('email addresses', () => {
  it('trims and lowercases', () => {
    expect(normalizeEmail('  Sam@Example.COM ')).toBe('sam@example.com');
  });

  it('accepts ordinary addresses', () => {
    expect(isValidEmail('sam@example.com')).toBe(true);
    expect(isValidEmail('sam.lee+pilot@uni.edu.au')).toBe(true);
  });

  it('rejects malformed addresses', () => {
    expect(isValidEmail('')).toBe(false);
    expect(isValidEmail('sam')).toBe(false);
    expect(isValidEmail('sam@')).toBe(false);
    expect(isValidEmail('@example.com')).toBe(false);
    expect(isValidEmail('sam@example')).toBe(false);
    expect(isValidEmail('sam lee@example.com')).toBe(false);
    expect(isValidEmail(`${'a'.repeat(250)}@example.com`)).toBe(false);
  });
});

describe('one-time codes', () => {
  it('keeps digits only', () => {
    expect(normalizeOtp(' 123 456 ')).toBe('123456');
    expect(normalizeOtp('12-34-56')).toBe('123456');
  });

  it('accepts exactly six digits', () => {
    expect(isValidOtp('123456')).toBe(true);
    expect(isValidOtp('12345')).toBe(false);
    expect(isValidOtp('1234567')).toBe(false);
    expect(isValidOtp('12345a')).toBe(false);
  });
});
