import type { Tray } from './api';

/** Opens the camera again for the same kind of tray and day. It is saved as a new tray. */
export const retakeOf = (tray: Pick<Tray, 'procedure_category' | 'tray_date'>) => ({
  pathname: '/log/new' as const,
  params: { category: tray.procedure_category, date: tray.tray_date },
});
