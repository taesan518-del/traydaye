import { FunctionsHttpError } from '@supabase/supabase-js';

import { scrubEvent } from '@/lib/sentryScrub';
import { deleteAccount } from '../api';

const mockInvoke = jest.fn();
jest.mock('@/lib/supabase', () => ({
  supabase: {
    functions: { invoke: (...args: unknown[]) => mockInvoke(...args) },
    auth: { signOut: async () => ({ error: null }) },
  },
}));

it('requires confirmation of deletion when authentication failed', async () => {
  mockInvoke.mockResolvedValueOnce({ data: null, error: new FunctionsHttpError({ status: 401 }) });
  await expect(deleteAccount()).rejects.toBeDefined();
});

it('removes personal data from nested crash context', () => {
  const result = scrubEvent({ type: undefined, contexts: { signup: { email: 'test@example.org' } } });
  expect(JSON.stringify(result)).not.toContain('test@example.org');
});

it.each(['abcde-fghjk', 'ABCDE FGHJK'])('scrubs accepted invite spelling %s', (code) => {
  expect(scrubEvent({ type: undefined, message: code }).message).not.toContain(code);
});
