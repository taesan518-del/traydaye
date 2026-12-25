/**
 * The signed-in user's account: not yet known, not finished joining (no profile, or one from an
 * invite that has no username yet), a member, or being deleted (deletion started but not yet
 * confirmed, so the app offers to finish it).
 */
export type ProfileStatus = 'unknown' | 'incomplete' | 'member' | 'deleting';

export type AuthStage = 'loading' | 'signed_out' | 'needs_profile' | 'member' | 'deleting';

export function authStage(state: {
  sessionLoaded: boolean;
  hasSession: boolean;
  profile: ProfileStatus;
}): AuthStage {
  if (!state.sessionLoaded) return 'loading';
  if (!state.hasSession) return 'signed_out';
  if (state.profile === 'unknown') return 'loading';
  if (state.profile === 'deleting') return 'deleting';
  return state.profile === 'member' ? 'member' : 'needs_profile';
}
