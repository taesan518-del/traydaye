import { act, render, screen } from '@testing-library/react-native';
import { useEffect } from 'react';
import { AppState, Text } from 'react-native';

import { fetchPhotoLinks } from '../api';
import { usePhotoLinks } from '../usePhotoLinks';

jest.mock('../api', () => ({ fetchPhotoLinks: jest.fn() }));
jest.mock('expo-router', () => ({
  useFocusEffect: (effect: () => void) => jest.requireActual<{ useEffect: typeof useEffect }>('react').useEffect(effect, [effect]),
}));
const fetchLinks = fetchPhotoLinks as jest.Mock;

function Probe({ ids }: { ids: string }) {
  return <Text testID="links">{Object.keys(usePhotoLinks(ids)).join(',') || 'none'}</Text>;
}
const shown = () => screen.getByTestId('links').props.children;
const wait = (ms: number) => act(async () => void (await jest.advanceTimersByTimeAsync(ms)));

beforeEach(() => {
  jest.useFakeTimers();
  fetchLinks.mockReset();
});
afterEach(() => jest.useRealTimers());

it('renews before the link runs out', async () => {
  fetchLinks.mockImplementation(async () => ({ a: { uri: 'u', expiresAt: Date.now() + 60_000 } }));
  await render(<Probe ids="a" />);
  await wait(0);
  expect(shown()).toBe('a');
  await wait(46_000);
  expect(fetchLinks).toHaveBeenCalledTimes(2);
  await wait(30_000);
  expect(shown()).toBe('a');
});

it('takes the photo away when it cannot be renewed', async () => {
  fetchLinks.mockResolvedValueOnce({ a: { uri: 'u', expiresAt: Date.now() + 60_000 } });
  fetchLinks.mockRejectedValue(new Error('offline'));
  await render(<Probe ids="a" />);
  await wait(59_000);
  expect(shown()).toBe('a');
  await wait(1_000);
  expect(shown()).toBe('none');
});

it('takes each photo away at its own time while renewal hangs', async () => {
  fetchLinks.mockResolvedValueOnce({
    a: { uri: 'u', expiresAt: Date.now() + 60_000 },
    b: { uri: 'v', expiresAt: Date.now() + 70_000 },
  });
  fetchLinks.mockReturnValue(new Promise(() => undefined));
  await render(<Probe ids="a,b" />);
  await wait(60_000);
  expect(shown()).toBe('b');
  await wait(10_000);
  expect(shown()).toBe('none');
});

it('never shows a link that ran out while the answer was on its way', async () => {
  const expiresAt = Date.now() + 60_000;
  fetchLinks.mockImplementationOnce(
    () => new Promise((resolve) => setTimeout(() => resolve({ a: { uri: 'u', expiresAt } }), 61_000)),
  );
  fetchLinks.mockRejectedValue(new Error('offline'));
  await render(<Probe ids="a" />);
  await wait(61_000);
  expect(shown()).toBe('none');
  await wait(5_000);
  expect(fetchLinks).toHaveBeenCalledTimes(2);
});

it('ignores an older answer that arrives after a newer one', async () => {
  let resume: (state: string) => void = () => undefined;
  jest.spyOn(AppState, 'addEventListener').mockImplementation((_type, listener) => {
    resume = listener as typeof resume;
    return { remove: jest.fn() } as never;
  });
  const link = { uri: 'u', expiresAt: Date.now() + 60_000 };
  fetchLinks.mockImplementationOnce(() => new Promise((resolve) => setTimeout(() => resolve({ a: link }), 1_000)));
  // The photo was deleted in between, so the newer answer leaves it out.
  fetchLinks.mockResolvedValue({});
  await render(<Probe ids="a" />);
  await act(async () => resume('active'));
  await wait(2_000);
  expect(shown()).toBe('none');
  jest.restoreAllMocks();
});

it('takes the photo away as soon as the server stops offering it', async () => {
  fetchLinks.mockResolvedValueOnce({ a: { uri: 'u', expiresAt: Date.now() + 60_000 } });
  fetchLinks.mockResolvedValue({});
  await render(<Probe ids="a" />);
  await wait(46_000);
  expect(shown()).toBe('none');
});
