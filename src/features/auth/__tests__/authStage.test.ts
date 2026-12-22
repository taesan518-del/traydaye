import { authStage } from '../authStage';

describe('authStage', () => {
  it('waits while the session is loading', () => {
    expect(authStage({ sessionLoaded: false, hasSession: false, profile: 'unknown' })).toBe('loading');
  });

  it('sends a signed-out user to the invite screens', () => {
    expect(authStage({ sessionLoaded: true, hasSession: false, profile: 'unknown' })).toBe('signed_out');
    expect(authStage({ sessionLoaded: true, hasSession: false, profile: 'member' })).toBe('signed_out');
  });

  it('waits while the profile is loading', () => {
    expect(authStage({ sessionLoaded: true, hasSession: true, profile: 'unknown' })).toBe('loading');
  });

  it('asks a signed-in user without a profile for an invite', () => {
    expect(authStage({ sessionLoaded: true, hasSession: true, profile: 'none' })).toBe('needs_invite');
  });

  it('holds an account that is being deleted on its own screen (Codex finding 3)', () => {
    expect(authStage({ sessionLoaded: true, hasSession: true, profile: 'deleting' })).toBe('deleting');
    expect(authStage({ sessionLoaded: true, hasSession: false, profile: 'deleting' })).toBe('signed_out');
  });

  it('lets a member in', () => {
    expect(authStage({ sessionLoaded: true, hasSession: true, profile: 'member' })).toBe('member');
  });
});
