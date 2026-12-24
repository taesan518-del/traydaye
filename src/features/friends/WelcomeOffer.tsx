import { useState } from 'react';

import { Body, Button, ErrorText, Heading } from '@/lib/ui';

import { answerWelcome, fetchWelcome } from './api';
import { PersonCard } from './PersonCard';
import { useAction } from './useAction';
import { useLoaded } from './useLoaded';

/** Offers San as a first friend, once. Shows nothing once answered, or when there is no offer. */
export function WelcomeOffer() {
  const { data: san, reload } = useLoaded(fetchWelcome);
  const { run, busy, error } = useAction(reload);
  const [answered, setAnswered] = useState(false);
  if (!san || answered) return null;

  const answer = (id: string, accept: boolean) =>
    run(accept ? 'yes' : 'no', () => answerWelcome(id, accept), (result) => setAnswered(result !== 'not_found'));

  return (
    <>
      <Heading>Your first friend?</Heading>
      <Body>{`${san.first_name} runs TrayDaye and would like to be your friend. You can say no.`}</Body>
      <PersonCard person={san}>
        <Button
          title={`Add ${san.first_name}`}
          testID="welcome-yes"
          busy={busy === 'yes'}
          disabled={busy !== null}
          onPress={() => void answer(san.id, true)}
        />
        <Button
          title="No thanks"
          kind="secondary"
          testID="welcome-no"
          busy={busy === 'no'}
          disabled={busy !== null}
          onPress={() => void answer(san.id, false)}
        />
      </PersonCard>
      <ErrorText testID="welcome-error">{error}</ErrorText>
    </>
  );
}
