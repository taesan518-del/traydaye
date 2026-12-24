import { useFocusEffect, useRouter } from 'expo-router';
import { useCallback, useState } from 'react';
import { AppState } from 'react-native';

import { searchMembers, type SearchResult } from '@/features/friends/api';
import { LOAD_FAILED, NOBODY_FOUND, SEARCH_HINT, SLOW_DOWN } from '@/features/friends/messages';
import { PersonCard } from '@/features/friends/PersonCard';
import { Body, ErrorText, Field, Screen } from '@/lib/ui';

const PAUSE_MS = 400;

/** Searches as the member types, once they pause. Tapping someone opens their page. */
export default function FindScreen() {
  const router = useRouter();
  const [query, setQuery] = useState('');
  const [answer, setAnswer] = useState<{ query: string; result: SearchResult | 'failed' } | null>(null);
  const wanted = query.trim();
  const longEnough = wanted.replace(/^@+/, '').length >= 2;

  const [returns, setReturns] = useState(0);

  // Also searches again on coming back to the screen or the app, because the person just looked at may now be blocked.
  useFocusEffect(
    useCallback(() => {
      if (!longEnough) return;
      let active = true;
      const timer = setTimeout(() => {
        searchMembers(wanted)
          .then((result) => active && setAnswer({ query: wanted, result }))
          .catch(() => active && setAnswer({ query: wanted, result: 'failed' }));
      }, PAUSE_MS);
      const subscription = AppState.addEventListener('change', (state) => {
        if (state === 'active') setReturns((count) => count + 1);
      });
      return () => {
        active = false;
        subscription.remove();
        clearTimeout(timer);
        setAnswer(null);
      };
      // `returns` changes each time the app comes back.
      // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [wanted, longEnough, returns]),
  );

  // Never show the answer to something else than what is typed.
  const result = longEnough && answer?.query === wanted ? answer.result : null;
  const problem =
    result === 'failed' ? LOAD_FAILED : result && result.status === 'rate_limited' ? SLOW_DOWN : null;
  const people = result && result !== 'failed' && result.status === 'ok' ? result.people : null;

  return (
    <Screen testID="find-screen" underHeader>
      <Field
        label="Name or username"
        testID="find-input"
        value={query}
        onChangeText={setQuery}
        maxLength={100}
        autoFocus
        autoCapitalize="none"
        autoCorrect={false}
        autoComplete="off"
        returnKeyType="search"
      />
      {longEnough ? null : <Body testID="find-hint">{SEARCH_HINT}</Body>}
      <ErrorText testID="find-error">{problem}</ErrorText>
      {people && !people.length ? <Body testID="find-nobody">{NOBODY_FOUND}</Body> : null}
      {people?.map((person) => (
        <PersonCard
          key={person.id}
          person={person}
          onPress={() => router.push({ pathname: '/me/person/[id]', params: { id: person.id } })}
        />
      ))}
    </Screen>
  );
}
