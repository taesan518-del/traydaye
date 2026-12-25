/// <reference types="node" />
import { readFileSync } from 'fs';
import { join } from 'path';

import { clearTemporaryPhotos, preparePhoto } from '../preparePhoto';

const mockDeleted: string[] = [];
let mockCache: string[] = [];
jest.mock('expo-file-system', () => {
  class Entry {
    uri: string;
    exists = true;
    constructor(...parts: string[]) {
      this.uri = parts.join('/');
    }
    delete() {
      mockDeleted.push(this.uri);
    }
  }
  class File extends Entry {}
  class Directory extends Entry {
    list() {
      return mockCache.map((name) => new File(name));
    }
  }
  return { File, Directory, Paths: { cache: 'cache' } };
});

const mockSave = jest.fn();
const mockCrop = jest.fn();
const mockResize = jest.fn();
jest.mock('expo-image-manipulator', () => {
  const context = {
    crop: (rect: unknown) => (mockCrop(rect), context),
    resize: (size: unknown) => (mockResize(size), context),
    renderAsync: async () => ({ width: 1600, height: 1200, saveAsync: mockSave }),
  };
  return { ImageManipulator: { manipulate: () => context }, SaveFormat: { JPEG: 'jpeg' } };
});

// The test picture with its frame header rewritten to 1080 x 1080, metadata still in it.
const picture = Buffer.from(readFileSync(join(__dirname, '../../../../e2e/media/tray.jpg')));
const size = Buffer.from([0x04, 0xb0, 0x06, 0x40]); // 1200 x 1600
Buffer.from([0x04, 0x38, 0x04, 0x38]).copy(picture, picture.indexOf(size));

beforeEach(() => {
  jest.clearAllMocks();
  mockDeleted.length = 0;
  mockCache = [];
});

it('crops the middle square, resizes, strips and clears every temporary copy', async () => {
  mockSave.mockResolvedValue({ base64: picture.toString('base64') });
  const result = Buffer.from(await preparePhoto('file:///picked.jpg'), 'base64').toString('latin1');
  expect(mockCrop).toHaveBeenCalledWith({ originX: 200, originY: 0, width: 1200, height: 1200 });
  expect(mockResize).toHaveBeenCalledWith({ width: 1080, height: 1080 });
  expect(result).not.toMatch(/Exif|MADEUPCAMERA|made-up/);
  expect(mockDeleted).toEqual(['file:///picked.jpg', 'cache/Camera', 'cache/ImagePicker', 'cache/ImageManipulator']);
});

it('clears temporary copies when it fails too', async () => {
  mockSave.mockRejectedValue(new Error('disk full'));
  await expect(preparePhoto('file:///picked.jpg')).rejects.toThrow();
  expect(mockDeleted).toContain('file:///picked.jpg');
});

it('clears what an interrupted run left behind, and nothing else', () => {
  mockCache = ['cache/A1.HEIC', 'cache/b2.jpg', 'cache/Cache.db'];
  clearTemporaryPhotos();
  expect(mockDeleted).toEqual(['cache/Camera', 'cache/ImagePicker', 'cache/ImageManipulator', 'cache/A1.HEIC', 'cache/b2.jpg']);
});

it('refuses a photo the phone did not resize', async () => {
  mockSave.mockResolvedValue({ base64: readFileSync(join(__dirname, '../../../../e2e/media/tray.jpg')).toString('base64') });
  await expect(preparePhoto('file:///picked.jpg')).rejects.toThrow('unexpected photo');
});
