import { useState } from 'react';
import { Alert } from 'react-native';

import { joinTrayDaye, type JoinResult } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import {
  FINDABLE_MESSAGE,
  SIGN_IN_AGAIN_MESSAGE,
  INVALID_NAME_MESSAGE,
  INVALID_USERNAME_MESSAGE,
  NETWORK_MESSAGE,
  USERNAME_TAKEN_MESSAGE,
} from '@/features/auth/messages';
import {
  isValidName,
  isValidUsername,
  NAME_LENGTH,
  normalizeName,
  normalizeUsername,
  USERNAME_LENGTH,
} from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Screen, Title } from '@/lib/ui';

const REFUSALS: Partial<Record<JoinResult, string>> = {
  invalid_name: INVALID_NAME_MESSAGE,
  invalid_username: INVALID_USERNAME_MESSAGE,
  username_taken: USERNAME_TAKEN_MESSAGE,
  invalid_client: NETWORK_MESSAGE,
};

/**
 * Step 3: the name and username. Reached with a confirmed email and no finished profile, so also by
 * someone who closed the app half-way through joining, and by a member who joined with an invite,
 * who keeps the first name they have.
 */
export default function OnboardingScreen() {
  const { profile, refreshProfile, signOut } = useAuth();
  const [first, setFirst] = useState(profile?.first_name ?? '');
  const [last, setLast] = useState('');
  const [username, setUsername] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function onJoin() {
    if (busy) return;
    const names = {
      firstName: normalizeName(first),
      lastName: normalizeName(last),
      username: normalizeUsername(username),
    };
    setError(null);
    if (!isValidName(names.firstName) || !isValidName(names.lastName)) {
      setError(INVALID_NAME_MESSAGE);
      return;
    }
    if (!isValidUsername(names.username)) {
      setError(INVALID_USERNAME_MESSAGE);
      return;
    }
    setBusy(true);
    try {
      const result = await joinTrayDaye(names);
      const refusal = REFUSALS[result];
      if (refusal) setError(refusal);
      else if (result === 'email_unverified') {
        // The unfinished account is gone, so this session leads nowhere: back to the email screen.
        Alert.alert(SIGN_IN_AGAIN_MESSAGE);
        await signOut();
      }
      // Joined here or elsewhere, or being deleted: the reload moves the app to the right screen.
      else await refreshProfile();
    } catch {
      setError(NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen testID="profile-screen">
      <Title>Your profile</Title>
      <Body>{FINDABLE_MESSAGE}</Body>
      <Field
        label="First name"
        testID="first-name-input"
        value={first}
        onChangeText={setFirst}
        editable={!profile}
        maxLength={NAME_LENGTH}
        autoCapitalize="words"
        autoCorrect={false}
        autoComplete="given-name"
        textContentType="givenName"
        returnKeyType="next"
      />
      <Field
        label="Last name"
        testID="last-name-input"
        value={last}
        onChangeText={setLast}
        maxLength={NAME_LENGTH}
        autoCapitalize="words"
        autoCorrect={false}
        autoComplete="family-name"
        textContentType="familyName"
        returnKeyType="next"
      />
      <Field
        label="Username"
        testID="username-input"
        value={username}
        onChangeText={(text) => setUsername(normalizeUsername(text))}
        maxLength={USERNAME_LENGTH}
        autoCapitalize="none"
        autoCorrect={false}
        autoComplete="off"
        returnKeyType="done"
        onSubmitEditing={() => void onJoin()}
      />
      <ErrorText testID="profile-error">{error}</ErrorText>
      <Button title="Join TrayDaye" testID="join-button" busy={busy} onPress={() => void onJoin()} />
      <Button title="Use a different email" kind="secondary" testID="sign-out" onPress={() => void signOut()} />
    </Screen>
  );
}
