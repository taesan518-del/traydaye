import type * as ImagePicker from 'expo-image-picker';

/**
 * Slice 02a only: a photo library picker that stands in for the camera (rule 6; San approved it
 * for development and test builds). It exists only in a development build, or in one made with
 * EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on. Both conditions are fixed when the app is built, so in any
 * other build, the pilot's included, the code below that opens the library is left out.
 */
export const canUsePhotoLibrary = __DEV__ || process.env.EXPO_PUBLIC_TEST_PHOTO_LIBRARY === 'on';

/** The chosen photo's temporary file, or null if the member cancelled. */
export async function choosePhoto(): Promise<string | null> {
  if (__DEV__ || process.env.EXPO_PUBLIC_TEST_PHOTO_LIBRARY === 'on') {
    // Not an import at the top, so that other builds leave it out.
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const { launchImageLibraryAsync } = require('expo-image-picker') as typeof ImagePicker;
    const result = await launchImageLibraryAsync({ mediaTypes: 'images', exif: false, quality: 1 });
    return result.canceled ? null : (result.assets[0]?.uri ?? null);
  }
  return null;
}
