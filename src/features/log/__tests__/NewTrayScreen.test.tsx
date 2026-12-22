import { fireEvent, render, screen } from '@testing-library/react-native';

import NewTrayScreen from '../../../../app/(tabs)/log/new';
import { saveTray } from '../api';
import { choosePhoto } from '../photoLibrary';
import { clearTemporaryPhotos } from '../preparePhoto';
import { today } from '../dates';
import { CHOOSE_CATEGORY, PHOTO_FAILED, SAVE_DELETED, SAVE_REFUSED, SAVE_UNCONFIRMED } from '../messages';

const mockDismissTo = jest.fn();
jest.mock('expo-router', () => ({ useRouter: () => ({ dismissTo: mockDismissTo }) }));
jest.mock('expo-image', () => ({ Image: jest.requireActual('react-native').View }));
jest.mock('../api', () => ({
  fetchLog: jest.fn().mockResolvedValue({ recent: ['kids'] }),
  saveTray: jest.fn(),
}));
jest.mock('../photoLibrary', () => ({ canUsePhotoLibrary: true, choosePhoto: jest.fn().mockResolvedValue('file:///a.jpg') }));
jest.mock('../preparePhoto', () => ({ clearTemporaryPhotos: jest.fn(), preparePhoto: jest.fn().mockResolvedValue('cGhvdG8=') }));
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const save = saveTray as jest.Mock;
const press = (id: string) => fireEvent.press(screen.getByTestId(id));

async function open() {
  await render(<NewTrayScreen />);
  await press('choose-photo');
  await screen.findByTestId('photo-preview');
}

beforeEach(() => {
  save.mockReset();
  mockDismissTo.mockReset();
});

it('clears the picker’s files when the picker itself fails', async () => {
  (choosePhoto as jest.Mock).mockRejectedValueOnce(new Error('no space'));
  await render(<NewTrayScreen />);
  (clearTemporaryPhotos as jest.Mock).mockClear();
  await press('choose-photo');
  expect(await screen.findByText(PHOTO_FAILED)).toBeTruthy();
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
