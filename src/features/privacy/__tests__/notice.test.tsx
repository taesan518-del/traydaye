import { render, screen } from '@testing-library/react-native';

import PrivacyScreen from '../../../../app/(tabs)/me/privacy';
import { GEMINI_SHORT } from '../notice';

jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

it('says that every photo is sent to Google’s Gemini, and what happens then', async () => {
  await render(<PrivacyScreen />);
  expect(screen.getByText(/Every photo you save, private ones included, is sent to Google’s Gemini/)).toBeTruthy();
  expect(screen.getByText(/A photo that fails is deleted\..*deleted after 24 hours/)).toBeTruthy();
  expect(GEMINI_SHORT).toMatch(/sent to Google’s Gemini/);
});
