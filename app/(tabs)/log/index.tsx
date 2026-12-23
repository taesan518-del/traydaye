import { useFocusEffect, useRouter } from 'expo-router';
import { useCallback, useState } from 'react';
import { AppState, StyleSheet, Text, View } from 'react-native';

import { fetchLog, type LogMonth } from '@/features/log/api';
import { categoryName } from '@/features/log/categories';
import { monthOf, today as currentDay } from '@/features/log/dates';
import { LOAD_FAILED, LOG_INTRO } from '@/features/log/messages';
import { MonthCalendar } from '@/features/log/MonthCalendar';
import { PhotoNotices } from '@/features/log/PhotoNotices';
import { usePhotoLinks } from '@/features/log/usePhotoLinks';
import { Body, Button, ErrorText, Heading, Screen } from '@/lib/ui';
import { spacing, type } from '@/theme';

export default function LogScreen() {
  const router = useRouter();
  const [today, setToday] = useState(currentDay);
  const [month, setMonth] = useState(() => monthOf(currentDay()));
  const [log, setLog] = useState<{ month: string; data: LogMonth } | null>(null);
  const [failed, setFailed] = useState(false);
  const [attempt, setAttempt] = useState(0);

  // Reloads whenever the tab comes to the front, the app returns, or the month changes.
  useFocusEffect(
    useCallback(() => {
      let active = true;
      let request = 0;
      function load() {
        const mine = ++request;
        setToday(currentDay());
        fetchLog(month)
          .then((data) => {
            if (!active || mine !== request) return;
            setLog({ month, data });
            setFailed(false);
          })
          .catch(() => {
            if (active && mine === request) setFailed(true);
          });
      }
      load();
      const subscription = AppState.addEventListener('change', (state) => {
        if (state === 'active') load();
      });
      return () => {
        active = false;
        subscription.remove();
      };
      // `attempt` changes when the member taps Try again.
      // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [month, attempt]),
  );

  const reload = useCallback(() => setAttempt((count) => count + 1), []);
  const data = log?.data;
  const shown = log?.month === month ? log.data : null;
  const links = usePhotoLinks((shown?.days ?? []).map((day) => day.latest).join(','));

  return (
    <Screen testID="log-screen" underHeader>
      <PhotoNotices onFound={reload} />
      <Body>{LOG_INTRO}</Body>
      <View style={styles.totals}>
        <Total label="Total trays" value={data?.total} testID="total-trays" />
        <Total label="Total weeks logged" value={data?.weeks} testID="total-weeks" />
      </View>
      <Button title="Log a tray" testID="log-a-tray" onPress={() => router.push('/log/new')} />
      {failed ? (
        <>
          <ErrorText testID="log-error">{LOAD_FAILED}</ErrorText>
          <Button title="Try again" kind="secondary" onPress={reload} />
        </>
      ) : null}
      <MonthCalendar
        month={month}
        today={today}
        days={shown?.days ?? []}
        links={links}
        onMonth={setMonth}
        onDay={(day) => router.push({ pathname: '/log/day/[date]', params: { date: day } })}
      />
      <Heading>{month.slice(0, 4)} by category</Heading>
      {shown && shown.categories.length === 0 ? <Body>No trays logged in {month.slice(0, 4)}.</Body> : null}
      {shown?.categories.map(({ category, count }) => (
        <View key={category} style={styles.row} accessible accessibilityLabel={`${categoryName(category)}: ${count}`}>
          <Text style={type.body}>{categoryName(category)}</Text>
          <Text style={type.body} testID={`category-${category}`}>{count}</Text>
        </View>
      ))}
    </Screen>
  );
}

function Total({ label, value, testID }: { label: string; value?: number; testID: string }) {
  return (
    <View style={styles.total}>
      <Text style={type.number} testID={testID}>{value ?? '–'}</Text>
      <Text style={type.small}>{label}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  totals: { flexDirection: 'row', gap: spacing.lg },
  total: { flex: 1 },
  row: { flexDirection: 'row', justifyContent: 'space-between' },
});
