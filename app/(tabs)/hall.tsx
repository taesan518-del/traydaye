import { Body, Screen, Title } from '@/lib/ui';

export default function HallScreen() {
  return (
    <Screen testID="hall-screen" underHeader>
      <Title>Hall</Title>
      <Body>Your friends and their latest trays will appear here.</Body>
    </Screen>
  );
}
