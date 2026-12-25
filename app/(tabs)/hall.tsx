import { WelcomeOffer } from '@/features/friends/WelcomeOffer';
import { Body, Screen, Title } from '@/lib/ui';

export default function HallScreen() {
  return (
    <Screen testID="hall-screen" underHeader>
      <Title>Hall</Title>
      <WelcomeOffer />
      <Body>Your friends and their latest trays will appear here.</Body>
    </Screen>
  );
}
