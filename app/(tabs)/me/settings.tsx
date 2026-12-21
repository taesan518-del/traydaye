import { useState } from 'react';
import { Alert } from 'react-native';

import { deleteAccount } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import { NETWORK_MESSAGE } from '@/features/auth/messages';
import { Body, Button, ErrorText, Screen } from '@/lib/ui';

export default function SettingsScreen() {
  const { signOut } = useAuth();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function onDelete() {
    setBusy(true);
    setError(null);
    try {
      // Signing out afterwards returns the app to the invite screen.
      await deleteAccount();
    } catch {
      setError(NETWORK_MESSAGE);
      setBusy(false);
    }
  }

  function confirmDelete() {
    Alert.alert(
      'Delete your account?',
      "This removes your profile straight away. To come back, you'll need a new invite from San.",
      [
        { text: 'Cancel', style: 'cancel' },
        { text: 'Delete', style: 'destructive', onPress: () => void onDelete() },
      ],
    );
  }

  return (
    <Screen testID="settings-screen" underHeader>
      <Button title="Sign out" kind="secondary" testID="sign-out" onPress={() => void signOut()} />
      <Body>Deleting your account removes your profile and signs you out on every device.</Body>
      <ErrorText testID="delete-error">{error}</ErrorText>
      <Button title="Delete account" kind="danger" testID="delete-account" busy={busy} onPress={confirmDelete} />
    </Screen>
  );
}
