import type { ReactNode } from 'react';
import {
  ActivityIndicator,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
  type TextInputProps,
} from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

// Plain placeholder components. The visual design arrives in a later slice.

/**
 * A scrolling screen. Set `underHeader` when a navigator header is shown above it: the header
 * already covers the top inset, and the scroll view adjusts for a translucent iOS header.
 */
export function Screen({
  children,
  testID,
  underHeader = false,
}: {
  children: ReactNode;
  testID?: string;
  underHeader?: boolean;
}) {
  return (
    <SafeAreaView
      style={styles.safe}
      testID={testID}
      edges={underHeader ? ['left', 'right'] : ['top', 'left', 'right', 'bottom']}
    >
      <KeyboardAvoidingView style={styles.flex} behavior={Platform.OS === 'ios' ? 'padding' : undefined}>
        <ScrollView
          contentContainerStyle={styles.content}
          contentInsetAdjustmentBehavior={underHeader ? 'automatic' : 'never'}
          keyboardShouldPersistTaps="handled"
        >
          {children}
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

export function Title({ children }: { children: ReactNode }) {
  return (
    <Text style={styles.title} accessibilityRole="header">
      {children}
    </Text>
  );
}

export function Body({ children, testID }: { children: ReactNode; testID?: string }) {
  return (
    <Text style={styles.body} testID={testID}>
      {children}
    </Text>
  );
}

export function ErrorText({ children, testID }: { children: ReactNode; testID?: string }) {
  if (!children) return null;
  return (
    <Text style={styles.error} testID={testID} accessibilityLiveRegion="polite">
      {children}
    </Text>
  );
}

export function Field(props: TextInputProps & { label: string }) {
  const { label, style, ...rest } = props;
  return (
    <View style={styles.field}>
      <Text style={styles.label}>{label}</Text>
      <TextInput accessibilityLabel={label} style={[styles.input, style]} {...rest} />
    </View>
  );
}

export function Button({
  title,
  onPress,
  busy = false,
  disabled = false,
  kind = 'primary',
  testID,
}: {
  title: string;
  onPress: () => void;
  busy?: boolean;
  disabled?: boolean;
  kind?: 'primary' | 'secondary' | 'danger';
  testID?: string;
}) {
  const inactive = busy || disabled;
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled: inactive, busy }}
      disabled={inactive}
      onPress={onPress}
      testID={testID}
      style={[styles.button, styles[kind], inactive && styles.inactive]}
    >
      {busy ? (
        <ActivityIndicator color={kind === 'secondary' ? '#222' : '#fff'} />
      ) : (
        <Text style={[styles.buttonText, kind === 'secondary' && styles.secondaryText]}>{title}</Text>
      )}
    </Pressable>
  );
}

export function Loading() {
  return (
    <View style={styles.center}>
      <ActivityIndicator />
    </View>
  );
}

const styles = StyleSheet.create({
  safe: { flex: 1, backgroundColor: '#fff' },
  flex: { flex: 1 },
  content: { padding: 24, gap: 16 },
  center: { flex: 1, alignItems: 'center', justifyContent: 'center', backgroundColor: '#fff' },
  title: { fontSize: 28, fontWeight: '600', color: '#111' },
  body: { fontSize: 16, lineHeight: 22, color: '#333' },
  error: { fontSize: 15, lineHeight: 21, color: '#b00020' },
  field: { gap: 6 },
  label: { fontSize: 14, color: '#555' },
  input: {
    borderWidth: 1,
    borderColor: '#ccc',
    borderRadius: 8,
    paddingHorizontal: 12,
    paddingVertical: 12,
    fontSize: 18,
    color: '#111',
  },
  button: { borderRadius: 8, paddingVertical: 14, alignItems: 'center' },
  primary: { backgroundColor: '#1f5fbf' },
  secondary: { backgroundColor: '#eee' },
  danger: { backgroundColor: '#b00020' },
  inactive: { opacity: 0.5 },
  buttonText: { color: '#fff', fontSize: 16, fontWeight: '600' },
  secondaryText: { color: '#222' },
});
