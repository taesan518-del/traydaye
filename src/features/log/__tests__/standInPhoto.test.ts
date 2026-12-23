/// <reference types="node" />
import { readFileSync } from 'fs';
import { join } from 'path';

import { standInPhoto } from '../standInPhoto';

const root = join(__dirname, '../../../..');
const PLATFORM_NAME = process.env.PLATFORM_NAME;
afterEach(() => {
  delete process.env.EXPO_PUBLIC_TEST_CAMERA;
  if (PLATFORM_NAME === undefined) delete process.env.PLATFORM_NAME;
  else process.env.PLATFORM_NAME = PLATFORM_NAME;
});

function metro(flag?: string, platform?: string) {
  if (flag === undefined) delete process.env.EXPO_PUBLIC_TEST_CAMERA;
  else process.env.EXPO_PUBLIC_TEST_CAMERA = flag;
  if (platform === undefined) delete process.env.PLATFORM_NAME;
  else process.env.PLATFORM_NAME = platform;
  jest.isolateModules(() => {
    jest.doMock('expo/metro-config', () => ({ getDefaultConfig: () => ({}) }));
    jest.requireActual('../../../../metro.config.js');
  });
}

it('has no made-up photo unless the build was made for tests', () => {
  delete process.env.EXPO_PUBLIC_TEST_CAMERA;
  expect(standInPhoto()).toBeNull();
});

it('refuses to build the made-up photo into anything but a simulator app', () => {
  expect(() => metro('on', 'iphonesimulator')).not.toThrow();
  expect(() => metro('on', 'iphoneos')).toThrow('only for iOS Simulator');
  expect(() => metro('on')).toThrow('only for iOS Simulator');
  expect(() => metro('ON', 'iphoneos')).toThrow('only for iOS Simulator');
  expect(() => metro(undefined, 'iphoneos')).not.toThrow();
});

it('has no photo library picker', () => {
  const { dependencies } = JSON.parse(readFileSync(join(root, 'package.json'), 'utf8'));
  expect(Object.keys(dependencies).filter((name) => /picker|media-library/.test(name))).toEqual([]);
});
