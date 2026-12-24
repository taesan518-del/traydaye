import { act, render } from '@testing-library/react-native';
import { Text } from 'react-native';

import { AuthProvider, useAuth } from '../AuthProvider';

type Listener = (event: string, session: unknown) => void;
let mockListener: Listener | null = null;
const mockProfile = jest.fn<Promise<{ data: unknown; error: unknown }>, []>();
const mockRpc = jest.fn((..._args: unknown[]) => Promise.resolve({ data: 'none' as string, error: null }));

jest.mock('@/lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: jest.fn(() => Promise.resolve({ data: { session: null } })),
      onAuthStateChange: jest.fn((listener: Listener) => {
        mockListener = listener;
        return { data: { subscription: { unsubscribe: jest.fn() } } };
      }),
      signOut: jest.fn(() => Promise.resolve({ error: null })),
    },
    from: jest.fn(() => ({ select: () => ({ eq: () => ({ maybeSingle: () => mockProfile() }) }) })),
    rpc: (...args: unknown[]) => mockRpc(...args),
  },
}));

let auth: ReturnType<typeof useAuth> | null = null;
const capture = (value: ReturnType<typeof useAuth>) => {
  auth = value;
};
function Probe({ onAuth }: { onAuth: typeof capture }) {
  onAuth(useAuth());
  return <Text>app</Text>;
}

async function signIn(id: string) {
  await render(<AuthProvider><Probe onAuth={capture} /></AuthProvider>);
  await act(async () => mockListener?.('SIGNED_IN', { user: { id } }));
}

beforeEach(() => mockProfile.mockResolvedValue({ data: null, error: null }));

it('puts an account whose deletion has started on the deleting stage (Codex finding 3)', async () => {
  mockRpc.mockResolvedValueOnce({ data: 'deleting', error: null });
  await signIn('u1');
  expect(mockRpc).toHaveBeenCalledWith('account_state');
  expect(auth?.stage).toBe('deleting');
});

it('asks someone with a confirmed address and no profile to finish joining', async () => {
  await signIn('u2');
  expect(auth?.stage).toBe('needs_profile');
});

it('asks a member from an invite for the names they are missing', async () => {
  mockProfile.mockResolvedValue({ data: { id: 'u3', first_name: 'Alex', last_name: null, username: null }, error: null });
  await signIn('u3');
  expect(auth?.stage).toBe('needs_profile');
  expect(auth?.profile?.first_name).toBe('Alex');
});

it('lets a member in, and out again', async () => {
  mockProfile.mockResolvedValue({ data: { id: 'u4', first_name: 'Mina', last_name: 'Lee', username: 'mina' }, error: null });
  await signIn('u4');
  expect(auth?.stage).toBe('member');
  await act(async () => mockListener?.('SIGNED_OUT', null));
  expect(auth?.stage).toBe('signed_out');
  expect(auth?.profile).toBeNull();
});
