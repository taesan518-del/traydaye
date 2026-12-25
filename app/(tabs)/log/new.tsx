import { Image } from 'expo-image';
import { useLocalSearchParams, useRouter } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { AppState, Pressable, StyleSheet, Text, View } from 'react-native';

import { fetchLog, saveTray } from '@/features/log/api';
import { CATEGORIES, categoryName, orderCategories, type Category } from '@/features/log/categories';
import { dayName, isDay, monthOf, savedAt, today as currentDay } from '@/features/log/dates';
import {
  CHOOSE_CATEGORY,
  PHOTO_CLEARED,
  PHOTO_FAILED,
  RETAKE_GONE,
  RETAKE_KEEPS,
  SAVE_BUSY,
  SAVE_CLEARED,
  SAVE_DELETED,
  SAVE_REFUSED,
  SAVE_UNCONFIRMED,
  SETUPS_ONLY,
} from '@/features/log/messages';
import { MonthCalendar } from '@/features/log/MonthCalendar';
import { clearTemporaryPhotos, preparePhoto } from '@/features/log/preparePhoto';
import { newSaveKey } from '@/features/log/saveKey';
import { TrayCamera } from '@/features/log/TrayCamera';
import { GEMINI_SHORT } from '@/features/privacy/notice';
import { Body, Button, ErrorText, Heading, Screen } from '@/lib/ui';
import { colors, radius, spacing, type } from '@/theme';

const ANSWERS = { busy: SAVE_BUSY, deleted: SAVE_DELETED, gone: RETAKE_GONE, refused: SAVE_REFUSED };

// The privacy rules delete a photo that hasn't passed its check, so this screen's copy can't stay
// either. Once a save may have reached the server, it is kept only long enough to send it again.
const UNSENT_LIFETIME = 60 * 60 * 1000;
const UNCONFIRMED_LIFETIME = 10 * 60 * 1000;

/** Take a photo, pick a category, save. The photo is held in memory until then. */
export default function NewTrayScreen() {
  const router = useRouter();
  const [today] = useState(currentDay);
  // Set when a deleted photo is retaken: the entry, and what it says. The server keeps those.
  const retake = useLocalSearchParams<{ retake?: string; category?: string; date?: string; saved?: string }>();
  const [saveKey, setSaveKey] = useState(newSaveKey);
  const [photo, setPhoto] = useState<string | null>(null);
  const [category, setCategory] = useState<Category | null>(
    () => CATEGORIES.find(({ id }) => id === retake.category)?.id ?? null,
  );
  const [date, setDate] = useState(() => (isDay(retake.date) && (retake.retake || retake.date <= today) ? retake.date : today));
  const [month, setMonth] = useState(() => monthOf(date));
  const [pickingDate, setPickingDate] = useState(false);
  const [recent, setRecent] = useState<Category[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<'photo' | 'save' | null>(null);
  // After a save with no clear answer, only the very same tray may be sent again: it may already
  // be in the log, and changes to it would be lost.
  const [unconfirmed, setUnconfirmed] = useState(false);
  // When the photo held here goes, saved or not.
  const [photoUntil, setPhotoUntil] = useState(0);
  // A retake whose entry is gone, or was retaken elsewhere, can never be saved.
  const [ended, setEnded] = useState(false);
  const mounted = useRef(true);
  const locked = busy !== null || unconfirmed;

  useEffect(() => {
    mounted.current = true;
    clearTemporaryPhotos();
    // The order of the categories is a convenience; without it they keep their usual order.
    fetchLog(monthOf(currentDay())).then(
      (log) => {
        if (mounted.current) setRecent(log.recent);
      },
      () => undefined,
    );
    return () => {
      mounted.current = false;
    };
  }, []);

  useEffect(() => {
    const forgetSave = () => {
      setUnconfirmed(false);
      setSaveKey(newSaveKey());
      setError(unconfirmed ? SAVE_CLEARED : PHOTO_CLEARED);
    };
    if (!photo) {
      // Cleared during a save that then had no clear answer.
      if (unconfirmed && busy === null) forgetSave();
      return;
    }
    const clearIfDue = () => {
      if (Date.now() < photoUntil) return;
      setPhoto(null);
      // A save in progress has its own copy, and is left to finish.
      if (busy !== 'save') forgetSave();
    };
    clearIfDue();
    const timer = setTimeout(clearIfDue, Math.max(0, photoUntil - Date.now()));
    // Timers stand still while the app is in the background.
    const subscription = AppState.addEventListener('change', (state) => {
      if (state === 'active') clearIfDue();
    });
    return () => {
      clearTimeout(timer);
      subscription.remove();
    };
  }, [photo, busy, photoUntil, unconfirmed]);

  function markUnconfirmed() {
    setUnconfirmed(true);
    setPhotoUntil((until) => Math.min(until, Date.now() + UNCONFIRMED_LIFETIME));
  }

  async function onTake(take: () => Promise<string>) {
    setError(null);
    setBusy('photo');
    try {
      setPhoto(await preparePhoto(await take()));
      setPhotoUntil(Date.now() + UNSENT_LIFETIME);
    } catch {
      clearTemporaryPhotos();
      setError(PHOTO_FAILED);
    } finally {
      setBusy(null);
    }
  }

  async function onSave() {
    if (!photo) return;
    if (!category && !retake.retake) {
      setError(CHOOSE_CATEGORY);
      return;
    }
    setError(null);
    setBusy('save');
    try {
      const result = await saveTray({ saveKey, category: category ?? 'other', date, photo, retakeOf: retake.retake });
      if (result === 'saved') {
        if (mounted.current) router.dismissTo('/log');
        return;
      }
      if (result === 'busy') {
        markUnconfirmed();
      } else {
        setUnconfirmed(false);
        // Settled for good, so whatever is sent next is a new tray.
        setSaveKey(newSaveKey());
        // The entry is gone, so it must be photographed again on purpose.
        if (result === 'deleted' || result === 'gone') {
          setPhoto(null);
          setEnded(Boolean(retake.retake));
        }
      }
      setError(ANSWERS[result]);
    } catch {
      markUnconfirmed();
      setError(SAVE_UNCONFIRMED);
    }
    setBusy(null);
  }

  if (ended) {
    return (
      <Screen testID="new-tray-screen" underHeader>
        <ErrorText testID="save-error">{error}</ErrorText>
        <Button title="Back to your log" testID="back-to-log" onPress={() => router.dismissTo('/log')} />
      </Screen>
    );
  }

  return (
    <Screen testID="new-tray-screen" underHeader>
      <Heading>{SETUPS_ONLY}</Heading>
      {photo ? (
        <>
          <Image
            source={{ uri: `data:image/jpeg;base64,${photo}` }}
            cachePolicy="none"
            style={styles.preview}
            accessibilityLabel="Your photo"
            accessible
            testID="photo-preview"
          />
          <Button
            title="Retake"
            kind="secondary"
            testID="retake-photo"
            disabled={locked}
            onPress={() => {
              setPhoto(null);
              setError(null);
            }}
          />
        </>
      ) : busy === 'save' ? null : (
        <TrayCamera busy={busy === 'photo'} onTake={(take) => void onTake(take)} />
      )}
      <Body>{GEMINI_SHORT}</Body>

      {retake.retake ? (
        <Body testID="retake-entry">
          {category ? `${categoryName(category)}, ${dayName(date)}${savedAt(retake.saved)}. ` : ''}
          {RETAKE_KEEPS}
        </Body>
      ) : (
        <>
          <Heading>Category</Heading>
          <View style={styles.categories}>
            {orderCategories(recent).map(({ id, name }) => (
              <Pressable
                key={id}
                testID={`choose-${id}`}
                accessibilityRole="button"
                accessibilityState={{ selected: id === category, disabled: locked }}
                disabled={locked}
                onPress={() => {
                  setCategory(id);
                  setError(null);
                }}
                style={[styles.category, id === category && styles.chosen]}
              >
                <Text style={[type.body, id === category && styles.chosenText]}>{name}</Text>
              </Pressable>
            ))}
          </View>

          <Heading>Date</Heading>
          <Button
            title={date === today ? `Today, ${dayName(date)}` : dayName(date)}
            kind="secondary"
            testID="change-date"
            disabled={locked}
            onPress={() => setPickingDate((open) => !open)}
          />
          {pickingDate && !locked ? (
            <MonthCalendar
              month={month}
              today={today}
              selected={date}
              onMonth={setMonth}
              onDay={(day) => {
                setDate(day);
                setPickingDate(false);
              }}
            />
          ) : null}
        </>
      )}

      <ErrorText testID="save-error">{error}</ErrorText>
      <Button
        title={unconfirmed ? 'Save again' : 'Save'}
        testID="save-tray"
        busy={busy === 'save'}
        disabled={!photo || busy !== null}
        onPress={() => void onSave()}
      />
    </Screen>
  );
}

const styles = StyleSheet.create({
  preview: { aspectRatio: 1, borderRadius: radius },
  categories: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  category: {
    minHeight: 44,
    justifyContent: 'center',
    paddingHorizontal: spacing.md,
    borderRadius: radius,
    backgroundColor: colors.surface,
  },
  chosen: { backgroundColor: colors.primary },
  chosenText: { color: colors.onPrimary },
});
