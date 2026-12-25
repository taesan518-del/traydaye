import { blockedMessage } from '../messages';

it('says in plain words what was spotted', () => {
  expect(blockedMessage(['xray'])).toBe('We spotted an X-ray, so this photo was deleted. Your log entry is kept.');
  expect(blockedMessage(['face', 'screen', 'name'])).toBe('We spotted a face, a screen and a name, so this photo was deleted. Your log entry is kept.');
  expect(blockedMessage(['patient_document'], false)).toBe('We spotted patient paperwork, so this photo is being deleted. Your log entry is kept.');
});

it('still explains a photo with no known reason', () => {
  expect(blockedMessage([])).toBe("This photo didn't pass the privacy check, so it was deleted. Your log entry is kept.");
});
