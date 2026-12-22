import { Stack } from 'expo-router';

export const unstable_settings = { initialRouteName: 'index' };

export default function LogLayout() {
  return (
    <Stack>
      <Stack.Screen name="index" options={{ title: 'Log' }} />
      <Stack.Screen name="new" options={{ title: 'Log a tray' }} />
      <Stack.Screen name="day/[date]" options={{ title: 'Trays' }} />
      <Stack.Screen name="tray/[id]" options={{ title: 'Tray' }} />
    </Stack>
  );
}
