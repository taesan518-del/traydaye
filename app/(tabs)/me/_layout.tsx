import { Stack } from 'expo-router';

export default function MeLayout() {
  return (
    <Stack>
      <Stack.Screen name="index" options={{ title: 'Me' }} />
      <Stack.Screen name="friends" options={{ title: 'Friends' }} />
      <Stack.Screen name="find" options={{ title: 'Find members' }} />
      <Stack.Screen name="person/[id]" options={{ title: 'Member' }} />
      <Stack.Screen name="settings" options={{ title: 'Settings' }} />
      <Stack.Screen name="blocked" options={{ title: 'Blocked members' }} />
      <Stack.Screen name="privacy" options={{ title: 'Privacy notice' }} />
    </Stack>
  );
}
