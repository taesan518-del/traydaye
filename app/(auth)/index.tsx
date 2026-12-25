import { Stack, useRouter } from 'expo-router';
import { useState } from 'react';

import { requestCode, type CodeResult } from '@/features/auth/api';
import {
  BUSY_MESSAGE,
  INVALID_EMAIL_MESSAGE,
  NETWORK_LIMIT_MESSAGE,
  NETWORK_MESSAGE,
  WAIT_TO_RESEND_MESSAGE,
} from '@/features/auth/messages';
import { isValidEmail, normalizeEmail } from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Screen, Title } from '@/lib/ui';

const REFUSALS: Partial<Record<CodeResult, string>> = {
  wait: WAIT_TO_RESEND_MESSAGE,
  busy: BUSY_MESSAGE,
  network_limit: NETWORK_LIMIT_MESSAGE,
};

/** Step 1, for new and returning members alike: the email address. */
export default function EmailScreen() {
  const router = useRouter();
  const [input, setInput] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  // The address a code was refused for. An earlier code to it may still work.
  const [refused, setRefused] = useState<string | null>(null);

  async function onContinue() {
    if (busy) return;
    const email = normalizeEmail(input);
    setError(null);
    setRefused(null);
    if (!isValidEmail(email)) {
      setError(INVALID_EMAIL_MESSAGE);
      return;
    }
    setBusy(true);
    try {
      const result = await requestCode(email);
      const refusal = REFUSALS[result];
      if (result === 'invalid_email') setError(INVALID_EMAIL_MESSAGE);
      else if (refusal) {
        setError(refusal);
        setRefused(email);
      }
      // recently_sent and address_limit: the last code that went out still works.
      else router.push({ pathname: '/verify', params: { email } });
    } catch {
      setError(NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen testID="email-screen">
      <Stack.Screen options={{ headerShown: false }} />
      <Title>TrayDaye</Title>
      <Body>Enter your email to join or sign in. We&apos;ll send you a 6-digit code.</Body>
      <Field
        label="Email"
        testID="email-input"
        value={input}
        onChangeText={setInput}
        // So that the answer is always about the address in the box.
        editable={!busy}
        keyboardType="email-address"
        autoCapitalize="none"
        autoCorrect={false}
        autoComplete="email"
        textContentType="emailAddress"
        returnKeyType="send"
        onSubmitEditing={() => void onContinue()}
      />
      <ErrorText testID="email-error">{error}</ErrorText>
      <Button title="Send code" testID="email-continue" busy={busy} onPress={() => void onContinue()} />
      {refused && refused === normalizeEmail(input) ? (
        <Button
          title="I already have a code"
          kind="secondary"
          testID="have-code"
          onPress={() => router.push({ pathname: '/verify', params: { email: refused } })}
        />
      ) : null}
      <Button title="Privacy notice" kind="secondary" testID="privacy-link" onPress={() => router.push('/privacy')} />
    </Screen>
  );
}
