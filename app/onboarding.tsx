import { useEffect, useState } from 'react';

import { completeRedemption, previewInvite } from '@/features/auth/api';
import { useAuth } from '@/features/auth/AuthProvider';
import {
  INVALID_INVITE_MESSAGE,
  NETWORK_MESSAGE,
  RATE_LIMITED_MESSAGE,
  USED_INVITE_MESSAGE,
} from '@/features/auth/messages';
import { formatInviteCode, isValidInviteCode, normalizeInviteCode } from '@/features/auth/validation';
import { Body, Button, ErrorText, Field, Loading, Screen, Title } from '@/lib/ui';

/**
 * Signed in, no profile yet. With an invite from this sign-in, shows the profile form.
 * Without one (for example, after the app restarted or the account was deleted), asks for an invite.
 * No profile can be created without a valid invite.
 */
export default function OnboardingScreen() {
  const { pendingInvite, setPendingInvite, refreshProfile, signOut } = useAuth();
  // The preview for an invite code. A result for a different code counts as not loaded.
  const [preview, setPreview] = useState<{ code: string; displayName: string } | null>(null);
  const [error, setError] = useState<string | null>(null);

  const code = pendingInvite?.code ?? null;

  useEffect(() => {
    if (!code) return;
    let active = true;
    previewInvite(code)
      .then((result) => {
        if (!active) return;
        if (result.status === 'valid') {
          setPreview({ code, displayName: result.displayName });
        } else if (result.status === 'account_deleting' || result.status === 'already_member') {
          // Deleted or joined elsewhere: reload, which moves the app to the right screen.
          setPendingInvite(null);
          void refreshProfile();
        } else {
          setError(result.status === 'rate_limited' ? RATE_LIMITED_MESSAGE : INVALID_INVITE_MESSAGE);
          setPendingInvite(null);
        }
      })
      .catch(() => {
        if (!active) return;
        setError(NETWORK_MESSAGE);
        setPendingInvite(null);
      });
    return () => {
      active = false;
    };
  }, [code, setPendingInvite, refreshProfile]);

  const displayName = preview && preview.code === code ? preview.displayName : null;

  if (code && !displayName) return <Loading />;

  if (code && displayName) {
    return (
      <ProfileForm
        code={code}
        displayName={displayName}
        onInvalid={() => {
          setPendingInvite(null);
          setError(USED_INVITE_MESSAGE);
        }}
        onJoined={async () => {
          await refreshProfile();
          // The invite is used; don't keep the code or email in memory.
          setPendingInvite(null);
        }}
      />
    );
  }

  return (
    <InviteForm
      key={error ?? ''}
      initialError={error}
      onAccepted={(accepted) => {
        setError(null);
        setPendingInvite({ code: accepted });
      }}
      onSignOut={signOut}
    />
  );
}

function InviteForm({
  initialError,
  onAccepted,
  onSignOut,
}: {
  initialError: string | null;
  onAccepted: (code: string) => void;
  onSignOut: () => Promise<void>;
}) {
  const [input, setInput] = useState('');
  const [error, setError] = useState<string | null>(initialError);

  function onContinue() {
    const code = normalizeInviteCode(input);
    if (!isValidInviteCode(code)) {
      setError(INVALID_INVITE_MESSAGE);
      return;
    }
    onAccepted(code);
  }

  return (
    <Screen testID="onboarding-invite-screen">
      <Title>You need an invite</Title>
      <Body>TrayDaye is invite only. Enter the code San sent you to finish joining.</Body>
      <Field
        label="Invite code"
        testID="invite-code-input"
        value={input}
        onChangeText={(text) => setInput(formatInviteCode(text))}
        autoCapitalize="characters"
        autoCorrect={false}
        autoComplete="off"
        maxLength={11}
        placeholder="ABCDE-23456"
        onSubmitEditing={onContinue}
      />
      <ErrorText testID="invite-error">{error}</ErrorText>
      <Button title="Continue" testID="invite-continue" onPress={onContinue} />
      <Button title="Use a different email" kind="secondary" testID="sign-out" onPress={() => void onSignOut()} />
    </Screen>
  );
}

function ProfileForm({
  code,
  displayName,
  onInvalid,
  onJoined,
}: {
  code: string;
  displayName: string;
  onInvalid: () => void;
  onJoined: () => Promise<void>;
}) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function onJoin() {
    setBusy(true);
    setError(null);
    try {
      const result = await completeRedemption(code);
      if (result === 'redeemed' || result === 'already_member' || result === 'account_deleting') {
        // For account_deleting, the reload moves the app to the deleting screen.
        await onJoined();
      } else if (result === 'invalid_invite') {
        onInvalid();
      } else if (result === 'rate_limited') {
        setError(RATE_LIMITED_MESSAGE);
      } else {
        setError(NETWORK_MESSAGE);
      }
    } catch {
      setError(NETWORK_MESSAGE);
    } finally {
      setBusy(false);
    }
  }

  return (
    <Screen testID="profile-screen">
      <Title>Your profile</Title>
      <Field label="Name" testID="profile-display-name" value={displayName} editable={false} />
      <Body>
        This is the name your friends will see. San set it from your invite, so it can&apos;t be
        changed in the app.
      </Body>
      <ErrorText testID="profile-error">{error}</ErrorText>
      <Button title="Join TrayDaye" testID="join-button" busy={busy} onPress={() => void onJoin()} />
    </Screen>
  );
}
