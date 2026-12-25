import {
  isValidEmail,
  isValidName,
  isValidOtp,
  isValidUsername,
  normalizeEmail,
  normalizeName,
  normalizeOtp,
  normalizeUsername,
} from '../validation';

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

describe('names', () => {
  it('tidies spaces and the apostrophe an iPhone types', () => {
    expect(normalizeName('  Mary   Jane ')).toBe('Mary Jane');
    expect(normalizeName('O’Brien')).toBe("O'Brien");
    expect(normalizeName('Zoe\u0308')).toBe('Zoë');
  });

  it.each(['Mina', 'Mary-Jane', "D'Arcy", 'Nguyễn', '민아', 'Li', 'X', 'a'.repeat(30)])('accepts %s', (name) => {
    expect(isValidName(name)).toBe(true);
  });

  it.each(['', ' Mina', '-Lee', 'M1na', 'Mina!', 'Mina\nLee', 'Lee\u200B', 'a'.repeat(31)])('refuses %j', (name) => {
    expect(isValidName(name)).toBe(false);
  });
});

describe('usernames', () => {
  it('keeps them in lower case', () => {
    expect(normalizeUsername(' Mina_Lee9 ')).toBe('mina_lee9');
  });

  it.each(['min', 'mina_lee9', '123', 'a'.repeat(20)])('accepts %s', (username) => {
    expect(isValidUsername(username)).toBe(true);
  });

  it.each(['', 'mi', 'Mina', 'mina lee', 'mina.lee', 'mína', 'a'.repeat(21)])('refuses %j', (username) => {
    expect(isValidUsername(username)).toBe(false);
  });
});
