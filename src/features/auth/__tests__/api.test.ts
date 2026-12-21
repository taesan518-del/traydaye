import { FunctionsHttpError } from '@supabase/supabase-js';

import { checkInvite, previewInvite } from '../api';

const mockInvoke = jest.fn();

jest.mock('@/lib/supabase', () => ({
  supabase: { functions: { invoke: (...args: unknown[]) => mockInvoke(...args) } },
}));

beforeEach(() => mockInvoke.mockReset());

// On React Native the error context is fetch's response object, not necessarily the global
// Response class, so the tests use a plain object with a status.
function httpError(status: number) {
  return { data: null, error: new FunctionsHttpError({ status }) };
}

it('reports a valid invite', async () => {
  mockInvoke.mockResolvedValue({ data: { status: 'valid', display_name: 'Sam' }, error: null });
  await expect(checkInvite('ABCDE23456')).resolves.toBe('valid');
  expect(mockInvoke).toHaveBeenCalledWith('redeem-invite', {
    body: { action: 'check', code: 'ABCDE23456' },
  });
});

it('reports an invalid invite', async () => {
  mockInvoke.mockResolvedValue({ data: { status: 'invalid_invite' }, error: null });
  await expect(checkInvite('ABCDE23456')).resolves.toBe('invalid');
});

it('turns HTTP 429 into rate_limited rather than a connection error', async () => {
  mockInvoke.mockResolvedValue(httpError(429));
  await expect(checkInvite('ABCDE23456')).resolves.toBe('rate_limited');
  await expect(previewInvite('ABCDE23456')).resolves.toEqual({ status: 'rate_limited' });
});

it('still throws on server errors', async () => {
  mockInvoke.mockResolvedValue(httpError(500));
  await expect(checkInvite('ABCDE23456')).rejects.toBeInstanceOf(FunctionsHttpError);
});
