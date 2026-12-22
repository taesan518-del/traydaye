import { useRouter } from 'expo-router';

import { useAuth } from '@/features/auth/AuthProvider';
import { Body, Button, Screen } from '@/lib/ui';

export default function MeScreen() {
  const router = useRouter();
  const { profile } = useAuth();
  return (
    <Screen testID="me-screen" underHeader>
      <Body testID="me-display-name">{profile?.display_name}</Body>
      <Button title="Settings" kind="secondary" testID="settings-link" onPress={() => router.push('/me/settings')} />
    </Screen>
  );
}
