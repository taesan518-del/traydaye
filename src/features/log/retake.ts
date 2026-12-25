import type { Tray } from './api';

/** Opens the camera for a new photo in the entry whose photo was deleted. Nothing changes until it is saved. */
export const retakeOf = (tray: Pick<Tray, 'id' | 'procedure_category' | 'tray_date' | 'saved_at'>) => ({
  pathname: '/log/new' as const,
  params: { retake: tray.id, category: tray.procedure_category, date: tray.tray_date, saved: tray.saved_at },
});
