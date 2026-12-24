import { useState } from 'react';

import { Body, Button, Heading } from '@/lib/ui';

import { reportMember, type Person } from './api';
import { REPORT_REASONS, REPORTED } from './messages';
import type { useAction } from './useAction';

type Action = ReturnType<typeof useAction>;

/** Report, then one of the fixed reasons. Shares its screen's one action at a time. */
export function ReportForm({ person, run, busy }: { person: Person; run: Action['run']; busy: Action['busy'] }) {
  const [step, setStep] = useState<'closed' | 'asking' | 'sent'>('closed');
  if (step !== 'asking') {
    return (
      <>
        {step === 'sent' ? <Body testID="person-reported">{REPORTED}</Body> : null}
        <Button
          title="Report"
          kind="secondary"
          testID="person-report"
          disabled={busy !== null}
          onPress={() => setStep('asking')}
        />
      </>
    );
  }
  return (
    <>
      <Heading>{`Why are you reporting ${person.first_name}?`}</Heading>
      {REPORT_REASONS.map(({ reason, label }) => (
        <Button
          key={reason}
          title={label}
          kind="secondary"
          testID={`report-${reason}`}
          busy={busy === `${reason}-${person.id}`}
          disabled={busy !== null}
          onPress={() =>
            void run(
              `${reason}-${person.id}`,
              () => reportMember(person.id, reason),
              (result) => result === 'reported' && setStep('sent'),
            )
          }
        />
      ))}
      <Button
        title="Don’t report"
        kind="secondary"
        testID="report-cancel"
        disabled={busy !== null}
        onPress={() => setStep('closed')}
      />
    </>
  );
}
