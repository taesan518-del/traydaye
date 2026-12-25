import { act, fireEvent, render, screen } from '@testing-library/react-native';
import type { useEffect } from 'react';

import { fetchNotices, markNoticesSeen } from '../api';
import { blockedMessage, PHOTO_EXPIRED } from '../messages';
import { PhotoNotices } from '../PhotoNotices';

const mockPush = jest.fn();
jest.mock('expo-router', () => ({
  useRouter: () => ({ push: mockPush }),
  useFocusEffect: (effect: () => void) => jest.requireActual<{ useEffect: typeof useEffect }>('react').useEffect(effect, [effect]),
}));
jest.mock('../api', () => ({ fetchNotices: jest.fn(), markNoticesSeen: jest.fn() }));

const fetched = fetchNotices as jest.Mock;
const mark = markNoticesSeen as jest.Mock;
const unsafe = { id: 'a', procedure_category: 'endo', tray_date: '2026-12-23', saved_at: new Date(2026, 11, 23, 15, 5).toISOString(), purge_reason: 'unsafe', blocked_for: ['screen'] };
const expired = { id: 'b', procedure_category: 'exam', tray_date: '2026-12-22', saved_at: new Date(2026, 11, 23, 0, 30).toISOString(), purge_reason: 'check_expired', blocked_for: [] };

beforeEach(() => jest.clearAllMocks());

it('shows nothing when no photo was deleted, or when asking fails', async () => {
  fetched.mockResolvedValueOnce([]);
  await (await render(<PhotoNotices />)).unmount();
  fetched.mockRejectedValueOnce(new Error('offline'));
  await render(<PhotoNotices />);
  expect(screen.queryByTestId('photo-notice')).toBeNull();
});

it('says which photos were deleted and why, until the owner taps OK', async () => {
  fetched.mockResolvedValue([unsafe, expired]);
  mark.mockResolvedValue(undefined);
  await render(<PhotoNotices />);
  expect(await screen.findByText('2 photos were deleted')).toBeTruthy();
  expect(screen.getByText('Endo, 23 December 2026, logged at 3:05 pm: We spotted a screen, so this photo was deleted. Your log entry is kept.')).toBeTruthy();
  expect(screen.getByText(new RegExp(PHOTO_EXPIRED))).toBeTruthy();
  expect(mark).not.toHaveBeenCalled();
  await fireEvent.press(screen.getByTestId('photo-notice-ok'));
  expect(mark).toHaveBeenCalledWith(['a', 'b']);
  expect(screen.queryByTestId('photo-notice')).toBeNull();
});

it('looks again a few seconds after a save, when the check has finished', async () => {
  jest.useFakeTimers();
  fetched.mockResolvedValueOnce([]).mockResolvedValue([unsafe]);
  await render(<PhotoNotices />);
  expect(screen.queryByTestId('photo-notice')).toBeNull();
  await act(async () => jest.advanceTimersByTime(5_000));
  expect(screen.getByText('A photo was deleted')).toBeTruthy();
  jest.useRealTimers();
});

it('keeps a notice when an earlier, slower look finds nothing', async () => {
  jest.useFakeTimers();
  let late: (found: unknown[]) => void = () => undefined;
  fetched.mockReturnValueOnce(new Promise((resolve) => (late = resolve))).mockResolvedValue([unsafe]);
  await render(<PhotoNotices />);
  await act(async () => jest.advanceTimersByTime(5_000));
  await act(async () => late([]));
  expect(screen.getByText('A photo was deleted')).toBeTruthy();
  jest.useRealTimers();
});

it('does not bring a notice back when an earlier request answers after the tap', async () => {
  jest.useFakeTimers();
  let answer: (found: object[]) => void = () => undefined;
  fetched.mockResolvedValueOnce([unsafe]).mockReturnValueOnce(new Promise((resolve) => (answer = resolve)));
  mark.mockResolvedValue(undefined);
  await render(<PhotoNotices />);
  await act(async () => jest.advanceTimersByTime(5_000));
  await fireEvent.press(screen.getByTestId('photo-notice-ok'));
  await act(async () => answer([unsafe, expired]));
  expect(screen.getByText('A photo was deleted')).toBeTruthy();
  expect(screen.queryByText(new RegExp(blockedMessage(['screen'])))).toBeNull();
  jest.useRealTimers();
});

it('offers to retake each photo, and changes nothing in case the retake is cancelled', async () => {
  fetched.mockResolvedValue([unsafe, expired]);
  mark.mockResolvedValue(undefined);
  await render(<PhotoNotices />);
  await fireEvent.press(await screen.findByTestId('retake-a'));
  expect(mockPush).toHaveBeenCalledWith({ pathname: '/log/new', params: { retake: 'a', category: 'endo', date: '2026-12-23', saved: unsafe.saved_at } });
  expect(mark).not.toHaveBeenCalled();
  expect(screen.getByText('2 photos were deleted')).toBeTruthy();
});

it('tells two photos of the same kind and day apart', async () => {
  fetched.mockResolvedValue([unsafe, { ...unsafe, id: 'c', saved_at: new Date(2026, 11, 23, 9, 40).toISOString() }]);
  await render(<PhotoNotices />);
  expect(await screen.findByText(/^Endo, 23 December 2026, logged at 3:05 pm:/)).toBeTruthy();
  expect(screen.getByText(/^Endo, 23 December 2026, logged at 9:40 am:/)).toBeTruthy();
});

it('says once that a new notice was found, so the calendar can catch up', async () => {
  jest.useFakeTimers();
  fetched.mockResolvedValue([unsafe]);
  const onFound = jest.fn();
  await render(<PhotoNotices onFound={onFound} />);
  await act(async () => jest.advanceTimersByTime(20_000));
  expect(fetched).toHaveBeenCalledTimes(3);
  expect(onFound).toHaveBeenCalledTimes(1);
  jest.useRealTimers();
});
