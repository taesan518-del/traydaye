import { fireEvent, render, screen } from '@testing-library/react-native';
import { Alert } from 'react-native';

import SettingsScreen from '../../../../app/(tabs)/me/settings';
import { DeletionUnconfirmedError, deleteAccount } from '../api';
import { DELETE_UNCONFIRMED_MESSAGE } from '../messages';

const mockSignOut = jest.fn();

const mockPush = jest.fn();
jest.mock('expo-router', () => ({ useRouter: () => ({ push: mockPush }) }));
jest.mock('@/lib/supabase', () => ({ supabase: {} }));

jest.mock('../api', () => {
  const actual = jest.requireActual('../api');
  return { DeletionUnconfirmedError: actual.DeletionUnconfirmedError, deleteAccount: jest.fn() };
});

jest.mock('../AuthProvider', () => ({
  useAuth: () => ({ signOut: mockSignOut }),
}));

jest.mock('react-native-safe-area-context', () => {
  const { View } = jest.requireActual('react-native');
  return { SafeAreaView: View };
});

const mockDeleteAccount = deleteAccount as jest.MockedFunction<typeof deleteAccount>;

beforeEach(() => {
  jest.clearAllMocks();
  // Press "Delete" in the confirmation alert.
  jest.spyOn(Alert, 'alert').mockImplementation((_title, _message, buttons) => {
    buttons?.find((button) => button.text === 'Delete')?.onPress?.();
  });
});

async function pressDelete() {
  await fireEvent.press(screen.getByTestId('delete-account'));
}

it('explains an unconfirmed deletion and offers a retry and a fresh sign-in', async () => {
  mockDeleteAccount.mockRejectedValueOnce(new DeletionUnconfirmedError());
  await render(<SettingsScreen />);
  await pressDelete();

  expect(await screen.findByText(DELETE_UNCONFIRMED_MESSAGE)).toBeTruthy();
  expect(screen.getByTestId('delete-account')).toBeTruthy();
  expect(mockSignOut).not.toHaveBeenCalled();

  await fireEvent.press(screen.getByTestId('delete-sign-in-again'));
  expect(mockSignOut).toHaveBeenCalled();
});

it('retries and shows nothing extra once the server confirms', async () => {
  mockDeleteAccount.mockRejectedValueOnce(new DeletionUnconfirmedError()).mockResolvedValueOnce(undefined);
  await render(<SettingsScreen />);
  await pressDelete();
  await screen.findByText(DELETE_UNCONFIRMED_MESSAGE);

  await pressDelete();
  expect(mockDeleteAccount).toHaveBeenCalledTimes(2);
  expect(screen.queryByText(DELETE_UNCONFIRMED_MESSAGE)).toBeNull();
});

it('opens the privacy notice', async () => {
  await render(<SettingsScreen />);
  await fireEvent.press(screen.getByTestId('privacy-link'));
  expect(mockPush).toHaveBeenCalledWith('/me/privacy');
});
