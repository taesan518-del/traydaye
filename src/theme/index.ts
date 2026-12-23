// Plain placeholder look, in one place. The visual design arrives in a later slice.

export const colors = {
  background: '#fff',
  surface: '#eee',
  border: '#ccc',
  heading: '#111',
  text: '#333',
  muted: '#555',
  primary: '#1f5fbf',
  onPrimary: '#fff',
  onSurface: '#222',
  danger: '#b00020',
};

export const spacing = { xs: 4, sm: 8, md: 12, lg: 16, xl: 24 };

export const radius = 8;

export const type = {
  title: { fontSize: 28, fontWeight: '600', color: colors.heading },
  heading: { fontSize: 18, fontWeight: '600', color: colors.heading },
  number: { fontSize: 32, fontWeight: '600', color: colors.heading },
  body: { fontSize: 16, lineHeight: 22, color: colors.text },
  small: { fontSize: 14, color: colors.muted },
  error: { fontSize: 15, lineHeight: 21, color: colors.danger },
} as const;
