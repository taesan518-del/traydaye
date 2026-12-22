import { Redirect, useLocalSearchParams, useRouter } from 'expo-router';
import { useState } from 'react';

import { sendSignInCode, startSignUp } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import {
  INVALID_EMAIL_MESSAGE,
  NETWORK_MESSAGE,
  NO_ACCOUNT_MESSAGE,
  RATE_LIMITED_MESSAGE,
  USED_INVITE_MESSAGE,
  WAIT_TO_RESEND_MESSAGE,
} from '@/features/auth/messages';
import { isValidEmail, normalizeEmail } from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Screen, Title } from '@/lib/ui';

/** Step 2: the email address. New members come here with an invite; returning members without. */
export default function EmailScreen() {
  const router = useRouter();
  const { mode } = useLocalSearchParams<{ mode?: string }>();
  const returning = mode === 'returning';
  const { pendingInvite, setPendingInvite } = useAuth();
  // Pre-fill only when coming back to this step of a new sign-up.
  const [input, setInput] = useState(returning ? '' : (pendingInvite?.email ?? ''));
  const [error, setError] = useState<string | null>(null);
  const [noAccount, setNoAccount] = useState(false);
  const [busy, setBusy] = useState(false);

  if (!returning && !pendingInvite) return <Redirect href="/" />;

  async function onContinue() {
    const email = normalizeEmail(input);
    setError(null);
    setNoAccount(false);
    if (!isValidEmail(email)) {
      setError(INVALID_EMAIL_MESSAGE);
      return;
    }
    setBusy(true);
    try {
      if (returning) {
        if (!(await sendSignInCode(email))) {
          setError(NO_ACCOUNT_MESSAGE);
          setNoAccount(true);
          return;
        }
      } else if (pendingInvite) {
        const result = await startSignUp(pendingInvite.code, email);
        // recently_sent: a code for this email went out under a minute ago; it still works.
        if (result === 'wait') {
          setError(WAIT_TO_RESEND_MESSAGE);
          return;
        }
        if (result !== 'sent' && result !== 'recently_sent') {
          setError(result === 'rate_limited' ? RATE_LIMITED_MESSAGE : USED_INVITE_MESSAGE);
          return;
        }
        setPendingInvite({ code: pendingInvite.code, email });
      }
      router.push({ pathname: '/verify', params: { email } });
    } catch {
      setError(NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen testID="email-screen" underHeader>
      <Title>{returning ? 'Sign in' : 'Your email'}</Title>
      <Body>We&apos;ll email you a 6-digit code to confirm it&apos;s you.</Body>
      <Field
        label="Email"
        testID="email-input"
        value={input}
        onChangeText={setInput}
        keyboardType="email-address"
        autoCapitalize="none"
        autoCorrect={false}
        autoComplete="email"
        textContentType="emailAddress"
        returnKeyType="send"
        onSubmitEditing={() => void onContinue()}
      />
      <ErrorText testID="email-error">{error}</ErrorText>
      {noAccount ? (
        <Button
          title="Enter an invite code"
          testID="go-to-invite"
          onPress={() => router.replace('/')}
        />
      ) : (
        <Button title="Send code" testID="email-continue" busy={busy} onPress={() => void onContinue()} />
      )}
    </Screen>
  );
}
