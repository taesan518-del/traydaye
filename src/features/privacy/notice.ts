// The privacy notice. docs/privacy-rules.md, "External processing", lists what it must cover and when.

/** Shown wherever a photo is taken, before it can be sent. */
export const GEMINI_SHORT = 'Each photo is sent to Google’s Gemini to check it for private information.';

export const PRIVACY_NOTICE: { heading: string; body: string }[] = [
  {
    heading: 'Your photos',
    body: 'Photograph set-ups only, before the patient comes in. Location and camera details are removed before a photo leaves your phone. Only you can see the trays in your log.',
  },
  {
    heading: 'Checked by Google’s Gemini',
    body: 'Every photo you save, private ones included, is sent to Google’s Gemini, an AI service, to look for faces, names, screens, X-rays and patient documents. Your name, email address and account aren’t sent with it. Google may process it outside Australia.',
  },
  {
    heading: 'What happens after the check',
    body: 'A photo that passes is kept in your log until you delete it. A photo that fails is deleted. A photo that can’t be checked stays private to you and is deleted after 24 hours. Your log entry is kept each time. The check can make mistakes, so look at the photo before you save it.',
  },
  {
    heading: 'Deleting',
    body: 'You can delete any tray, or your whole account in Settings. Both remove the photos.',
  },
];
