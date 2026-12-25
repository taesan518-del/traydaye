import { useRouter } from 'expo-router';
import { useState } from 'react';
import { Alert } from 'react-native';

import { deleteAccount } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import { DELETE_UNCONFIRMED_MESSAGE } from '@/features/auth/messages';
import { Body, Button, ErrorText, Screen } from '@/lib/ui';

export default function SettingsScreen() {
  const router = useRouter();
  const { signOut } = useAuth();
  const [busy, setBusy] = useState(false);
  const [unconfirmed, setUnconfirmed] = useState(false);

  async function onDelete() {
    setBusy(true);
    setUnconfirmed(false);
    try {
      // Resolves only once the server confirms the account is gone; it then signs out, which
      // returns the app to the email screen.
      await deleteAccount();
    } catch {
      // Any other outcome, including a 401, means deletion is unconfirmed.
      setUnconfirmed(true);
      setBusy(false);
    }
  }

  function confirmDelete() {
    Alert.alert(
      'Delete your account?',
      "This removes your profile, friends, trays and photos straight away. You can join again later, but as a new member.",
      [
        { text: 'Cancel', style: 'cancel' },
        { text: 'Delete', style: 'destructive', onPress: () => void onDelete() },
      ],
    );
  }

  return (
    <Screen testID="settings-screen" underHeader>
      <Button
        title="Privacy notice"
        kind="secondary"
        testID="privacy-link"
        onPress={() => router.push('/me/privacy')}
      />
      <Button
        title="Blocked members"
        kind="secondary"
        testID="blocked-link"
        onPress={() => router.push('/me/blocked')}
      />
      <Button title="Sign out" kind="secondary" testID="sign-out" onPress={() => void signOut()} />
      <Body>Deleting your account removes your profile, friends, trays and photos, and signs you out on every device.</Body>
      <ErrorText testID="delete-error">{unconfirmed ? DELETE_UNCONFIRMED_MESSAGE : null}</ErrorText>
      <Button
        title={unconfirmed ? 'Try deleting again' : 'Delete account'}
        kind="danger"
        testID="delete-account"
        busy={busy}
        onPress={confirmDelete}
      />
      {unconfirmed ? (
        <Button
          title="Sign in again"
          kind="secondary"
          testID="delete-sign-in-again"
          onPress={() => void signOut()}
        />
      ) : null}
    </Screen>
  );
}
