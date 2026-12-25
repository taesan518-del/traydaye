import { render, screen } from '@testing-library/react-native';

import SettingsPrivacyScreen from '../../../../app/(tabs)/me/privacy';
import PrivacyScreen from '../../../../app/(auth)/privacy';
import { GEMINI_SHORT } from '../notice';

jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

it('says that every photo is sent to Google’s Gemini, and what happens then', async () => {
  await render(<PrivacyScreen />);
  expect(screen.getByText(/Every photo you save, private ones included, is sent to the paid version of Google’s Gemini/)).toBeTruthy();
  expect(screen.getByText(/A photo that fails is deleted\..*deleted after 24 hours/)).toBeTruthy();
  expect(GEMINI_SHORT).toMatch(/sent to Google’s Gemini/);
});

// docs/privacy-rules.md, "External processing": all of it before any real member joins.
it.each([
  ['that code requests are counted, and for how long', /count requests for sign-in codes by email address and by network, in scrambled form, for about an hour/],
  ['who can find a member, and by what', /Every member can find you by your name or username, and see your name, username and avatar, unless one of you has blocked the other/],
  ['that San can see names', /San.*can see members’ names/],
  ['what is kept about friends, blocks and reports', /who you are friends with, who you have asked, and who you have blocked.*San sees who reported whom.*What you search for isn’t kept/],
  ['what stays after deleting', /Only a count of reports by reason is kept/],
  ['where the data is', /stored in Sydney/],
  ['what is counted, and where', /PostHog.*EU.*random code that stands for your account, and one for the tray.*results of checking your private photos are never included/],
  ['that everything carries over', /your account, trays, totals and friends carry over to the released app/],
])('says %s', async (_name, text) => {
  await render(<PrivacyScreen />);
  expect(screen.getByText(text)).toBeTruthy();
});

it('is the same notice before and after joining', () => {
  expect(PrivacyScreen).toBe(SettingsPrivacyScreen);
});
