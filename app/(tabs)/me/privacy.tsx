import { View } from 'react-native';

import { PRIVACY_NOTICE } from '@/features/privacy/notice';
import { Body, Heading, Screen } from '@/lib/ui';

export default function PrivacyScreen() {
  return (
    <Screen testID="privacy-screen" underHeader>
      {PRIVACY_NOTICE.map(({ heading, body }) => (
        <View key={heading}>
          <Heading>{heading}</Heading>
          <Body>{body}</Body>
        </View>
      ))}
    </Screen>
  );
}
