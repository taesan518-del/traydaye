import { useLocalSearchParams, useRouter } from 'expo-router';
import { useCallback, useState } from 'react';
import { Alert } from 'react-native';

import {
  answerRequest,
  blockMember,
  cancelRequest,
  fetchPerson,
  removeFriend,
  reportMember,
  sendRequest,
  type ReportReason,
} from '@/features/friends/api';
import {
  BLOCK_EXPLAINED,
  LOAD_FAILED,
  PERSON_GONE,
  REPORT_REASONS,
  REPORTED,
} from '@/features/friends/messages';
import { fullName, PersonCard } from '@/features/friends/PersonCard';
import { useAction } from '@/features/friends/useAction';
import { useLoaded } from '@/features/friends/useLoaded';
import { Body, Button, ErrorText, Heading, Loading, Screen } from '@/lib/ui';

/** One member: ask, answer, cancel or remove, and report or block. */
export default function PersonScreen() {
  const router = useRouter();
  const { id } = useLocalSearchParams<{ id: string }>();
  const { data: person, failed, reload } = useLoaded(useCallback(() => fetchPerson(id), [id]));
  const { run, busy, error } = useAction(reload);
  const [reporting, setReporting] = useState(false);
  const [reported, setReported] = useState(false);

  if (person === undefined && !failed) return <Loading />;
  if (!person) {
    return (
      <Screen testID="person-gone" underHeader>
        <ErrorText>{failed ? LOAD_FAILED : PERSON_GONE}</ErrorText>
        {failed ? <Button title="Try again" kind="secondary" onPress={() => void reload()} /> : null}
      </Screen>
    );
  }

  const button = (key: string, title: string, action: () => Promise<string>, kind?: 'secondary') => (
    <Button
      title={title}
      kind={kind}
      testID={`person-${key}`}
      busy={busy === key}
      disabled={busy !== null}
      onPress={() => void run(key, action)}
    />
  );

  function confirmRemove() {
    Alert.alert(`Remove ${person!.first_name}?`, 'You won’t be friends any more. They aren’t told.', [
      { text: 'Cancel', style: 'cancel' },
      { text: 'Remove', style: 'destructive', onPress: () => void run('remove', () => removeFriend(id)) },
    ]);
  }

  function confirmBlock() {
    Alert.alert(`Block ${fullName(person!)}?`, BLOCK_EXPLAINED, [
      { text: 'Cancel', style: 'cancel' },
      { text: 'Yes, block', style: 'destructive', onPress: () => void onBlock() },
    ]);
  }

  async function onBlock() {
    if ((await run('block', () => blockMember(id))) === 'blocked') router.back();
  }

  async function onReport(reason: ReportReason) {
    if ((await run(reason, () => reportMember(id, reason))) !== 'reported') return;
    setReporting(false);
    setReported(true);
  }

  return (
    <Screen testID="person-screen" underHeader>
      <PersonCard person={person} />
      {failed ? <ErrorText testID="person-load-error">{LOAD_FAILED}</ErrorText> : null}
      <ErrorText testID="person-error">{error}</ErrorText>
      {person.relation === 'none' ? button('ask', 'Send friend request', () => sendRequest(id)) : null}
      {person.relation === 'sent' ? (
        <>
          <Body testID="person-sent">Request sent.</Body>
          {button('cancel', 'Cancel request', () => cancelRequest(id), 'secondary')}
        </>
      ) : null}
      {person.relation === 'received' ? (
        <>
          <Body testID="person-received">{`${person.first_name} wants to be your friend.`}</Body>
          {button('accept', 'Accept', () => answerRequest(id, true))}
          {button('decline', 'Decline', () => answerRequest(id, false), 'secondary')}
        </>
      ) : null}
      {person.relation === 'friends' ? (
        <>
          <Body testID="person-friends">You’re friends.</Body>
          <Button
            title="Remove friend"
            kind="secondary"
            testID="person-remove"
            busy={busy === 'remove'}
            disabled={busy !== null}
            onPress={confirmRemove}
          />
        </>
      ) : null}
      {reported ? <Body testID="person-reported">{REPORTED}</Body> : null}
      {reporting ? (
        <>
          <Heading>{`Why are you reporting ${person.first_name}?`}</Heading>
          {REPORT_REASONS.map(({ reason, label }) => (
            <Button
              key={reason}
              title={label}
              kind="secondary"
              testID={`report-${reason}`}
              busy={busy === reason}
              disabled={busy !== null}
              onPress={() => void onReport(reason)}
            />
          ))}
          <Button title="Don’t report" kind="secondary" testID="report-cancel" disabled={busy !== null} onPress={() => setReporting(false)} />
        </>
      ) : (
        <Button
          title="Report"
          kind="secondary"
          testID="person-report"
          disabled={busy !== null}
          onPress={() => {
            setReported(false);
            setReporting(true);
          }}
        />
      )}
      <Button
        title="Block"
        kind="danger"
        testID="person-block"
        busy={busy === 'block'}
        disabled={busy !== null}
        onPress={confirmBlock}
      />
    </Screen>
  );
}
