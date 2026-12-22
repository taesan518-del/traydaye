import { useState } from 'react';

import { deleteAccount } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import { ACCOUNT_DELETING_MESSAGE, DELETE_UNCONFIRMED_MESSAGE } from '@/features/auth/messages';
import { Body, Button, ErrorText, Screen, Title } from '@/lib/ui';

/**
 * Signed in to an account whose deletion started but wasn't confirmed, for example after a failed
 * attempt and a fresh sign-in. Nothing from the account is shown; the user can finish deleting.
 */
export default function DeletingScreen() {
  const { signOut } = useAuth();
  const [busy, setBusy] = useState(false);
  const [unconfirmed, setUnconfirmed] = useState(false);

  async function onFinish() {
    setBusy(true);
    setUnconfirmed(false);
    try {
      await deleteAccount();
    } catch {
      setUnconfirmed(true);
      setBusy(false);
    }
  }

  return (
    <Screen testID="deleting-screen">
      <Title>Deleting your account</Title>
      <Body>{ACCOUNT_DELETING_MESSAGE}</Body>
      <ErrorText testID="delete-error">{unconfirmed ? DELETE_UNCONFIRMED_MESSAGE : null}</ErrorText>
      <Button
        title="Finish deleting"
        kind="danger"
        testID="finish-deleting"
        busy={busy}
        onPress={() => void onFinish()}
      />
      <Button title="Sign out" kind="secondary" testID="sign-out" onPress={() => void signOut()} />
    </Screen>
  );
}
