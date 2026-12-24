import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { AppState } from 'react-native';

import NewTrayScreen from '../../../../app/(tabs)/log/new';
import { saveTray } from '../api';
import { clearTemporaryPhotos, preparePhoto } from '../preparePhoto';
import { GEMINI_SHORT } from '../../privacy/notice';
import { today } from '../dates';
import { CHOOSE_CATEGORY, PHOTO_CLEARED, PHOTO_FAILED, RETAKE_GONE, RETAKE_KEEPS, SAVE_CLEARED, SAVE_DELETED, SAVE_REFUSED, SAVE_UNCONFIRMED, SETUPS_ONLY } from '../messages';

const mockDismissTo = jest.fn();
const mockTake = jest.fn(async () => 'file:///a.jpg');
let mockParams = {};
jest.mock('expo-router', () => ({ useRouter: () => ({ dismissTo: mockDismissTo }), useLocalSearchParams: () => mockParams }));
jest.mock('expo-image', () => ({ Image: jest.requireActual('react-native').View }));
jest.mock('../api', () => ({
  fetchLog: jest.fn().mockResolvedValue({ recent: ['kids'] }),
  saveTray: jest.fn(),
}));
jest.mock('../TrayCamera', () => {
  const { Pressable } = jest.requireActual('react-native');
  return {
    TrayCamera: ({ onTake }: { onTake: (take: typeof mockTake) => void }) => <Pressable testID="take-photo" onPress={() => onTake(mockTake)} />,
  };
});
jest.mock('../preparePhoto', () => ({ clearTemporaryPhotos: jest.fn(), preparePhoto: jest.fn().mockResolvedValue('cGhvdG8=') }));
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const save = saveTray as jest.Mock;
const press = (id: string) => fireEvent.press(screen.getByTestId(id));

async function open() {
  await render(<NewTrayScreen />);
  await press('take-photo');
  await screen.findByTestId('photo-preview');
}

beforeEach(() => {
  mockParams = {};
  save.mockReset();
  mockDismissTo.mockReset();
});

it('clears the camera’s files when a photo can’t be used', async () => {
  (preparePhoto as jest.Mock).mockRejectedValueOnce(new Error('no space'));
  await render(<NewTrayScreen />);
  (clearTemporaryPhotos as jest.Mock).mockClear();
  await press('take-photo');
  expect(await screen.findByText(PHOTO_FAILED)).toBeTruthy();
  expect(clearTemporaryPhotos).toHaveBeenCalled();
});

it('clears the camera’s files when taking the photo itself fails', async () => {
  mockTake.mockRejectedValueOnce(new Error('no space'));
  await render(<NewTrayScreen />);
  (clearTemporaryPhotos as jest.Mock).mockClear();
  (preparePhoto as jest.Mock).mockClear();
  await press('take-photo');
  expect(await screen.findByText(PHOTO_FAILED)).toBeTruthy();
  expect(preparePhoto).not.toHaveBeenCalled();
  expect(clearTemporaryPhotos).toHaveBeenCalled();
});

it('saves with today’s date and returns to the log', async () => {
  save.mockResolvedValue('saved');
  await open();
  await press('save-tray');
  expect(screen.getByText(CHOOSE_CATEGORY)).toBeTruthy();
  expect(save).not.toHaveBeenCalled();

  await press('choose-endo');
  await press('save-tray');
  expect(save).toHaveBeenCalledWith(expect.objectContaining({ category: 'endo', date: today(), photo: 'cGhvdG8=' }));
  expect(mockDismissTo).toHaveBeenCalledWith('/log');
});

it('retries an unconfirmed save as exactly the same tray', async () => {
  save.mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce('saved');
  await open();
  await press('choose-endo');
  await press('save-tray');
  expect(await screen.findByText(SAVE_UNCONFIRMED)).toBeTruthy();

  // Nothing can be changed, because the first copy may already be in the log.
  await press('choose-exam');
  await press('save-tray');
  expect(save).toHaveBeenCalledTimes(2);
  expect(save.mock.calls[1]).toEqual(save.mock.calls[0]);
  expect(mockDismissTo).toHaveBeenCalledTimes(1);
});

it('does not offer to save a tray again that was deleted elsewhere', async () => {
  save.mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce('deleted');
  await open();
  await press('choose-endo');
  await press('save-tray');
  await screen.findByText(SAVE_UNCONFIRMED);
  await press('save-tray');
  expect(await screen.findByText(SAVE_DELETED)).toBeTruthy();
  expect(screen.queryByTestId('photo-preview')).toBeNull();
  await press('save-tray');
  expect(save).toHaveBeenCalledTimes(2);
});

it('lets the member change a tray that was refused', async () => {
  save.mockResolvedValueOnce('refused').mockResolvedValueOnce('saved');
  await open();
  await press('choose-endo');
  await press('save-tray');
  expect(await screen.findByText(SAVE_REFUSED)).toBeTruthy();
  await press('choose-exam');
  await press('save-tray');
  expect(save.mock.calls[1][0]).toMatchObject({ category: 'exam' });
  expect(save.mock.calls[1][0].saveKey).not.toBe(save.mock.calls[0][0].saveKey);
});

it('shows the reminder and says where photos go before one is taken', async () => {
  await render(<NewTrayScreen />);
  expect(SETUPS_ONLY).toBe('Set-ups only, before the patient comes in');
  expect(screen.getByText(SETUPS_ONLY)).toBeTruthy();
  expect(screen.getByText(GEMINI_SHORT)).toBeTruthy();
});

it('retakes a photo, and saves only the last one', async () => {
  save.mockResolvedValue('saved');
  await open();
  expect(screen.queryByTestId('take-photo')).toBeNull();
  await press('retake-photo');
  expect(screen.queryByTestId('photo-preview')).toBeNull();
  await press('choose-endo');
  await press('save-tray');
  expect(save).not.toHaveBeenCalled();

  (preparePhoto as jest.Mock).mockResolvedValueOnce('c2Vjb25k');
  await press('take-photo');
  await screen.findByTestId('photo-preview');
  await press('save-tray');
  expect(save).toHaveBeenCalledTimes(1);
  expect(save.mock.calls[0][0]).toMatchObject({ photo: 'c2Vjb25k' });
});

it('does not allow a retake while a save is unconfirmed', async () => {
  save.mockRejectedValueOnce(new Error('offline'));
  await open();
  await press('choose-endo');
  await press('save-tray');
  await screen.findByText(SAVE_UNCONFIRMED);
  await press('retake-photo');
  expect(screen.getByTestId('photo-preview')).toBeTruthy();
});

it('puts a retake in the entry whose photo was deleted, keeping its category and day', async () => {
  save.mockResolvedValue('saved');
  mockParams = { retake: 'old', category: 'endo', date: '2026-12-01', saved: new Date(2026, 11, 1, 12, 7).toISOString() };
  await open();
  expect(screen.getByText(`Endo, 1 December 2026, logged at 12:07 pm. ${RETAKE_KEEPS}`)).toBeTruthy();
  expect(screen.queryByTestId('choose-exam')).toBeNull();
  expect(screen.queryByTestId('change-date')).toBeNull();
  await press('save-tray');
  expect(save).toHaveBeenCalledWith(expect.objectContaining({ retakeOf: 'old', category: 'endo', date: '2026-12-01', photo: 'cGhvdG8=' }));
  expect(mockDismissTo).toHaveBeenCalledWith('/log');
});

it('saves nothing when a retake is cancelled', async () => {
  mockParams = { retake: 'old', category: 'endo', date: '2026-12-01' };
  await open();
  await screen.unmount();
  expect(save).not.toHaveBeenCalled();
});

it.each([['gone', RETAKE_GONE], ['deleted', SAVE_DELETED]])('ends a retake whose entry is %s', async (answer, message) => {
  save.mockResolvedValue(answer);
  mockParams = { retake: 'old', category: 'endo', date: '2026-12-01' };
  await open();
  await press('save-tray');
  expect(await screen.findByText(message)).toBeTruthy();
  expect(screen.queryByTestId('photo-preview')).toBeNull();
  expect(mockDismissTo).not.toHaveBeenCalled();
  // Another photo could never be saved either.
  expect(screen.queryByTestId('take-photo')).toBeNull();
  await press('back-to-log');
  expect(mockDismissTo).toHaveBeenCalledWith('/log');
});

it('never starts on a day to come', async () => {
  save.mockResolvedValue('saved');
  mockParams = { category: 'nonsense', date: '2999-01-01' };
  await open();
  await press('choose-exam');
  await press('save-tray');
  expect(save).toHaveBeenLastCalledWith(expect.objectContaining({ category: 'exam', date: today() }));
});

describe('the copy of the photo on this screen', () => {
  const MINUTE = 60_000;
  const start = Date.now();
  let wake: (state: string) => void = () => undefined;
  let now = start;
  beforeEach(() => {
    now = start;
    jest.spyOn(Date, 'now').mockImplementation(() => now);
    jest.spyOn(AppState, 'addEventListener').mockImplementation(((_: string, listener: typeof wake) => {
      wake = listener;
      return { remove: () => undefined };
    }) as never);
  });
  afterEach(() => jest.restoreAllMocks());
  // The phone was asleep, so no timer ran.
  const comeBackAfter = async (minutes: number) => {
    now += minutes * MINUTE;
    await act(async () => wake('active'));
  };

  // Whatever the check said about it meanwhile: unsafe, or never checked at all.
  it.each([['ten minutes', 10], ['25 hours', 25 * 60]])('goes %s after a save with no answer', async (_name, minutes) => {
    save.mockRejectedValueOnce(new Error('offline')).mockResolvedValueOnce('saved');
    await open();
    await press('choose-endo');
    await press('save-tray');
    await screen.findByText(SAVE_UNCONFIRMED);
    await comeBackAfter(9);
    expect(screen.getByTestId('photo-preview')).toBeTruthy();
    await comeBackAfter(minutes - 9);
    expect(screen.queryByTestId('photo-preview')).toBeNull();
    expect(screen.getByText(SAVE_CLEARED)).toBeTruthy();
    await press('save-tray');
    expect(save).toHaveBeenCalledTimes(1);

    // The next photo is a tray of its own, and can be changed.
    await press('take-photo');
    await screen.findByTestId('photo-preview');
    await press('choose-exam');
    await press('save-tray');
    expect(save.mock.calls[1][0]).toMatchObject({ category: 'exam' });
    expect(save.mock.calls[1][0].saveKey).not.toBe(save.mock.calls[0][0].saveKey);
  });

  it('is not kept longer by trying again', async () => {
    save.mockRejectedValue(new Error('offline'));
    await open();
    await press('choose-endo');
    await press('save-tray');
    await screen.findByText(SAVE_UNCONFIRMED);
    await comeBackAfter(8);
    await press('save-tray');
    await screen.findByText(SAVE_UNCONFIRMED);
    await comeBackAfter(2);
    expect(screen.queryByTestId('photo-preview')).toBeNull();
  });

  it('goes on time while a save is still waiting for its answer', async () => {
    let fail: (error: Error) => void = () => undefined;
    save.mockRejectedValueOnce(new Error('offline')).mockReturnValueOnce(new Promise((_, reject) => (fail = reject)));
    await open();
    await press('choose-endo');
    await press('save-tray');
    await screen.findByText(SAVE_UNCONFIRMED);
    await press('save-tray');
    await comeBackAfter(11);
    // Not even while the answer is awaited.
    expect(screen.queryByTestId('photo-preview')).toBeNull();
    expect(screen.queryByTestId('take-photo')).toBeNull();
    await act(async () => fail(new Error('offline')));
    expect(await screen.findByText(SAVE_CLEARED)).toBeTruthy();
    expect(screen.queryByTestId('photo-preview')).toBeNull();
    expect(screen.getByTestId('take-photo')).toBeTruthy();
  });

  it('goes after an hour if it was never saved', async () => {
    await open();
    await comeBackAfter(59);
    expect(screen.getByTestId('photo-preview')).toBeTruthy();
    await comeBackAfter(1);
    expect(screen.queryByTestId('photo-preview')).toBeNull();
    expect(screen.getByText(PHOTO_CLEARED)).toBeTruthy();
  });

  it('goes by itself while the screen stays open', async () => {
    const timer = jest.spyOn(global, 'setTimeout');
    await open();
    const [clear] = timer.mock.calls.find(([, delay]) => delay === 60 * MINUTE)!;
    now += 60 * MINUTE;
    await act(async () => clear());
    expect(screen.queryByTestId('photo-preview')).toBeNull();
  });
});
