import { FunctionsFetchError, FunctionsHttpError } from '@supabase/supabase-js';

import { DeletionUnconfirmedError, deleteAccount, joinTrayDaye, requestCode } from '../api';

const mockInvoke = jest.fn();
const mockSignOut = jest.fn();
const mockSignInWithOtp = jest.fn();

jest.mock('expo-constants', () => ({ expoConfig: { version: '1.0.0' } }));
jest.mock('@/lib/supabase', () => ({
  supabase: {
    functions: { invoke: (...args: unknown[]) => mockInvoke(...args) },
    auth: {
      signOut: (...args: unknown[]) => mockSignOut(...args),
      signInWithOtp: (...args: unknown[]) => mockSignInWithOtp(...args),
    },
  },
}));

beforeEach(() => {
  jest.clearAllMocks();
  mockSignOut.mockResolvedValue({ error: null });
  mockSignInWithOtp.mockResolvedValue({ data: {}, error: null });
});

// On React Native the error context is fetch's response object, not necessarily the global
// Response class, so the tests use a plain object with a status.
const httpError = (status: number) => ({ data: null, error: new FunctionsHttpError({ status }) });

describe('requestCode', () => {
  it.each(['sent', 'recently_sent'])('lets the server send a new address its code: %s', async (email) => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email }, error: null });
    await expect(requestCode('new@example.test')).resolves.toBe(email);
    expect(mockInvoke).toHaveBeenCalledWith('join', { body: { action: 'start', email: 'new@example.test' } });
    expect(mockSignInWithOtp).not.toHaveBeenCalled();
  });

  it('asks Auth for the normal sign-in code when the address has an account, and never creates one', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email: 'client' }, error: null });
    await expect(requestCode('member@example.test')).resolves.toBe('sent');
    expect(mockSignInWithOtp).toHaveBeenCalledWith({ email: 'member@example.test', options: { shouldCreateUser: false } });
  });

  it.each(['over_email_send_rate_limit', 'over_request_rate_limit'])('asks a returning member to wait on %s', async (code) => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email: 'client' }, error: null });
    mockSignInWithOtp.mockResolvedValueOnce({ data: {}, error: { code, status: 429 } });
    await expect(requestCode('member@example.test')).resolves.toBe('wait');
  });

  it('tells an address the server refuses from a server that failed', async () => {
    mockInvoke.mockResolvedValueOnce(httpError(400));
    await expect(requestCode('a@b.c')).resolves.toBe('invalid_email');
    mockInvoke.mockResolvedValueOnce(httpError(500));
    await expect(requestCode('a@b.c')).rejects.toBeInstanceOf(FunctionsHttpError);
    mockInvoke.mockResolvedValueOnce({ data: {}, error: null });
    await expect(requestCode('a@b.c')).rejects.toThrow();
    mockInvoke.mockResolvedValueOnce({ data: { email: 'client' }, error: null });
    mockSignInWithOtp.mockResolvedValueOnce({ data: {}, error: { status: 500 } });
    await expect(requestCode('a@b.c')).rejects.toBeDefined();
  });
});

describe('joinTrayDaye', () => {
  const names = { firstName: 'Mina', lastName: 'Lee', username: 'minalee' };

  it('sends the names with the build', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'joined' }, error: null });
    await expect(joinTrayDaye(names)).resolves.toBe('joined');
    expect(mockInvoke).toHaveBeenCalledWith('join', {
      body: { action: 'complete', first_name: 'Mina', last_name: 'Lee', username: 'minalee', app_version: '1.0.0', platform: 'ios' },
    });
  });

  it('passes on what was refused, and throws on anything it does not know', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'username_taken' }, error: null });
    await expect(joinTrayDaye(names)).resolves.toBe('username_taken');
    mockInvoke.mockResolvedValueOnce({ data: { status: 'surprise' }, error: null });
    await expect(joinTrayDaye(names)).rejects.toThrow();
    mockInvoke.mockResolvedValueOnce(httpError(500));
    await expect(joinTrayDaye(names)).rejects.toBeInstanceOf(FunctionsHttpError);
  });

  it('says to sign in again when the session is refused, and only then', async () => {
    mockInvoke.mockResolvedValueOnce(httpError(401));
    await expect(joinTrayDaye(names)).resolves.toBe('email_unverified');
    mockInvoke.mockResolvedValueOnce({ data: null, error: new FunctionsFetchError(new Error('offline')) });
    await expect(joinTrayDaye(names)).rejects.toThrow();
  });
});

describe('deleteAccount (Codex finding 3)', () => {
  it('succeeds only when the server confirms the account is gone, then signs out', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'deleted' }, error: null });
    await expect(deleteAccount()).resolves.toBeUndefined();
    expect(mockSignOut).toHaveBeenCalledWith({ scope: 'local' });
  });

  it.each([
    ['a 401', { data: null, error: new FunctionsHttpError({ status: 401 }) }],
    ['a 500', { data: null, error: new FunctionsHttpError({ status: 500 }) }],
    ['a network failure', { data: null, error: new FunctionsFetchError(new Error('offline')) }],
    ['a 200 without confirmation', { data: { status: 'started' }, error: null }],
    ['a 200 with no body', { data: null, error: null }],
  ])('treats %s as unconfirmed and stays signed in', async (_label, response) => {
    mockInvoke.mockResolvedValueOnce(response);
    await expect(deleteAccount()).rejects.toBeInstanceOf(DeletionUnconfirmedError);
    expect(mockSignOut).not.toHaveBeenCalled();
  });

  it('treats a thrown request as unconfirmed', async () => {
    mockInvoke.mockRejectedValueOnce(new Error('socket closed'));
    await expect(deleteAccount()).rejects.toBeInstanceOf(DeletionUnconfirmedError);
    expect(mockSignOut).not.toHaveBeenCalled();
  });
});
