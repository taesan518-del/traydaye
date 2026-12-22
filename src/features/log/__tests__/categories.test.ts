import { CATEGORIES, orderCategories } from '../categories';

it('starts in the usual order', () => {
  expect(orderCategories([]).map(({ name }) => name)).toEqual([
    'Exam', 'Scale & clean', 'Filling', 'Endo', 'Extraction',
    'Crown & bridge', 'Denture', 'Implant', 'Kids', 'Other',
  ]);
});

it('puts recent categories first, once each', () => {
  const ids = orderCategories(['kids', 'endo']).map(({ id }) => id);
  expect(ids.slice(0, 3)).toEqual(['kids', 'endo', 'exam']);
  expect(ids).toHaveLength(CATEGORIES.length);
});
