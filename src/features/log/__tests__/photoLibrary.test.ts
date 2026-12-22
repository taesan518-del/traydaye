const mockLaunch = jest.fn();
jest.mock('expo-image-picker', () => ({ launchImageLibraryAsync: mockLaunch }));

type Flags = { __DEV__: boolean };
const flags = globalThis as unknown as Flags;
const wasDev = flags.__DEV__;

function load(dev: boolean, setting?: string): typeof import('../photoLibrary') {
  flags.__DEV__ = dev;
  if (setting === undefined) delete process.env.EXPO_PUBLIC_TEST_PHOTO_LIBRARY;
  else process.env.EXPO_PUBLIC_TEST_PHOTO_LIBRARY = setting;
  let loaded!: typeof import('../photoLibrary');
  jest.isolateModules(() => {
    loaded = jest.requireActual('../photoLibrary');
  });
  return loaded;
}

beforeEach(() => mockLaunch.mockReset());
afterEach(() => {
  flags.__DEV__ = wasDev;
  delete process.env.EXPO_PUBLIC_TEST_PHOTO_LIBRARY;
});

it('does not exist in a pilot build', async () => {
  const library = load(false);
  expect(library.canUsePhotoLibrary).toBe(false);
  await expect(library.choosePhoto()).resolves.toBeNull();
  expect(mockLaunch).not.toHaveBeenCalled();
  expect(load(false, '').canUsePhotoLibrary).toBe(false);
});

it('works in development and test builds, and asks for no metadata', async () => {
  expect(load(true).canUsePhotoLibrary).toBe(true);
  const library = load(false, 'on');
  mockLaunch.mockResolvedValueOnce({ canceled: false, assets: [{ uri: 'file:///a.jpg' }] });
  await expect(library.choosePhoto()).resolves.toBe('file:///a.jpg');
  expect(mockLaunch).toHaveBeenCalledWith(expect.objectContaining({ exif: false, mediaTypes: 'images' }));
  mockLaunch.mockResolvedValueOnce({ canceled: true, assets: null });
  await expect(library.choosePhoto()).resolves.toBeNull();
});
