import { useFocusEffect, useRouter } from 'expo-router';
import { useCallback, useRef, useState } from 'react';
import { AppState, StyleSheet, View } from 'react-native';

import { Body, Button, Heading } from '@/lib/ui';
import { colors, radius, spacing } from '@/theme';

import { fetchNotices, markNoticesSeen, type Notice } from './api';
import { categoryName } from './categories';
import { dayName, savedAt } from './dates';
import { blockedMessage, PHOTO_EXPIRED } from './messages';
import { retakeOf } from './retake';

// A check takes a few seconds, so look again soon after a save brings the member back here.
const LOOK_AGAIN_MS = [5_000, 20_000];

/**
 * Tells the owner, once, about each photo that was deleted. It stays until they tap OK or
 * save a retake, so a cancelled retake changes nothing.
 * `onFound` is called when there is a new one, because the calendar has changed too.
 */
export function PhotoNotices({ onFound }: { onFound?: () => void }) {
  const router = useRouter();
  const [notices, setNotices] = useState<Notice[]>([]);
  // A slow answer from before the tap must not bring a notice back.
  const seen = useRef(new Set<string>());
  const known = useRef(new Set<string>());

  useFocusEffect(
    useCallback(() => {
      let active = true;
      let asked = 0;
      let answered = 0;
      const look = () => {
        const mine = ++asked;
        // If this fails, the notice waits for the next time.
        fetchNotices().then(
          (found) => {
            // A slow answer never replaces that of a later look.
            if (!active || mine < answered) return;
            answered = mine;
            setNotices(found.filter((notice) => !seen.current.has(notice.id)));
            if (found.some((notice) => !known.current.has(notice.id))) onFound?.();
            found.forEach((notice) => known.current.add(notice.id));
          },
          () => undefined,
        );
      };
      look();
      const timers = LOOK_AGAIN_MS.map((wait) => setTimeout(look, wait));
      const subscription = AppState.addEventListener('change', (state) => {
        if (state === 'active') look();
      });
      return () => {
        active = false;
        timers.forEach(clearTimeout);
        subscription.remove();
      };
    }, [onFound]),
  );

  if (notices.length === 0) return null;

  async function onSeen(ids: string[]) {
    ids.forEach((id) => seen.current.add(id));
    setNotices((shown) => shown.filter((notice) => !ids.includes(notice.id)));
    // Not recorded means it shows again, which is better than never.
    await markNoticesSeen(ids).catch(() => ids.forEach((id) => seen.current.delete(id)));
  }

  return (
    <View style={styles.notice} testID="photo-notice">
      <Heading>{notices.length === 1 ? 'A photo was deleted' : `${notices.length} photos were deleted`}</Heading>
      {notices.map((notice) => (
        <View key={notice.id} style={styles.photo}>
          <Body>
            {categoryName(notice.procedure_category)}, {dayName(notice.tray_date)}
            {savedAt(notice.saved_at)}:{' '}
            {notice.purge_reason === 'unsafe' ? blockedMessage(notice.blocked_for) : PHOTO_EXPIRED}
          </Body>
          <Button
            title="Retake"
            testID={`retake-${notice.id}`}
            onPress={() => router.push(retakeOf(notice))}
          />
        </View>
      ))}
      <Button title="OK" kind="secondary" testID="photo-notice-ok" onPress={() => void onSeen(notices.map((notice) => notice.id))} />
    </View>
  );
}

const styles = StyleSheet.create({
  photo: { gap: spacing.sm },
  notice: { gap: spacing.md, padding: spacing.lg, borderRadius: radius, borderWidth: 1, borderColor: colors.border },
});
