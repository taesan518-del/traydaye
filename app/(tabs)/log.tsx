import { Body, Screen, Title } from '@/lib/ui';

export default function LogScreen() {
  return (
    <Screen testID="log-screen" underHeader>
      <Title>Log</Title>
      <Body>Your tray set-ups will appear here.</Body>
    </Screen>
  );
}
