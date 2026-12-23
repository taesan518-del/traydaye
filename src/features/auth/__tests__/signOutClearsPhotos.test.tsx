import { act, render } from '@testing-library/react-native';
import { Text } from 'react-native';

import { clearTemporaryPhotos } from '@/features/log/preparePhoto';
import { forgetPhotos } from '@/features/log/TrayPhoto';

import { AuthProvider } from '../AuthProvider';

let mockListener: ((event: string, session: unknown) => void) | null = null;
jest.mock('@/lib/supabase', () => ({
  supabase: {
    auth: {
      getSession: jest.fn(async () => ({ data: { session: null } })),
      onAuthStateChange: (listener: typeof mockListener) => {
        mockListener = listener;
        return { data: { subscription: { unsubscribe: jest.fn() } } };
      },
    },
  },
}));
jest.mock('@/features/log/preparePhoto', () => ({ clearTemporaryPhotos: jest.fn() }));
jest.mock('@/features/log/TrayPhoto', () => ({ forgetPhotos: jest.fn() }));

it('clears leftover photos when the app starts and when the session ends', async () => {
  await render(<AuthProvider><Text>app</Text></AuthProvider>);
  // A run that was closed part-way: cleared without opening the new-tray screen.
  expect(clearTemporaryPhotos).toHaveBeenCalledTimes(1);
  // Sign-out and account deletion both end the session.
  await act(async () => mockListener?.('SIGNED_OUT', null));
  expect(clearTemporaryPhotos).toHaveBeenCalledTimes(2);
  expect(forgetPhotos).toHaveBeenCalledTimes(1);
});
