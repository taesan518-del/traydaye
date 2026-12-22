import { Stack } from 'expo-router';

export default function MeLayout() {
  return (
    <Stack>
      <Stack.Screen name="index" options={{ title: 'Me' }} />
      <Stack.Screen name="settings" options={{ title: 'Settings' }} />
    </Stack>
  );
}
