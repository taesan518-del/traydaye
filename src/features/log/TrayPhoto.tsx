import { Image } from 'expo-image';
import { StyleSheet, Text, View } from 'react-native';

import { colors, radius, spacing, type } from '@/theme';

import type { PhotoLink, Tray } from './api';
import { blockedMessage, CHECKING_PHOTO, PHOTO_EXPIRED, PHOTO_EXPIRING, PHOTO_UNAVAILABLE } from './messages';

/** A tray photo, kept in memory only and never written to the phone. */
export function PhotoImage({ id, link, label, testID }: { id: string; link: PhotoLink; label?: string; testID?: string }) {
  return (
    <Image
      source={{ uri: link.uri, cacheKey: id }}
      cachePolicy="memory"
      contentFit="cover"
      style={styles.fill}
      accessibilityLabel={label}
      accessible={Boolean(label)}
      testID={testID}
    />
  );
}

/** Whether the photo may no longer be shown. Only one that passed its check outlasts the cutoff. */
export function isGone(tray: Tray, now = Date.now()): boolean {
  if (tray.photo_purged_at !== null || tray.status === 'blocked') return true;
  return tray.status !== 'private' && Date.parse(tray.check_cutoff_at) <= now;
}

/** Whether the photo is still waiting for its check, or for a retry of it. */
export function isWaiting(tray: Tray, now = Date.now()): boolean {
  return (tray.status === 'checking' || tray.status === 'check_failed') && !isGone(tray, now);
}

function missingReason(tray: Tray): string {
  // Only the server knows that the photo is really gone.
  const confirmed = tray.photo_purged_at !== null;
  if (tray.status === 'blocked') return blockedMessage(tray.blocked_for, confirmed);
  if (confirmed) return PHOTO_EXPIRED;
  return isGone(tray) ? PHOTO_EXPIRING : PHOTO_UNAVAILABLE;
}

export function TrayPhoto({ tray, link, label }: { tray: Tray; link?: PhotoLink; label: string }) {
  return (
    <View style={styles.frame}>
      {link && !isGone(tray) ? (
        <PhotoImage id={tray.id} link={link} label={label} testID="tray-photo" />
      ) : (
        <Text style={styles.placeholder}>{missingReason(tray)}</Text>
      )}
      {isWaiting(tray) ? <Text style={styles.checking} testID="checking-photo">{CHECKING_PHOTO}</Text> : null}
    </View>
  );
}

/** On sign-out: no photo of the last account stays in memory. */
export function forgetPhotos(): void {
  void Image.clearMemoryCache();
}

const styles = StyleSheet.create({
  frame: {
    aspectRatio: 1,
    borderRadius: radius,
    overflow: 'hidden',
    backgroundColor: colors.surface,
    justifyContent: 'center',
  },
  fill: { width: '100%', height: '100%' },
  checking: {
    ...type.small,
    position: 'absolute',
    left: spacing.sm,
    bottom: spacing.sm,
    paddingHorizontal: spacing.sm,
    paddingVertical: spacing.xs,
    borderRadius: radius,
    overflow: 'hidden',
    color: colors.heading,
    backgroundColor: colors.background,
  },
  placeholder: { ...type.body, padding: spacing.xl, textAlign: 'center' },
});
