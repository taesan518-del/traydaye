import { Redirect, useLocalSearchParams } from 'expo-router';
import { useState } from 'react';

import { requestCode, TooManyTriesError, verifyCode } from '@/features/auth/api';
import {
  ADDRESS_LIMIT_MESSAGE,
  BUSY_MESSAGE,
  INVALID_EMAIL_MESSAGE,
  NETWORK_LIMIT_MESSAGE,
  NETWORK_MESSAGE,
  RECENTLY_SENT_MESSAGE,
  TOO_MANY_TRIES_MESSAGE,
  WAIT_TO_RESEND_MESSAGE,
  WRONG_CODE_MESSAGE,
} from '@/features/auth/messages';
import { isValidOtp, normalizeOtp, OTP_LENGTH } from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Screen, Title } from '@/lib/ui';

/** Step 2: the one-time code from Supabase Auth. A successful check signs the user in. */
export default function VerifyScreen() {
  const { email } = useLocalSearchParams<{ email?: string }>();
  const [input, setInput] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  if (!email) return <Redirect href="/" />;
  const address = email;

  async function onVerify() {
    const token = normalizeOtp(input);
    setError(null);
    setNotice(null);
    if (!isValidOtp(token)) {
      setError(WRONG_CODE_MESSAGE);
      return;
    }
    setBusy(true);
    try {
      if (!(await verifyCode(address, token))) setError(WRONG_CODE_MESSAGE);
      // On success the session changes and the root layout moves on.
    } catch (failure) {
      setError(failure instanceof TooManyTriesError ? TOO_MANY_TRIES_MESSAGE : NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  async function onResend() {
    setError(null);
    setNotice(null);
    try {
      const result = await requestCode(address);
      if (result === 'sent') setNotice('We sent a new code.');
      else if (result === 'recently_sent') setNotice(RECENTLY_SENT_MESSAGE);
      else if (result === 'wait') setNotice(WAIT_TO_RESEND_MESSAGE);
      else if (result === 'busy') setNotice(BUSY_MESSAGE);
      else if (result === 'address_limit') setNotice(ADDRESS_LIMIT_MESSAGE);
      else if (result === 'network_limit') setNotice(NETWORK_LIMIT_MESSAGE);
      else setError(INVALID_EMAIL_MESSAGE);
    } catch {
      setError(NETWORK_MESSAGE);
    }
  }

  return (
    <Screen testID="verify-screen" underHeader>
      <Title>Check your email</Title>
      <Body>Enter the 6-digit code we sent to {address}.</Body>
      <Field
        label="Code"
        testID="otp-input"
        value={input}
        onChangeText={(text) => setInput(normalizeOtp(text))}
        keyboardType="number-pad"
        autoComplete="one-time-code"
        textContentType="oneTimeCode"
        maxLength={OTP_LENGTH}
        returnKeyType="done"
        onSubmitEditing={() => void onVerify()}
      />
      <ErrorText testID="otp-error">{error}</ErrorText>
      {notice ? <Body>{notice}</Body> : null}
      <Button title="Verify" testID="otp-continue" busy={busy} onPress={() => void onVerify()} />
      <Button title="Send a new code" kind="secondary" testID="otp-resend" onPress={() => void onResend()} />
    </Screen>
  );
}
