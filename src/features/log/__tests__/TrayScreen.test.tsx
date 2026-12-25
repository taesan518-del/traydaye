import { act, fireEvent, render, screen } from '@testing-library/react-native';
import type { useEffect } from 'react';
import { Alert } from 'react-native';

import TrayScreen from '../../../../app/(tabs)/log/tray/[id]';
import { deleteTray, fetchTray } from '../api';
import { blockedMessage, DELETE_TRAY_UNCONFIRMED, PHOTO_EXPIRED, PHOTO_EXPIRING } from '../messages';

const mockDismissTo = jest.fn();
const mockPush = jest.fn();
jest.mock('expo-router', () => ({
  useRouter: () => ({ dismissTo: mockDismissTo, push: mockPush }),
  useLocalSearchParams: () => ({ id: 't1' }),
  useFocusEffect: (effect: () => void) => jest.requireActual<{ useEffect: typeof useEffect }>('react').useEffect(effect, [effect]),
}));
jest.mock('expo-image', () => {
  const { View } = jest.requireActual('react-native');
  return { Image: Object.assign((props: object) => <View {...props} />, { clearMemoryCache: jest.fn() }) };
});
jest.mock('../api', () => ({
  fetchTray: jest.fn(),
  deleteTray: jest.fn(),
  fetchPhotoLinks: jest.fn(async () => ({ t1: { uri: 'u', expiresAt: Date.now() + 60_000 } })),
}));
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const tray = {
  id: 't1',
  procedure_category: 'endo',
  tray_date: '2026-12-23',
  status: 'checking',
  check_cutoff_at: '2999-01-01T00:00:00Z',
  photo_purged_at: null,
  blocked_for: [],
};

beforeEach(() => {
  jest.clearAllMocks();
  jest.spyOn(Alert, 'alert').mockImplementation((_title, _message, buttons) => {
    buttons?.find((button) => button.text === 'Delete')?.onPress?.();
  });
});

it('shows a tray, and only leaves once its deletion is confirmed', async () => {
  (fetchTray as jest.Mock).mockResolvedValue(tray);
  (deleteTray as jest.Mock).mockRejectedValueOnce(new Error('500')).mockResolvedValueOnce(undefined);
  await render(<TrayScreen />);
  expect(await screen.findByTestId('tray-photo')).toBeTruthy();
  expect(screen.getByText('23 December 2026')).toBeTruthy();

  await fireEvent.press(screen.getByTestId('delete-tray'));
  expect(await screen.findByText(DELETE_TRAY_UNCONFIRMED)).toBeTruthy();
  expect(screen.queryByTestId('tray-photo')).toBeNull();
  expect(mockDismissTo).not.toHaveBeenCalled();

  await fireEvent.press(screen.getByTestId('delete-tray'));
  expect(mockDismissTo).toHaveBeenCalledWith('/log');
});

it('explains a photo that passed its 24 hours, even if it has a link', async () => {
  (fetchTray as jest.Mock).mockResolvedValue({ ...tray, check_cutoff_at: '2020-01-01T00:00:00Z' });
  await render(<TrayScreen />);
  // Not called deleted until the server has confirmed it.
  expect(await screen.findByText(PHOTO_EXPIRING)).toBeTruthy();
  expect(screen.queryByTestId('tray-photo')).toBeNull();
});

it('says the photo was deleted once the server has confirmed it', async () => {
  (fetchTray as jest.Mock).mockResolvedValue({ ...tray, photo_purged_at: '2026-12-24T00:00:00Z' });
  await render(<TrayScreen />);
  expect(await screen.findByText(PHOTO_EXPIRED)).toBeTruthy();
});

it('keeps showing a photo that passed its check after the 24 hours', async () => {
  (fetchTray as jest.Mock).mockResolvedValue({ ...tray, status: 'private', check_cutoff_at: '2020-01-01T00:00:00Z' });
  await render(<TrayScreen />);
  expect(await screen.findByTestId('tray-photo')).toBeTruthy();
});

it('never shows a photo that failed its check, even with a link', async () => {
  (fetchTray as jest.Mock).mockResolvedValue({ ...tray, status: 'blocked', blocked_for: ['face', 'screen'] });
  const view = await render(<TrayScreen />);
  expect(await screen.findByText(blockedMessage(['face', 'screen'], false))).toBeTruthy();
  expect(screen.queryByTestId('tray-photo')).toBeNull();
  await view.unmount();

  (fetchTray as jest.Mock).mockResolvedValue({ ...tray, status: 'blocked', blocked_for: ['screen'], photo_purged_at: '2026-12-24T00:00:00Z' });
  await render(<TrayScreen />);
  expect(await screen.findByText('We spotted a screen, so this photo was deleted. Your log entry is kept.')).toBeTruthy();
});

it('labels a photo until it has passed, then drops the label by itself', async () => {
  jest.useFakeTimers();
  (fetchTray as jest.Mock).mockResolvedValueOnce(tray).mockRejectedValueOnce(new Error('offline')).mockResolvedValue({ ...tray, status: 'private' });
  await render(<TrayScreen />);
  expect(screen.getByText('Checking photo')).toBeTruthy();
  // One failed refresh doesn't stop the next.
  await act(async () => jest.advanceTimersByTime(5_000));
  expect(screen.getByText('Checking photo')).toBeTruthy();
  await act(async () => jest.advanceTimersByTime(5_000));
  expect(screen.queryByText('Checking photo')).toBeNull();
  expect(screen.getByTestId('tray-photo')).toBeTruthy();
  (fetchTray as jest.Mock).mockClear();
  await act(async () => jest.advanceTimersByTime(20_000));
  expect(fetchTray).not.toHaveBeenCalled();
  jest.useRealTimers();
});

it('swaps an open photo for the reason and Retake when it fails its check', async () => {
  jest.useFakeTimers();
  (fetchTray as jest.Mock).mockResolvedValueOnce(tray).mockResolvedValue({
    ...tray, status: 'blocked', blocked_for: ['screen'], photo_purged_at: '2026-12-24T00:00:00Z',
  });
  await render(<TrayScreen />);
  expect(screen.queryByTestId('retake-tray')).toBeNull();
  await act(async () => jest.advanceTimersByTime(5_000));
  expect(screen.getByText(blockedMessage(['screen']))).toBeTruthy();
  expect(screen.queryByTestId('tray-photo')).toBeNull();
  await fireEvent.press(screen.getByTestId('retake-tray'));
  expect(mockPush).toHaveBeenCalledWith({ pathname: '/log/new', params: { retake: tray.id, category: 'endo', date: '2026-12-23' } });
  jest.useRealTimers();
});

it('still updates on a connection slower than the time between refreshes', async () => {
  jest.useFakeTimers();
  const after = (ms: number, found: object) => () => new Promise((resolve) => setTimeout(() => resolve(found), ms));
  (fetchTray as jest.Mock).mockImplementationOnce(after(6_000, tray)).mockImplementation(after(6_000, { ...tray, status: 'private' }));
  await render(<TrayScreen />);
  await act(async () => jest.advanceTimersByTime(6_000));
  expect(screen.getByText('Checking photo')).toBeTruthy();
  for (let second = 0; second < 12; second += 1) await act(async () => jest.advanceTimersByTime(1_000));
  expect(screen.queryByText('Checking photo')).toBeNull();
  expect(fetchTray).toHaveBeenCalledTimes(2);
  jest.useRealTimers();
});
