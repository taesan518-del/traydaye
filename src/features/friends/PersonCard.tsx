import type { ReactNode } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { colors, radius, spacing, type } from '@/theme';

import type { Person } from './api';

export const fullName = (person: Person) => `${person.first_name} ${person.last_name}`;

/** A plain picture until avatars are drawn, then the name and username. Buttons go underneath. */
export function PersonCard({
  person,
  onPress,
  children,
}: {
  person: Person;
  onPress?: () => void;
  children?: ReactNode;
}) {
  return (
    <View style={styles.card}>
      <Pressable
        accessibilityRole={onPress ? 'button' : undefined}
        accessibilityLabel={`${fullName(person)}, @${person.username}`}
        disabled={!onPress}
        onPress={onPress}
        style={styles.row}
        testID={`person-${person.username}`}
      >
        <View style={styles.avatar}>
          <Text style={type.heading}>{person.first_name.slice(0, 1) + person.last_name.slice(0, 1)}</Text>
        </View>
        <View style={styles.names}>
          <Text style={type.heading}>{fullName(person)}</Text>
          <Text style={type.small}>{`@${person.username}`}</Text>
        </View>
      </Pressable>
      {children}
    </View>
  );
}

const styles = StyleSheet.create({
  card: { gap: spacing.md, padding: spacing.md, borderWidth: 1, borderColor: colors.border, borderRadius: radius },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  avatar: {
    width: 48,
    height: 48,
    borderRadius: 24,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: colors.surface,
  },
  names: { flex: 1 },
});
