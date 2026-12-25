import { fireEvent, render, screen } from '@testing-library/react-native';

import VerifyScreen from '../../../../app/(auth)/verify';
import { requestCode, TooManyTriesError, verifyCode } from '../api';
import {
  ADDRESS_LIMIT_MESSAGE,
  BUSY_MESSAGE,
  NETWORK_LIMIT_MESSAGE,
  NETWORK_MESSAGE,
  RECENTLY_SENT_MESSAGE,
  TOO_MANY_TRIES_MESSAGE,
  WAIT_TO_RESEND_MESSAGE,
  WRONG_CODE_MESSAGE,
} from '../messages';

jest.mock('expo-router', () => ({ useLocalSearchParams: () => ({ email: 'mina@example.com' }), Redirect: () => null }));
jest.mock('../api', () => ({ requestCode: jest.fn(), verifyCode: jest.fn(), TooManyTriesError: class extends Error {} }));
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const verify = verifyCode as jest.Mock;
const request = requestCode as jest.Mock;
beforeEach(() => jest.clearAllMocks());

it('checks the code for the address it was sent to', async () => {
  verify.mockResolvedValue(false);
  await render(<VerifyScreen />);
  await fireEvent.changeText(screen.getByTestId('otp-input'), '123 456');
  await fireEvent.press(screen.getByTestId('otp-continue'));
  expect(verify).toHaveBeenCalledWith('mina@example.com', '123456');
  expect(await screen.findByText(WRONG_CODE_MESSAGE)).toBeTruthy();
});

it('does not call a code wrong when the network has tried too many', async () => {
  verify.mockRejectedValue(new TooManyTriesError());
  await render(<VerifyScreen />);
  await fireEvent.changeText(screen.getByTestId('otp-input'), '123456');
  await fireEvent.press(screen.getByTestId('otp-continue'));
  expect(await screen.findByText(TOO_MANY_TRIES_MESSAGE)).toBeTruthy();
  expect(screen.queryByText(WRONG_CODE_MESSAGE)).toBeNull();
});

it.each([['sent', 'We sent a new code.'], ['recently_sent', RECENTLY_SENT_MESSAGE], ['wait', WAIT_TO_RESEND_MESSAGE], ['busy', BUSY_MESSAGE], ['address_limit', ADDRESS_LIMIT_MESSAGE], ['network_limit', NETWORK_LIMIT_MESSAGE]])(
  'sends a new code the same way as the first: %s',
  async (result, message) => {
    request.mockResolvedValue(result);
    await render(<VerifyScreen />);
    await fireEvent.press(screen.getByTestId('otp-resend'));
    expect(request).toHaveBeenCalledWith('mina@example.com');
    expect(await screen.findByText(message)).toBeTruthy();
  },
);

it('says so when a new code could not be asked for', async () => {
  request.mockRejectedValue(new Error('offline'));
  await render(<VerifyScreen />);
  await fireEvent.press(screen.getByTestId('otp-resend'));
  expect(await screen.findByText(NETWORK_MESSAGE)).toBeTruthy();
});
