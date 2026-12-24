import { Stack } from 'expo-router';
import { StatusBar } from 'expo-status-bar';

import { AuthProvider, useAuth } from '@/features/auth/AuthProvider';
import { initSentry, Sentry } from '@/lib/sentry';
import { Body, Button, Loading, Screen, Title } from '@/lib/ui';

initSentry();

function RootNavigator() {
  const { stage, profileError, refreshProfile } = useAuth();

  if (profileError) {
    return (
      <Screen>
        <Title>Can&apos;t connect</Title>
        <Body>Check your connection and try again.</Body>
        <Button title="Try again" onPress={() => void refreshProfile()} />
      </Screen>
    );
  }

  if (stage === 'loading') return <Loading />;

  return (
    <Stack screenOptions={{ headerShown: false }}>
      <Stack.Protected guard={stage === 'signed_out'}>
        <Stack.Screen name="(auth)" />
      </Stack.Protected>
      <Stack.Protected guard={stage === 'needs_profile'}>
        <Stack.Screen name="onboarding" />
      </Stack.Protected>
      <Stack.Protected guard={stage === 'member'}>
        <Stack.Screen name="(tabs)" />
      </Stack.Protected>
      <Stack.Protected guard={stage === 'deleting'}>
        <Stack.Screen name="deleting" />
      </Stack.Protected>
    </Stack>
  );
}

function RootLayout() {
  return (
    <AuthProvider>
      <StatusBar style="dark" />
      <RootNavigator />
    </AuthProvider>
  );
}

export default Sentry.wrap(RootLayout);
