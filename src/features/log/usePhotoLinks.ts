import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { AppState } from 'react-native';

import { fetchPhotoLinks, type PhotoLink } from './api';

const RENEW_BEFORE_MS = 15_000;
const RETRY_MS = 5_000;

type Links = Record<string, PhotoLink>;

function live(links: Links, now: number): Links {
  return Object.fromEntries(Object.entries(links).filter(([, link]) => link.expiresAt > now));
}

/**
 * Links for the photos on the screen in front. They are renewed shortly before they expire. If
 * that fails, each photo gives way to a placeholder when its link runs out (privacy-rules.md,
 * Display expiry). Pass a comma-separated list so that an unchanged list doesn't reload.
 */
export function usePhotoLinks(ids: string): Links {
  const [links, setLinks] = useState<Links>({});

  useFocusEffect(
    useCallback(() => {
      if (!ids) return;
      let active = true;
      let request = 0;
      let renew: ReturnType<typeof setTimeout> | undefined;
      let expire: ReturnType<typeof setTimeout> | undefined;

      // Each photo goes when its own link runs out, whatever renewal is doing.
      function dropWhenDue(shown: Links) {
        clearTimeout(expire);
        const ends = Object.values(shown).map((link) => link.expiresAt);
        if (ends.length === 0) return;
        expire = setTimeout(() => {
          const left = live(shown, Date.now());
          setLinks(left);
          dropWhenDue(left);
        }, Math.max(Math.min(...ends) - Date.now(), 0));
      }

      async function load() {
        clearTimeout(renew);
        const mine = ++request;
        const superseded = () => !active || mine !== request;
        let wait = RETRY_MS;
        try {
          const all = await fetchPhotoLinks(ids.split(','));
          if (superseded()) return;
          // A slow answer can hold links that have already run out.
          const next = live(all, Date.now());
          setLinks(next);
          dropWhenDue(next);
          const ends = Object.values(next).map((link) => link.expiresAt);
          // Nothing can be shown, unless the answer was merely slow.
          if (Object.keys(all).length === 0) return;
          const first = ends.length > 0 ? Math.min(...ends) - Date.now() : 0;
          wait = Math.max(first - RENEW_BEFORE_MS, RETRY_MS);
        } catch {
          if (superseded()) return;
          setLinks((shown) => live(shown, Date.now()));
        }
        clearTimeout(renew);
        renew = setTimeout(() => void load(), wait);
      }

      void load();
      // Timers stop in the background, so drop what expired there before asking again.
      const subscription = AppState.addEventListener('change', (state) => {
        if (state !== 'active') return;
        setLinks((shown) => live(shown, Date.now()));
        void load();
      });
      return () => {
        active = false;
        clearTimeout(renew);
        clearTimeout(expire);
        subscription.remove();
        setLinks({});
      };
    }, [ids]),
  );

  return links;
}
