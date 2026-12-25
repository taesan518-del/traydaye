const { getDefaultConfig } = require('expo/metro-config');

const testCamera = process.env.EXPO_PUBLIC_TEST_CAMERA;

// The made-up tray picture is for automated tests in the simulator. Xcode sets PLATFORM_NAME, and
// a build for a phone or TestFlight is never iphonesimulator, so a pilot build can't include it.
if (testCamera && process.env.PLATFORM_NAME !== 'iphonesimulator') {
  throw new Error('EXPO_PUBLIC_TEST_CAMERA is only for iOS Simulator builds. Unset it and build again.');
}

const config = getDefaultConfig(__dirname);
// Never reuse files prepared for the other kind of build.
config.cacheVersion = `test-camera-${testCamera || 'off'}`;

module.exports = config;
