export const CATEGORIES = [
  { id: 'exam', name: 'Exam' },
  { id: 'scale_clean', name: 'Scale & clean' },
  { id: 'filling', name: 'Filling' },
  { id: 'endo', name: 'Endo' },
  { id: 'extraction', name: 'Extraction' },
  { id: 'crown_bridge', name: 'Crown & bridge' },
  { id: 'denture', name: 'Denture' },
  { id: 'implant', name: 'Implant' },
  { id: 'kids', name: 'Kids' },
  { id: 'other', name: 'Other' },
] as const;

export type Category = (typeof CATEGORIES)[number]['id'];

export function categoryName(id: Category): string {
  return CATEGORIES.find((category) => category.id === id)?.name ?? 'Other';
}

/** Recently used categories first, then the rest in their usual order. */
export function orderCategories(recent: Category[]) {
  const first = recent.flatMap((id) => CATEGORIES.filter((category) => category.id === id));
  return [...first, ...CATEGORIES.filter((category) => !recent.includes(category.id))];
}
