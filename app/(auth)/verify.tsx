import { Redirect, useLocalSearchParams } from 'expo-router';
import { useState } from 'react';

import { sendSignInCode, startSignUp, verifyCode } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import {
  NETWORK_MESSAGE,
  NO_ACCOUNT_MESSAGE,
  RATE_LIMITED_MESSAGE,
  RECENTLY_SENT_MESSAGE,
  USED_INVITE_MESSAGE,
  WAIT_TO_RESEND_MESSAGE,
  WRONG_CODE_MESSAGE,
} from '@/features/auth/messages';
import { isValidOtp, normalizeOtp, OTP_LENGTH } from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Screen, Title } from '@/lib/ui';

/** Step 3: the one-time code from Supabase Auth. A successful check signs the user in. */
export default function VerifyScreen() {
  const { email } = useLocalSearchParams<{ email?: string }>();
  const { pendingInvite } = useAuth();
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
    } catch {
      setError(NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  async function onResend() {
    setError(null);
    setNotice(null);
    try {
      if (pendingInvite?.email === address) {
        // A new member: the server sends their code with the invite.
        const result = await startSignUp(pendingInvite.code, address);
        if (result === 'sent') setNotice('We sent a new code.');
        else if (result === 'recently_sent') setNotice(RECENTLY_SENT_MESSAGE);
        else if (result === 'wait') setNotice(WAIT_TO_RESEND_MESSAGE);
        else setError(result === 'rate_limited' ? RATE_LIMITED_MESSAGE : USED_INVITE_MESSAGE);
      } else if (await sendSignInCode(address)) {
        setNotice('We sent a new code.');
      } else {
        setError(NO_ACCOUNT_MESSAGE);
      }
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
