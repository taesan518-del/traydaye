/** Whether the signed-in user has a profile: not yet known, none (needs an invite), or a member. */
export type ProfileStatus = 'unknown' | 'none' | 'member';

export type AuthStage = 'loading' | 'signed_out' | 'needs_invite' | 'member';

export function authStage(state: {
  sessionLoaded: boolean;
  hasSession: boolean;
  profile: ProfileStatus;
}): AuthStage {
  if (!state.sessionLoaded) return 'loading';
  if (!state.hasSession) return 'signed_out';
  if (state.profile === 'unknown') return 'loading';
  return state.profile === 'member' ? 'member' : 'needs_invite';
}
