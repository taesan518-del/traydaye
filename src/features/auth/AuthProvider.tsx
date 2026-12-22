import type { Session } from '@supabase/supabase-js';
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';

import { clearTemporaryPhotos } from '@/features/log/preparePhoto';
import { forgetPhotos } from '@/features/log/TrayPhoto';
import { supabase } from '@/lib/supabase';

import { fetchAccountState } from './api';
import { authStage, type AuthStage, type ProfileStatus } from './authStage';

export type Profile = { id: string; display_name: string };

/** An invite code accepted earlier in this sign-in, kept in memory only. */
export type PendingInvite = { code: string; email?: string };

type AuthContextValue = {
  stage: AuthStage;
  session: Session | null;
  profile: Profile | null;
  profileError: boolean;
  pendingInvite: PendingInvite | null;
  setPendingInvite: (invite: PendingInvite | null) => void;
  refreshProfile: () => Promise<void>;
  signOut: () => Promise<void>;
};

const AuthContext = createContext<AuthContextValue | null>(null);

type ProfileResult = { userId: string; profile: Profile | null; deleting: boolean; error: boolean };

async function fetchProfile(userId: string): Promise<ProfileResult> {
  const { data, error } = await supabase
    .from('profiles')
    .select('id, display_name')
    .eq('id', userId)
    .maybeSingle<Profile>();
  if (error) return { userId, profile: null, deleting: false, error: true };
  if (data) return { userId, profile: data, deleting: false, error: false };
  // No visible profile: not joined yet, or frozen for deletion (RLS hides a frozen profile).
  try {
    const state = await fetchAccountState();
    return { userId, profile: null, deleting: state === 'deleting', error: false };
  } catch {
    return { userId, profile: null, deleting: false, error: true };
  }
}

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null);
  const [sessionLoaded, setSessionLoaded] = useState(false);
  // The profile lookup for a user ID. A result for a different user counts as not loaded.
  const [profileResult, setProfileResult] = useState<ProfileResult | null>(null);
  const [pendingInvite, setPendingInvite] = useState<PendingInvite | null>(null);

  useEffect(() => {
    let active = true;
    // Whatever an earlier run of the app was interrupted in the middle of.
    clearTemporaryPhotos();
    supabase.auth
      .getSession()
      .then(({ data }) => {
        if (active) setSession(data.session);
      })
      .finally(() => {
        if (active) setSessionLoaded(true);
      });
    // Only set state here: calling Supabase inside this callback can deadlock the client.
    const { data } = supabase.auth.onAuthStateChange((_event, next) => {
      setSession(next);
      setSessionLoaded(true);
      // However the session ended (sign-out, deletion, expiry), forget the invite, email and photos.
      if (!next) {
        setPendingInvite(null);
        forgetPhotos();
        clearTemporaryPhotos();
      }
    });
    return () => {
      active = false;
      data.subscription.unsubscribe();
    };
  }, []);

  const userId = session?.user.id ?? null;

  useEffect(() => {
    if (!userId) return;
    let active = true;
    void fetchProfile(userId).then((result) => {
      if (active) setProfileResult(result);
    });
    return () => {
      active = false;
    };
  }, [userId]);

  const refreshProfile = useCallback(async () => {
    if (userId) setProfileResult(await fetchProfile(userId));
  }, [userId]);

  const current = profileResult && profileResult.userId === userId ? profileResult : null;
  const profile = current?.profile ?? null;
  const profileError = Boolean(current?.error);
  const profileStatus: ProfileStatus =
    !current || current.error
      ? 'unknown'
      : current.deleting
        ? 'deleting'
        : current.profile
          ? 'member'
          : 'none';

  const signOut = useCallback(async () => {
    setPendingInvite(null);
    await supabase.auth.signOut({ scope: 'local' });
  }, []);

  const value = useMemo<AuthContextValue>(
    () => ({
      stage: authStage({ sessionLoaded, hasSession: Boolean(session), profile: profileStatus }),
      session,
      profile,
      profileError,
      pendingInvite,
      setPendingInvite,
      refreshProfile,
      signOut,
    }),
    [sessionLoaded, session, profileStatus, profile, profileError, pendingInvite, refreshProfile, signOut],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthContextValue {
  const value = useContext(AuthContext);
  if (!value) throw new Error('useAuth must be used inside AuthProvider');
  return value;
}
