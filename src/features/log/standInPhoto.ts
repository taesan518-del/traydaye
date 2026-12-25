import { Image } from 'react-native';

/**
 * The simulator has no camera, so automated tests use a made-up tray picture instead. Null in every
 * other build. EXPO_PUBLIC_TEST_CAMERA is fixed when the app is built, so without it the picture
 * isn't bundled, and metro.config.js refuses to build anything but a simulator app with it.
 */
export function standInPhoto(): string | null {
  if (process.env.EXPO_PUBLIC_TEST_CAMERA === 'on') {
    // Not an import at the top, so that other builds leave it out.
    return Image.resolveAssetSource(require('../../../e2e/media/tray.jpg'))?.uri ?? null;
  }
  return null;
}
