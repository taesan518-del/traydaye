import { act, fireEvent, render, screen, waitFor } from '@testing-library/react-native';

import EmailScreen from '../../../../app/(auth)/index';
import { requestCode } from '../api';
import { BUSY_MESSAGE, INVALID_EMAIL_MESSAGE, NETWORK_LIMIT_MESSAGE, NETWORK_MESSAGE, WAIT_TO_RESEND_MESSAGE } from '../messages';

const mockPush = jest.fn();
jest.mock('expo-router', () => ({ useRouter: () => ({ push: mockPush }), Stack: { Screen: () => null } }));
jest.mock('../api', () => ({ requestCode: jest.fn() }));
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const request = requestCode as jest.Mock;
beforeEach(() => jest.clearAllMocks());

async function submit(email: string) {
  await render(<EmailScreen />);
  await fireEvent.changeText(screen.getByTestId('email-input'), email);
  await fireEvent.press(screen.getByTestId('email-continue'));
}

it('asks for no invite', async () => {
  await render(<EmailScreen />);
  expect(screen.queryByText(/invite/i)).toBeNull();
});

it.each(['sent', 'recently_sent', 'address_limit'])('goes on to the code when the answer was %s', async (result) => {
  request.mockResolvedValue(result);
  await submit(' Mina@Example.com ');
  await waitFor(() => expect(mockPush).toHaveBeenCalledWith({ pathname: '/verify', params: { email: 'mina@example.com' } }));
  expect(request).toHaveBeenCalledWith('mina@example.com');
});

it('refuses a malformed address without calling the server', async () => {
  await submit('mina@');
  expect(await screen.findByText(INVALID_EMAIL_MESSAGE)).toBeTruthy();
  expect(request).not.toHaveBeenCalled();
});

it.each([['invalid_email', INVALID_EMAIL_MESSAGE], ['wait', WAIT_TO_RESEND_MESSAGE], ['network_limit', NETWORK_LIMIT_MESSAGE], ['busy', BUSY_MESSAGE]])('explains %s and stays', async (result, message) => {
  request.mockResolvedValue(result);
  await submit('mina@example.com');
  expect(await screen.findByText(message)).toBeTruthy();
  expect(mockPush).not.toHaveBeenCalled();
});

it.each(['wait', 'busy', 'network_limit'])('lets someone refused with %s enter a code they already have', async (result) => {
  request.mockResolvedValue(result);
  await submit(' Mina@Example.com ');
  await fireEvent.press(await screen.findByTestId('have-code'));
  expect(mockPush).toHaveBeenCalledWith({ pathname: '/verify', params: { email: 'mina@example.com' } });
});

it('offers that for the refused address only', async () => {
  request.mockResolvedValue('wait');
  await submit('mina@example.com');
  await screen.findByTestId('have-code');
  await fireEvent.changeText(screen.getByTestId('email-input'), 'other@example.com');
  expect(screen.queryByTestId('have-code')).toBeNull();
});

it('keeps the address as it is while the answer is on its way', async () => {
  let answer: (result: string) => void = () => {};
  request.mockReturnValue(new Promise((resolve) => { answer = resolve; }));
  await submit('mina@example.com');
  expect(screen.getByTestId('email-input').props.editable).toBe(false);
  await act(async () => answer('sent'));
  expect(mockPush).toHaveBeenCalledWith({ pathname: '/verify', params: { email: 'mina@example.com' } });
  expect(screen.getByTestId('email-input').props.editable).toBe(true);
});

it('says so when the server cannot be reached', async () => {
  request.mockRejectedValue(new Error('offline'));
  await submit('mina@example.com');
  expect(await screen.findByText(NETWORK_MESSAGE)).toBeTruthy();
  expect(mockPush).not.toHaveBeenCalled();
});

it('has the privacy notice, before anything is given', async () => {
  await render(<EmailScreen />);
  await fireEvent.press(screen.getByTestId('privacy-link'));
  expect(mockPush).toHaveBeenCalledWith('/privacy');
});
