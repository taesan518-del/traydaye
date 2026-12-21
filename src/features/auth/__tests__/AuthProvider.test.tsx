import { act, render, screen } from '@testing-library/react-native';
import { Text } from 'react-native';

import { AuthProvider, useAuth } from '../AuthProvider';

type Listener = (event: string, session: unknown) => void;
let mockListener: Listener | null = null;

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
    from: jest.fn(() => ({
      select: () => ({
        eq: () => ({ maybeSingle: () => Promise.resolve({ data: null, error: null }) }),
      }),
    })),
  },
}));

type Auth = ReturnType<typeof useAuth>;
let auth: Auth | null = null;
const capture = (value: Auth) => {
  auth = value;
};

function Probe({ onAuth }: { onAuth: (value: Auth) => void }) {
  const value = useAuth();
  onAuth(value);
  return <Text testID="pending">{value.pendingInvite?.email ?? 'none'}</Text>;
}

it('forgets the pending invite and email when the session ends', async () => {
  await render(
    <AuthProvider>
      <Probe onAuth={capture} />
    </AuthProvider>,
  );

  await act(async () => {
    mockListener?.('SIGNED_IN', { user: { id: 'u1' } });
    auth?.setPendingInvite({ code: 'ABCDE23456', email: 'sam@example.com' });
  });
  expect(screen.getByTestId('pending').props.children).toBe('sam@example.com');

  // Account deletion signs out through Supabase directly, not through the provider.
  await act(async () => {
    mockListener?.('SIGNED_OUT', null);
  });
  expect(screen.getByTestId('pending').props.children).toBe('none');
});
