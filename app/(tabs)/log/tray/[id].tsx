import { useFocusEffect, useLocalSearchParams, useRouter } from 'expo-router';
import { useCallback, useState } from 'react';
import { Alert } from 'react-native';

import { deleteTray, fetchTray, type Tray } from '@/features/log/api';
import { categoryName } from '@/features/log/categories';
import { dayName } from '@/features/log/dates';
import { DELETE_TRAY_UNCONFIRMED, LOAD_FAILED } from '@/features/log/messages';
import { retakeOf } from '@/features/log/retake';
import { forgetPhotos, isGone, TrayPhoto } from '@/features/log/TrayPhoto';
import { useFreshTrays } from '@/features/log/useFreshTrays';
import { usePhotoLinks } from '@/features/log/usePhotoLinks';
import { Body, Button, ErrorText, Loading, Screen, Title } from '@/lib/ui';

export default function TrayScreen() {
  const router = useRouter();
  const { id } = useLocalSearchParams<{ id: string }>();
  // null: the tray no longer exists.
  const [tray, setTray] = useState<Tray | null | undefined>(undefined);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [settled, setSettled] = useState(0);
  const [busy, setBusy] = useState(false);
  const [unconfirmed, setUnconfirmed] = useState(false);

  useFocusEffect(
    useCallback(() => {
      let active = true;
      fetchTray(id).then(
        (found) => {
          if (!active) return;
          setTray(found);
          setFailed(false);
          setSettled((count) => count + 1);
        },
        () => {
          if (!active) return;
          setFailed(true);
          setSettled((count) => count + 1);
        },
      );
      return () => {
        active = false;
      };
      // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [id, attempt]),
  );
  const reload = useCallback(() => setAttempt((count) => count + 1), []);
  useFreshTrays(tray && !busy ? [tray] : [], settled, reload);
  // Asking for a link stops as soon as deletion starts.
  const links = usePhotoLinks(tray && !busy && !unconfirmed ? tray.id : '');

  async function onDelete() {
    setBusy(true);
    setUnconfirmed(false);
    try {
      await deleteTray(id);
      forgetPhotos();
      router.dismissTo('/log');
    } catch {
      // It may be gone already. The server hides it at once and finishes by itself; a retry is safe.
      setUnconfirmed(true);
      setBusy(false);
    }
  }

  function confirmDelete() {
    Alert.alert('Delete this tray?', 'This deletes the photo and the log entry. It can’t be undone.', [
      { text: 'Cancel', style: 'cancel' },
      { text: 'Delete', style: 'destructive', onPress: () => void onDelete() },
    ]);
  }

  if (failed && !tray) {
    return (
      <Screen testID="tray-screen" underHeader>
        <ErrorText>{LOAD_FAILED}</ErrorText>
        <Button title="Try again" kind="secondary" onPress={reload} />
      </Screen>
    );
  }
  if (tray === undefined) return <Loading />;
  if (tray === null) {
    return (
      <Screen testID="tray-screen" underHeader>
        <Body>This tray is no longer in your log.</Body>
      </Screen>
    );
  }
  return (
    <Screen testID="tray-screen" underHeader>
      <TrayPhoto tray={tray} link={links[tray.id]} label={`${categoryName(tray.procedure_category)} tray`} />
      <Title>{categoryName(tray.procedure_category)}</Title>
      <Body testID="tray-date">{dayName(tray.tray_date)}</Body>
      {isGone(tray) ? (
        <Button
          title="Retake"
          kind="secondary"
          testID="retake-tray"
          onPress={() => router.push(retakeOf(tray))}
        />
      ) : null}
      <ErrorText testID="delete-tray-error">{unconfirmed ? DELETE_TRAY_UNCONFIRMED : null}</ErrorText>
      <Button
        title={unconfirmed ? 'Try deleting again' : 'Delete tray'}
        kind="danger"
        testID="delete-tray"
        busy={busy}
        onPress={confirmDelete}
      />
    </Screen>
  );
}
