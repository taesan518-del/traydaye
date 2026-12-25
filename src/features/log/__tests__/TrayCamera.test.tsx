import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { useCameraPermissions } from 'expo-camera';
import { AppState, Linking } from 'react-native';

import { CAMERA_FAILED, CAMERA_REFUSED, CAMERA_REFUSED_TITLE } from '../messages';
import { TrayCamera } from '../TrayCamera';

const mockTake = jest.fn();
let mockCamera: { onCameraReady: () => void; onMountError: () => void; facing: string };
jest.mock('expo-camera', () => {
  const { useImperativeHandle } = jest.requireActual('react');
  const { View } = jest.requireActual('react-native');
  return {
    useCameraPermissions: jest.fn(),
    CameraView: ({ ref, ...props }: { ref: object; onCameraReady: () => void; onMountError: () => void; facing: string }) => {
      useImperativeHandle(ref, () => ({ takePictureAsync: mockTake }));
      mockCamera = props;
      return <View testID="camera" />;
    },
  };
});

const ask = jest.fn();
const refresh = jest.fn();
const permit = (permission: object | null) => (useCameraPermissions as jest.Mock).mockReturnValue([permission, ask, refresh]);
const onTake = jest.fn();
const open = () => render(<TrayCamera busy={false} onTake={onTake} />);

beforeEach(() => jest.clearAllMocks());

it('asks for permission the first time', async () => {
  permit({ status: 'undetermined', granted: false });
  await open();
  expect(ask).toHaveBeenCalledTimes(1);
  expect(screen.queryByTestId('camera')).toBeNull();
  expect(screen.queryByTestId('camera-refused')).toBeNull();
});

it('explains a refusal, opens Settings, and looks again on return', async () => {
  let listener: (state: string) => void = () => undefined;
  jest.spyOn(AppState, 'addEventListener').mockImplementation(((_: string, next: typeof listener) => {
    listener = next;
    return { remove: jest.fn() };
  }) as never);
  const openSettings = jest.spyOn(Linking, 'openSettings').mockResolvedValue();
  permit({ status: 'denied', granted: false, canAskAgain: false });
  await open();
  expect(screen.getByText(CAMERA_REFUSED_TITLE)).toBeTruthy();
  expect(screen.getByText(CAMERA_REFUSED)).toBeTruthy();
  expect(screen.queryByTestId('take-photo')).toBeNull();
  await fireEvent.press(screen.getByTestId('open-settings'));
  expect(openSettings).toHaveBeenCalled();
  await act(async () => listener('active'));
  expect(refresh).toHaveBeenCalled();
  jest.restoreAllMocks();
});

it('takes a photo with the back camera once it is ready, without metadata', async () => {
  permit({ status: 'granted', granted: true });
  mockTake.mockResolvedValue({ uri: 'file:///taken.jpg' });
  await open();
  expect(mockCamera.facing).toBe('back');
  await fireEvent.press(screen.getByTestId('take-photo'));
  expect(onTake).not.toHaveBeenCalled();
  await act(async () => mockCamera.onCameraReady());
  await fireEvent.press(screen.getByTestId('take-photo'));
  await expect(onTake.mock.calls[0][0]()).resolves.toBe('file:///taken.jpg');
  expect(mockTake).toHaveBeenCalledWith(expect.objectContaining({ exif: false }));
});

it('says so when the camera does not start', async () => {
  permit({ status: 'granted', granted: true });
  await open();
  await act(async () => mockCamera.onMountError());
  expect(screen.getByText(CAMERA_FAILED)).toBeTruthy();
});
