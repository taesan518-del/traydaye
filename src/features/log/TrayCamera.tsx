import { CameraView, useCameraPermissions } from 'expo-camera';
import { useEffect, useRef, useState } from 'react';
import { AppState, Linking, StyleSheet, View } from 'react-native';

import { Body, Button, Heading } from '@/lib/ui';
import { colors, radius, spacing } from '@/theme';

import { CAMERA_FAILED, CAMERA_REFUSED, CAMERA_REFUSED_TITLE } from './messages';
import { standInPhoto } from './standInPhoto';

type Props = {
  busy: boolean;
  /** Takes the picture and hands over its temporary file. */
  onTake: (take: () => Promise<string>) => void;
};

/** The camera, or why it can't be used. The square shown is the part of the photo that is kept. */
export function TrayCamera(props: Props) {
  const standIn = standInPhoto();
  if (standIn) return <TakeButton busy={props.busy} onPress={() => props.onTake(async () => standIn)} />;
  return <RealCamera {...props} />;
}

function RealCamera({ busy, onTake }: Props) {
  const [permission, ask, refresh] = useCameraPermissions();
  const camera = useRef<CameraView>(null);
  const [state, setState] = useState<'starting' | 'ready' | 'failed'>('starting');
  const undecided = permission?.status === 'undetermined';

  useEffect(() => {
    if (undecided) void ask();
  }, [undecided, ask]);

  // The member may have changed it in Settings.
  useEffect(() => {
    const subscription = AppState.addEventListener('change', (next) => {
      if (next === 'active') void refresh();
    });
    return () => subscription.remove();
  }, [refresh]);

  if (!permission || undecided) return null;
  if (!permission.granted) {
    return (
      <View style={styles.refused} testID="camera-refused">
        <Heading>{CAMERA_REFUSED_TITLE}</Heading>
        <Body>{CAMERA_REFUSED}</Body>
        <Button title="Open Settings" testID="open-settings" onPress={() => void Linking.openSettings()} />
      </View>
    );
  }
  if (state === 'failed') return <Body testID="camera-failed">{CAMERA_FAILED}</Body>;

  async function take(): Promise<string> {
    const picture = await camera.current?.takePictureAsync({ quality: 1, exif: false });
    if (!picture) throw new Error('no picture');
    return picture.uri;
  }

  return (
    <>
      <View style={styles.frame}>
        <CameraView
          ref={camera}
          style={styles.fill}
          facing="back"
          testID="camera"
          onCameraReady={() => setState('ready')}
          onMountError={() => setState('failed')}
        />
      </View>
      <TakeButton busy={busy} disabled={state !== 'ready'} onPress={() => onTake(take)} />
    </>
  );
}

function TakeButton({ busy, disabled, onPress }: { busy: boolean; disabled?: boolean; onPress: () => void }) {
  return <Button title="Take photo" testID="take-photo" busy={busy} disabled={disabled} onPress={onPress} />;
}

const styles = StyleSheet.create({
  frame: { aspectRatio: 1, borderRadius: radius, overflow: 'hidden', backgroundColor: colors.surface },
  fill: { flex: 1 },
  refused: { gap: spacing.lg },
});
