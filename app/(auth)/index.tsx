import { Stack, useRouter } from 'expo-router';
import { useState } from 'react';

import { checkInvite } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import { INVALID_INVITE_MESSAGE, NETWORK_MESSAGE, RATE_LIMITED_MESSAGE } from '@/features/auth/messages';
import { formatInviteCode, isValidInviteCode, normalizeInviteCode } from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Screen, Title } from '@/lib/ui';

/** Step 1 for a new member: the invite code. */
export default function InviteCodeScreen() {
  const router = useRouter();
  const { setPendingInvite } = useAuth();
  const [input, setInput] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function onContinue() {
    const code = normalizeInviteCode(input);
    setError(null);
    if (!isValidInviteCode(code)) {
      setError(INVALID_INVITE_MESSAGE);
      return;
    }
    setBusy(true);
    try {
      const result = await checkInvite(code);
      if (result === 'valid') {
        setPendingInvite({ code });
        router.push('/email');
      } else {
        setError(result === 'rate_limited' ? RATE_LIMITED_MESSAGE : INVALID_INVITE_MESSAGE);
      }
    } catch {
      setError(NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen testID="invite-screen">
      <Stack.Screen options={{ headerShown: false }} />
      <Title>TrayDaye</Title>
      <Body>TrayDaye is invite only. Enter the code San sent you.</Body>
      <Field
        label="Invite code"
        testID="invite-code-input"
        value={input}
        onChangeText={(text) => setInput(formatInviteCode(text))}
        autoCapitalize="characters"
        autoCorrect={false}
        autoComplete="off"
        maxLength={11}
        placeholder="ABCDE-23456"
        returnKeyType="next"
        onSubmitEditing={() => void onContinue()}
      />
      <ErrorText testID="invite-error">{error}</ErrorText>
      <Button title="Continue" testID="invite-continue" busy={busy} onPress={() => void onContinue()} />
      <Button
        title="Already a member? Sign in"
        kind="secondary"
        testID="sign-in-link"
        onPress={() => router.push({ pathname: '/email', params: { mode: 'returning' } })}
      />
    </Screen>
  );
}
