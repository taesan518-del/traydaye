import { Tabs } from 'expo-router';

// Placeholder tabs with default styling. The visual design arrives in a later slice.
export default function TabsLayout() {
  return (
    <Tabs>
      <Tabs.Screen name="hall" options={{ title: 'Hall', tabBarButtonTestID: 'tab-hall' }} />
      <Tabs.Screen name="log" options={{ title: 'Log', tabBarButtonTestID: 'tab-log' }} />
      <Tabs.Screen name="me" options={{ title: 'Me', headerShown: false, tabBarButtonTestID: 'tab-me' }} />
    </Tabs>
  );
}
