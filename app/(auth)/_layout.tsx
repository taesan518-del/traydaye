import { Stack } from 'expo-router';

export default function AuthLayout() {
  return <Stack screenOptions={{ headerTitle: '', headerShadowVisible: false, headerBackTitle: 'Back' }} />;
}
