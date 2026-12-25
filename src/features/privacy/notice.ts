// The privacy notice. docs/privacy-rules.md, "External processing", lists what it must cover and when.

/** Shown wherever a photo is taken, before it can be sent. */
export const GEMINI_SHORT = 'Each photo is sent to Google’s Gemini to check it for private information.';

export const PRIVACY_NOTICE: { heading: string; body: string }[] = [
  {
    heading: 'Your account',
    body: 'We keep your email address, your first and last name and your username. Your email is only used to sign you in, and other members never see it. To stop misuse, we count requests for sign-in codes by email address and by network, in scrambled form, for about an hour.',
  },
  {
    heading: 'Who can find you',
    body: 'Every member can find you by your name or username, and see your name, username and avatar, unless one of you has blocked the other. San, who runs TrayDaye, can see members’ names too.',
  },
  {
    heading: 'Friends, blocks and reports',
    body: 'We keep who you are friends with, who you have asked, and who you have blocked. Friends can’t see the trays in your log. If you report someone, San sees who reported whom and why. The person isn’t told. What you search for isn’t kept.',
  },
  {
    heading: 'Your photos',
    body: 'Photograph set-ups only, before the patient comes in. Location and camera details are removed before a photo leaves your phone. Only you can see the trays in your log.',
  },
  {
    heading: 'Checked by Google’s Gemini',
    body: 'Every photo you save, private ones included, is sent to the paid version of Google’s Gemini, an AI service, to look for faces, names, screens, X-rays and patient documents. Your name, email address and account aren’t sent with it. Google may process it outside Australia.',
  },
  {
    heading: 'What happens after the check',
    body: 'A photo that passes is kept in your log until you delete it. A photo that fails is deleted. A photo that can’t be checked stays private to you and is deleted after 24 hours. Your log entry is kept each time. The check can make mistakes, so look at the photo before you save it.',
  },
  {
    heading: 'Where it is kept',
    body: 'Your account, trays and photos are stored in Sydney, with our hosting provider, Supabase.',
  },
  {
    heading: 'How we learn from the pilot',
    body: 'We count things like joining and logging a tray with PostHog, a service hosted in the EU. Each count carries a random code that stands for your account, and one for the tray if it is about a tray, so counts can be linked to each other but don’t show your name, email or username. Photos and the results of checking your private photos are never included. If the app crashes, a report with no personal details goes to Sentry.',
  },
  {
    heading: 'After the pilot',
    body: 'When TrayDaye is released, your account, trays, totals and friends carry over to the released app.',
  },
  {
    heading: 'Deleting',
    body: 'You can delete any tray, or your whole account in Settings. Both remove the photos. Deleting your account also removes your friends, requests, blocks and reports. Only a count of reports by reason is kept.',
  },
];
