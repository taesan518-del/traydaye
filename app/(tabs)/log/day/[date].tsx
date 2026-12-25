import { Redirect, useFocusEffect, useLocalSearchParams, useRouter } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, Text } from 'react-native';

import { fetchDay, type Tray } from '@/features/log/api';
import { categoryName } from '@/features/log/categories';
import { dayName, isDay } from '@/features/log/dates';
import { LOAD_FAILED } from '@/features/log/messages';
import { TrayPhoto } from '@/features/log/TrayPhoto';
import { useFreshTrays } from '@/features/log/useFreshTrays';
import { usePhotoLinks } from '@/features/log/usePhotoLinks';
import { Body, Button, ErrorText, Screen, Title } from '@/lib/ui';
import { spacing, type } from '@/theme';

/** Every tray logged on one day, latest first. */
export default function DayScreen() {
  const router = useRouter();
  const { date } = useLocalSearchParams<{ date: string }>();
  const [trays, setTrays] = useState<Tray[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [settled, setSettled] = useState(0);

  useFocusEffect(
    useCallback(() => {
      if (!isDay(date)) return;
      let active = true;
      fetchDay(date).then(
        (found) => {
          if (!active) return;
          setTrays(found);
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
    }, [date, attempt]),
  );
  const reload = useCallback(() => setAttempt((count) => count + 1), []);
  useFreshTrays(trays ?? [], settled, reload);
  const links = usePhotoLinks((trays ?? []).map((tray) => tray.id).join(','));

  if (!isDay(date)) return <Redirect href="/log" />;
  return (
    <Screen testID="day-screen" underHeader>
      <Title>{dayName(date)}</Title>
      {failed ? (
        <>
          <ErrorText>{LOAD_FAILED}</ErrorText>
          <Button title="Try again" kind="secondary" onPress={reload} />
        </>
      ) : null}
      {trays?.length === 0 ? <Body>No trays on this day.</Body> : null}
      {trays?.map((tray, index) => (
        <Pressable
          key={tray.id}
          testID={`open-tray-${index}`}
          accessible
          accessibilityRole="button"
          accessibilityLabel={`Open ${categoryName(tray.procedure_category)} tray`}
          onPress={() => router.push({ pathname: '/log/tray/[id]', params: { id: tray.id } })}
          style={styles.tray}
        >
          <TrayPhoto tray={tray} link={links[tray.id]} label={`${categoryName(tray.procedure_category)} tray`} />
          <Text style={type.heading}>{categoryName(tray.procedure_category)}</Text>
        </Pressable>
      ))}
    </Screen>
  );
}

const styles = StyleSheet.create({ tray: { gap: spacing.sm } });
