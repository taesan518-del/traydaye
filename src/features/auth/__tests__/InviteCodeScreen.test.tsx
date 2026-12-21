import { fireEvent, render, screen, waitFor } from '@testing-library/react-native';

import InviteCodeScreen from '../../../../app/(auth)/index';
import { checkInvite } from '../api';
import { INVALID_INVITE_MESSAGE, NETWORK_MESSAGE, RATE_LIMITED_MESSAGE } from '../messages';

const mockPush = jest.fn();
const mockSetPendingInvite = jest.fn();

jest.mock('expo-router', () => ({
  useRouter: () => ({ push: mockPush }),
  Stack: { Screen: () => null },
}));

jest.mock('../api', () => ({ checkInvite: jest.fn() }));

jest.mock('../AuthProvider', () => ({
  useAuth: () => ({ setPendingInvite: mockSetPendingInvite }),
}));

jest.mock('react-native-safe-area-context', () => {
  const { View } = jest.requireActual('react-native');
  return { SafeAreaView: View };
});

const mockCheckInvite = checkInvite as jest.MockedFunction<typeof checkInvite>;

beforeEach(() => {
  jest.clearAllMocks();
});

async function submit(code: string) {
  await render(<InviteCodeScreen />);
  await fireEvent.changeText(screen.getByTestId('invite-code-input'), code);
  await fireEvent.press(screen.getByTestId('invite-continue'));
}

it('refuses a malformed code without calling the server', async () => {
  await submit('ABC');
  expect(await screen.findByText(INVALID_INVITE_MESSAGE)).toBeTruthy();
  expect(mockCheckInvite).not.toHaveBeenCalled();
  expect(mockPush).not.toHaveBeenCalled();
});

it('refuses a well-formed code the server rejects', async () => {
  mockCheckInvite.mockResolvedValue('invalid');
  await submit('zzzzz-99999');
  expect(await screen.findByText(INVALID_INVITE_MESSAGE)).toBeTruthy();
  expect(mockCheckInvite).toHaveBeenCalledWith('ZZZZZ99999');
  expect(mockSetPendingInvite).not.toHaveBeenCalled();
  expect(mockPush).not.toHaveBeenCalled();
});

it('keeps a valid code in memory and moves on to the email step', async () => {
  mockCheckInvite.mockResolvedValue('valid');
  await submit('abcde23456');
  await waitFor(() => expect(mockPush).toHaveBeenCalledWith('/email'));
  expect(mockSetPendingInvite).toHaveBeenCalledWith({ code: 'ABCDE23456' });
});

it('shows a connection message when the server cannot be reached', async () => {
  mockCheckInvite.mockRejectedValue(new Error('offline'));
  await submit('ABCDE23456');
  expect(await screen.findByText(NETWORK_MESSAGE)).toBeTruthy();
  expect(mockPush).not.toHaveBeenCalled();
});

it('tells the user to wait when invite checks are rate-limited', async () => {
  mockCheckInvite.mockResolvedValue('rate_limited');
  await submit('ABCDE23456');
  expect(await screen.findByText(RATE_LIMITED_MESSAGE)).toBeTruthy();
  expect(mockSetPendingInvite).not.toHaveBeenCalled();
  expect(mockPush).not.toHaveBeenCalled();
});
