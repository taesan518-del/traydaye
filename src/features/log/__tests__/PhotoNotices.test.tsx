import { act, fireEvent, render, screen } from '@testing-library/react-native';
import type { useEffect } from 'react';

import { fetchNotices, markNoticesSeen } from '../api';
import { PHOTO_BLOCKED, PHOTO_EXPIRED } from '../messages';
import { PhotoNotices } from '../PhotoNotices';

jest.mock('expo-router', () => ({
  useFocusEffect: (effect: () => void) => jest.requireActual<{ useEffect: typeof useEffect }>('react').useEffect(effect, [effect]),
}));
jest.mock('../api', () => ({ fetchNotices: jest.fn(), markNoticesSeen: jest.fn() }));

const fetched = fetchNotices as jest.Mock;
const mark = markNoticesSeen as jest.Mock;
const unsafe = { id: 'a', procedure_category: 'endo', tray_date: '2026-12-23', purge_reason: 'unsafe' };
const expired = { id: 'b', procedure_category: 'exam', tray_date: '2026-12-22', purge_reason: 'check_expired' };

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
  expect(screen.getByText(`Endo, 23 December 2026: ${PHOTO_BLOCKED}`)).toBeTruthy();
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
