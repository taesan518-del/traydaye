import { useFocusEffect } from 'expo-router';
import { useCallback } from 'react';
import { AppState } from 'react-native';

import type { Tray } from './api';
import { isWaiting } from './TrayPhoto';

const CHECKING_MS = 5_000;
const RETRY_MS = 60_000;

/**
 * Loads trays again while one of them is waiting for its check or its deletion, and when the app
 * returns, so that an open screen doesn't keep an old result. `loads` counts the loads, so that a
 * failed one is followed by another.
 */
export function useFreshTrays(trays: Tray[], loads: number, reload: () => void): void {
  const deleting = trays.some((tray) => tray.photo_purged_at === null && tray.status !== 'private' && !isWaiting(tray));
  const soon = deleting || trays.some((tray) => tray.status === 'checking');
  const wait = soon ? CHECKING_MS : trays.some((tray) => isWaiting(tray)) ? RETRY_MS : null;

  useFocusEffect(
    useCallback(() => {
      const timer = wait === null ? undefined : setTimeout(reload, wait);
      const subscription = AppState.addEventListener('change', (state) => {
        if (state === 'active') reload();
      });
      return () => {
        clearTimeout(timer);
        subscription.remove();
      };
      // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [wait, loads, reload]),
  );
}
