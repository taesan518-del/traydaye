import { useFocusEffect } from 'expo-router';
import { useCallback, useRef, useState } from 'react';
import { AppState, StyleSheet, View } from 'react-native';

import { Body, Button, Heading } from '@/lib/ui';
import { colors, radius, spacing } from '@/theme';

import { fetchNotices, markNoticesSeen, type Notice } from './api';
import { categoryName } from './categories';
import { dayName } from './dates';
import { PHOTO_BLOCKED, PHOTO_EXPIRED } from './messages';

// A check takes a few seconds, so look again soon after a save brings the member back here.
const LOOK_AGAIN_MS = [5_000, 20_000];

/** Tells the owner, once, about each photo that was deleted. It stays until they tap OK. */
export function PhotoNotices() {
  const [notices, setNotices] = useState<Notice[]>([]);
  // A slow answer from before the tap must not bring a notice back.
  const seen = useRef(new Set<string>());

  useFocusEffect(
    useCallback(() => {
      let active = true;
      const look = () => {
        // If this fails, the notice waits for the next time.
        fetchNotices().then(
          (found) => {
            if (active) setNotices(found.filter((notice) => !seen.current.has(notice.id)));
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
    }, []),
  );

  if (notices.length === 0) return null;

  async function onSeen() {
    const ids = notices.map((notice) => notice.id);
    ids.forEach((id) => seen.current.add(id));
    setNotices([]);
    // Not recorded means it shows again, which is better than never.
    await markNoticesSeen(ids).catch(() => ids.forEach((id) => seen.current.delete(id)));
  }

  return (
    <View style={styles.notice} testID="photo-notice">
      <Heading>{notices.length === 1 ? 'A photo was deleted' : `${notices.length} photos were deleted`}</Heading>
      {notices.map((notice) => (
        <Body key={notice.id}>
          {categoryName(notice.procedure_category)}, {dayName(notice.tray_date)}:{' '}
          {notice.purge_reason === 'unsafe' ? PHOTO_BLOCKED : PHOTO_EXPIRED}
        </Body>
      ))}
      <Button title="OK" kind="secondary" testID="photo-notice-ok" onPress={() => void onSeen()} />
    </View>
  );
}

const styles = StyleSheet.create({
  notice: { gap: spacing.md, padding: spacing.lg, borderRadius: radius, borderWidth: 1, borderColor: colors.border },
});
