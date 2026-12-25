import { useRouter } from 'expo-router';

import { answerRequest, cancelRequest, fetchConnections, type Person } from '@/features/friends/api';
import { LOAD_FAILED } from '@/features/friends/messages';
import { PersonCard } from '@/features/friends/PersonCard';
import { useAction } from '@/features/friends/useAction';
import { useLoaded } from '@/features/friends/useLoaded';
import { Body, Button, ErrorText, Heading, Screen } from '@/lib/ui';

/** Requests waiting for an answer, friends, and requests the member has sent. */
export default function FriendsScreen() {
  const router = useRouter();
  const { data, failed, reload } = useLoaded(fetchConnections);
  const { run, busy, error } = useAction(reload);
  const open = (person: Person) => router.push({ pathname: '/me/person/[id]', params: { id: person.id } });

  return (
    <Screen testID="friends-screen" underHeader>
      <Button title="Find members" testID="find-link" onPress={() => router.push('/me/find')} />
      {failed ? (
        <>
          <ErrorText testID="friends-load-error">{LOAD_FAILED}</ErrorText>
          <Button title="Try again" kind="secondary" testID="friends-reload" onPress={() => void reload()} />
        </>
      ) : null}
      <ErrorText testID="friends-error">{error}</ErrorText>
      {data?.received.length ? <Heading>Requests</Heading> : null}
      {data?.received.map((person) => (
        <PersonCard key={person.id} person={person} onPress={() => open(person)}>
          <Button
            title="Accept"
            testID={`accept-${person.username}`}
            busy={busy === `accept-${person.id}`}
            disabled={busy !== null}
            onPress={() => void run(`accept-${person.id}`, () => answerRequest(person.id, true))}
          />
          <Button
            title="Decline"
            kind="secondary"
            testID={`decline-${person.username}`}
            busy={busy === `decline-${person.id}`}
            disabled={busy !== null}
            onPress={() => void run(`decline-${person.id}`, () => answerRequest(person.id, false))}
          />
        </PersonCard>
      ))}
      {data ? <Heading>Friends</Heading> : null}
      {data && !data.friends.length ? <Body testID="no-friends">No friends yet. Find someone you know.</Body> : null}
      {data?.friends.map((person) => (
        <PersonCard key={person.id} person={person} onPress={() => open(person)} />
      ))}
      {data?.sent.length ? <Heading>Waiting for an answer</Heading> : null}
      {data?.sent.map((person) => (
        <PersonCard key={person.id} person={person} onPress={() => open(person)}>
          <Button
            title="Cancel request"
            kind="secondary"
            testID={`cancel-${person.username}`}
            busy={busy === `cancel-${person.id}`}
            disabled={busy !== null}
            onPress={() => void run(`cancel-${person.id}`, () => cancelRequest(person.id))}
          />
        </PersonCard>
      ))}
    </Screen>
  );
}
