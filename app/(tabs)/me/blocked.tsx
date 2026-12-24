import { fetchBlocked, unblockMember } from '@/features/friends/api';
import { LOAD_FAILED } from '@/features/friends/messages';
import { PersonCard } from '@/features/friends/PersonCard';
import { useAction } from '@/features/friends/useAction';
import { useLoaded } from '@/features/friends/useLoaded';
import { Body, Button, ErrorText, Screen } from '@/lib/ui';

/** The members this one has blocked, each with Unblock. */
export default function BlockedScreen() {
  const { data, failed, reload } = useLoaded(fetchBlocked);
  const { run, busy, error } = useAction(reload);
  return (
    <Screen testID="blocked-screen" underHeader>
      <Body>Unblocking lets you find each other again. It doesn’t make you friends.</Body>
      {failed ? (
        <>
          <ErrorText testID="blocked-load-error">{LOAD_FAILED}</ErrorText>
          <Button title="Try again" kind="secondary" onPress={() => void reload()} />
        </>
      ) : null}
      <ErrorText testID="blocked-error">{error}</ErrorText>
      {data && !data.length ? <Body testID="blocked-nobody">You haven’t blocked anyone.</Body> : null}
      {data?.map((person) => (
        <PersonCard key={person.id} person={person}>
          <Button
            title="Unblock"
            kind="secondary"
            testID={`unblock-${person.username}`}
            busy={busy === person.id}
            disabled={busy !== null}
            onPress={() => void run(person.id, () => unblockMember(person.id))}
          />
        </PersonCard>
      ))}
    </Screen>
  );
}
