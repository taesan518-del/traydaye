import { fireEvent, render, screen } from '@testing-library/react-native';
import { Alert } from 'react-native';

import OnboardingScreen from '../../../../app/onboarding';
import { joinTrayDaye } from '../api';
import { FINDABLE_MESSAGE, INVALID_NAME_MESSAGE, INVALID_USERNAME_MESSAGE, NETWORK_MESSAGE, SIGN_IN_AGAIN_MESSAGE, USERNAME_TAKEN_MESSAGE } from '../messages';

const mockRefresh = jest.fn(async () => undefined);
const mockSignOut = jest.fn(async () => undefined);
let mockProfile: { first_name: string } | null = null;
jest.mock('../api', () => ({ joinTrayDaye: jest.fn() }));
jest.mock('../AuthProvider', () => ({
  useAuth: () => ({ profile: mockProfile, refreshProfile: mockRefresh, signOut: mockSignOut }),
}));
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const join = joinTrayDaye as jest.Mock;
beforeEach(() => {
  jest.clearAllMocks();
  mockProfile = null;
});

async function fill(first: string, last: string, username: string) {
  await render(<OnboardingScreen />);
  await fireEvent.changeText(screen.getByTestId('first-name-input'), first);
  await fireEvent.changeText(screen.getByTestId('last-name-input'), last);
  await fireEvent.changeText(screen.getByTestId('username-input'), username);
  await fireEvent.press(screen.getByTestId('join-button'));
}

it('joins with tidied names, then loads the profile', async () => {
  join.mockResolvedValue('joined');
  await fill(' Mary-Jane ', 'O’Brien', 'MaryJ');
  expect(join).toHaveBeenCalledWith({ firstName: 'Mary-Jane', lastName: "O'Brien", username: 'maryj' });
  expect(mockRefresh).toHaveBeenCalledTimes(1);
});

it('says who will see the name before it is given', async () => {
  await render(<OnboardingScreen />);
  expect(screen.getByText(FINDABLE_MESSAGE)).toBeTruthy();
  expect(screen.queryByText(/invite/i)).toBeNull();
});

it.each([
  ['no first name', '', 'Lee', 'mina', INVALID_NAME_MESSAGE],
  ['no last name', 'Mina', ' ', 'mina', INVALID_NAME_MESSAGE],
  ['a short username', 'Mina', 'Lee', 'mi', INVALID_USERNAME_MESSAGE],
  ['a username with a space', 'Mina', 'Lee', 'mina lee', INVALID_USERNAME_MESSAGE],
])('refuses %s without calling the server', async (_name, first, last, username, message) => {
  await fill(first, last, username);
  expect(screen.getByText(message)).toBeTruthy();
  expect(join).not.toHaveBeenCalled();
});

it('lets someone whose username is taken try another, keeping the rest', async () => {
  join.mockResolvedValueOnce('username_taken').mockResolvedValueOnce('joined');
  await fill('Mina', 'Lee', 'mina');
  expect(await screen.findByText(USERNAME_TAKEN_MESSAGE)).toBeTruthy();
  expect(mockRefresh).not.toHaveBeenCalled();
  await fireEvent.changeText(screen.getByTestId('username-input'), 'mina2');
  await fireEvent.press(screen.getByTestId('join-button'));
  expect(join).toHaveBeenLastCalledWith({ firstName: 'Mina', lastName: 'Lee', username: 'mina2' });
  expect(mockRefresh).toHaveBeenCalledTimes(1);
});

it.each(['already_member', 'account_deleting'])('moves to the right screen on %s', async (status) => {
  join.mockResolvedValue(status);
  await fill('Mina', 'Lee', 'mina');
  expect(mockRefresh).toHaveBeenCalledTimes(1);
});

it('says so and goes back to the email screen when the unfinished account is gone', async () => {
  const alert = jest.spyOn(Alert, 'alert').mockImplementation(() => undefined);
  join.mockResolvedValue('email_unverified');
  await fill('Mina', 'Lee', 'mina');
  expect(alert).toHaveBeenCalledWith(SIGN_IN_AGAIN_MESSAGE);
  expect(mockSignOut).toHaveBeenCalledTimes(1);
  expect(mockRefresh).not.toHaveBeenCalled();
});

it('keeps what was typed when the server cannot be reached', async () => {
  join.mockRejectedValue(new Error('offline'));
  await fill('Mina', 'Lee', 'mina');
  expect(await screen.findByText(NETWORK_MESSAGE)).toBeTruthy();
  expect(screen.getByTestId('first-name-input').props.value).toBe('Mina');
});

it('shows someone who joined with an invite their first name, which stays as it is', async () => {
  mockProfile = { first_name: 'Alex' };
  await render(<OnboardingScreen />);
  expect(screen.getByTestId('first-name-input').props.value).toBe('Alex');
  expect(screen.getByTestId('first-name-input').props.editable).toBe(false);
});

it('can be left for a different email', async () => {
  await render(<OnboardingScreen />);
  await fireEvent.press(screen.getByTestId('sign-out'));
  expect(mockSignOut).toHaveBeenCalled();
});
