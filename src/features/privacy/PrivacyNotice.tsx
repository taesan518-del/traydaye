import { View } from 'react-native';

import { Body, Heading, Screen } from '@/lib/ui';

import { PRIVACY_NOTICE } from './notice';

export function PrivacyNotice() {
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
