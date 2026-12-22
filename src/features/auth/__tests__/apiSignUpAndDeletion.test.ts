import { FunctionsFetchError, FunctionsHttpError } from '@supabase/supabase-js';

import { DeletionUnconfirmedError, deleteAccount, startSignUp } from '../api';

const mockInvoke = jest.fn();
const mockSignOut = jest.fn();
const mockSignInWithOtp = jest.fn();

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

describe('startSignUp (Codex finding 4)', () => {
  it('lets the server send the code to a new email', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email: 'sent' }, error: null });
    await expect(startSignUp('ABCDE23456', 'new@example.test')).resolves.toBe('sent');
    expect(mockSignInWithOtp).not.toHaveBeenCalled();
  });

  it('asks Auth for the normal sign-in code when the email already has an account', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email: 'client' }, error: null });
    await expect(startSignUp('ABCDE23456', 'member@example.test')).resolves.toBe('sent');
    expect(mockSignInWithOtp).toHaveBeenCalledWith({
      email: 'member@example.test',
      options: { shouldCreateUser: false },
    });
  });

  it('reports a code sent less than a minute ago without sending another', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email: 'recently_sent' }, error: null });
    await expect(startSignUp('ABCDE23456', 'new@example.test')).resolves.toBe('recently_sent');
    expect(mockSignInWithOtp).not.toHaveBeenCalled();
  });

  it('asks to wait when an address was switched back to within the minute', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'started', email: 'wait' }, error: null });
    await expect(startSignUp('ABCDE23456', 'back@example.test')).resolves.toBe('wait');
    expect(mockSignInWithOtp).not.toHaveBeenCalled();
  });

  it('reports used invites and the rate limit', async () => {
    mockInvoke.mockResolvedValueOnce({ data: { status: 'invalid_invite' }, error: null });
    await expect(startSignUp('ABCDE23456', 'new@example.test')).resolves.toBe('invalid');
    mockInvoke.mockResolvedValueOnce({ data: null, error: new FunctionsHttpError({ status: 429 }) });
    await expect(startSignUp('ABCDE23456', 'new@example.test')).resolves.toBe('rate_limited');
  });
});
