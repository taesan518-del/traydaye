import { Pressable, StyleSheet, Text, View } from 'react-native';

import { colors, radius, spacing, type } from '@/theme';

import type { LogDay, PhotoLink } from './api';
import { addMonths, dayName, monthName, monthOf, weeksOf, type Day } from './dates';
import { PhotoImage } from './TrayPhoto';

const WEEKDAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

type Props = {
  month: Day;
  today: Day;
  onMonth: (month: Day) => void;
  onDay: (day: Day) => void;
  /** The log: days with trays, which are the only ones that open. */
  days?: LogDay[];
  links?: Record<string, PhotoLink>;
  /** Choosing a date: the chosen day. Any day up to today can be picked. */
  selected?: Day;
};

export function MonthCalendar({ month, today, onMonth, onDay, days, links = {}, selected }: Props) {
  const logged = new Map((days ?? []).map((day) => [day.date, day]));
  const isLatest = month >= monthOf(today);
  return (
    <View style={styles.calendar}>
      <View style={styles.header}>
        <Arrow label="Previous month" text="‹" testID="previous-month" onPress={() => onMonth(addMonths(month, -1))} />
        <Text style={type.heading} testID="calendar-month">{monthName(month)}</Text>
        <Arrow label="Next month" text="›" testID="next-month" disabled={isLatest} onPress={() => onMonth(addMonths(month, 1))} />
      </View>
      <View style={styles.week}>
        {WEEKDAYS.map((name) => (
          <Text key={name} style={styles.weekday}>{name}</Text>
        ))}
      </View>
      {weeksOf(month).map((week, index) => (
        <View key={index} style={styles.week}>
          {week.map((day, cell) => {
            if (!day) return <View key={cell} style={styles.day} />;
            const entry = logged.get(day);
            const link = entry ? links[entry.latest] : undefined;
            const open = selected ? day <= today : Boolean(entry);
            const trays = entry ? `, ${entry.count} ${entry.count === 1 ? 'tray' : 'trays'}` : '';
            return (
              <Pressable
                key={cell}
                testID={`day-${day}`}
                accessible
                accessibilityRole="button"
                accessibilityLabel={`${dayName(day)}${trays}`}
                accessibilityState={{ disabled: !open, selected: day === selected }}
                disabled={!open}
                onPress={() => onDay(day)}
                style={[
                  styles.day,
                  entry && styles.logged,
                  day === today && styles.today,
                  day === selected && styles.selected,
                ]}
              >
                {entry && link ? <PhotoImage id={entry.latest} link={link} /> : null}
                <Text style={[styles.date, link && styles.onPhoto, day > today && styles.future]}>
                  {Number(day.slice(8, 10))}
                </Text>
                {entry && entry.count > 1 ? <Text style={styles.count}>{entry.count}</Text> : null}
              </Pressable>
            );
          })}
        </View>
      ))}
    </View>
  );
}

function Arrow({ label, text, testID, disabled = false, onPress }: {
  label: string;
  text: string;
  testID: string;
  disabled?: boolean;
  onPress: () => void;
}) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={label}
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={onPress}
      testID={testID}
      style={[styles.arrow, disabled && styles.future]}
    >
      <Text style={type.title}>{text}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  calendar: { gap: spacing.xs },
  header: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  arrow: { minWidth: 44, minHeight: 44, alignItems: 'center', justifyContent: 'center' },
  week: { flexDirection: 'row', gap: spacing.xs },
  weekday: { ...type.small, flex: 1, textAlign: 'center' },
  day: { flex: 1, aspectRatio: 1, borderRadius: radius, overflow: 'hidden' },
  logged: { backgroundColor: colors.surface },
  today: { borderWidth: 2, borderColor: colors.primary },
  selected: { backgroundColor: colors.primary },
  date: { ...type.small, position: 'absolute', top: 2, left: spacing.xs, color: colors.heading },
  onPhoto: { backgroundColor: colors.background, borderRadius: spacing.xs, paddingHorizontal: 2 },
  future: { opacity: 0.3 },
  count: {
    position: 'absolute',
    right: 2,
    bottom: 2,
    minWidth: 18,
    paddingHorizontal: 3,
    borderRadius: 9,
    overflow: 'hidden',
    textAlign: 'center',
    fontSize: 12,
    lineHeight: 18,
    color: colors.onPrimary,
    backgroundColor: colors.primary,
  },
});
