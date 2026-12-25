import { act, fireEvent, render, screen } from '@testing-library/react-native';
import { Alert, AppState } from 'react-native';

import HallScreen from '../../../../app/(tabs)/hall';
import BlockedScreen from '../../../../app/(tabs)/me/blocked';
import FindScreen from '../../../../app/(tabs)/me/find';
import FriendsScreen from '../../../../app/(tabs)/me/friends';
import PersonScreen from '../../../../app/(tabs)/me/person/[id]';
import * as api from '../api';
import type { Person } from '../api';
import { ACTION_FAILED, LOAD_FAILED, NOBODY_FOUND, PERSON_GONE, REPORTED, SEARCH_HINT, SLOW_DOWN } from '../messages';

/** False: opened without being told so, as Hall is on landing there from joining. */
let mockTold = true;
let mockFocused = true;
let mockLeave: () => void = () => undefined;
let mockComeBack: () => void = () => undefined;
const mockRouter = { push: jest.fn(), back: jest.fn() };
jest.mock('expo-router', () => ({
  useRouter: () => mockRouter,
  useNavigation: () => ({ isFocused: () => mockFocused }),
  useLocalSearchParams: () => ({ id: 'mina-id' }),
  useFocusEffect: (effect: () => void | (() => void)) => {
    const { useEffect, useState } = jest.requireActual('react');
    const [visit, setVisit] = useState(0);
    mockComeBack = () => setVisit((count: number) => count + 1);
    useEffect(() => {
      if (!mockTold && !visit) return;
      const leave = effect();
      mockLeave = () => leave?.();
      return mockLeave;
    }, [effect, visit]);
  },
}));
jest.mock('@/lib/supabase', () => ({ supabase: {} }));
jest.mock('../api');
jest.mock('react-native-safe-area-context', () => ({ SafeAreaView: jest.requireActual('react-native').View }));

const mocked = jest.mocked(api);
const person = (first: string, relation: Person['relation'] = 'none'): Person => ({
  id: `${first.toLowerCase()}-id`,
  first_name: first,
  last_name: 'Lee',
  username: first.toLowerCase(),
  relation,
});
const NOBODY = { friends: [], received: [], sent: [] };

let alert: jest.SpyInstance;
beforeEach(() => {
  jest.clearAllMocks();
  mockTold = true;
  mockFocused = true;
  Object.values(mocked).forEach((mock) => jest.isMockFunction(mock) && mock.mockReset());
  alert = jest.spyOn(Alert, 'alert').mockImplementation(() => undefined);
});
/** Taps the last button of the confirmation on screen. */
async function confirm() {
  const buttons = alert.mock.calls.at(-1)?.[2] as { onPress?: () => void }[];
  await act(async () => buttons.at(-1)?.onPress?.());
}

describe('Hall welcome', () => {
  it('offers San once, and yes adds them', async () => {
    mocked.fetchWelcome.mockResolvedValueOnce(person('San')).mockResolvedValue(null);
    mocked.answerWelcome.mockResolvedValue('friends');
    await render(<HallScreen />);
    expect(screen.getByText('San Lee')).toBeTruthy();
    expect(screen.getByText(/You can say no/)).toBeTruthy();
    await fireEvent.press(screen.getByTestId('welcome-yes'));
    expect(mocked.answerWelcome.mock.calls).toEqual([['san-id', true]]);
    expect(screen.queryByTestId('welcome-yes')).toBeNull();
  });

  it('offers San to somebody who has just landed on Hall from joining', async () => {
    mockTold = false;
    mocked.fetchWelcome.mockResolvedValue(person('San'));
    await render(<HallScreen />);
    expect(screen.getByTestId('welcome-yes')).toBeTruthy();
    expect(mocked.fetchWelcome).toHaveBeenCalledTimes(1);
  });

  it('asks once on opening', async () => {
    mocked.fetchWelcome.mockResolvedValue(null);
    await render(<HallScreen />);
    expect(mocked.fetchWelcome).toHaveBeenCalledTimes(1);
  });

  it('does not ask twice when it is told a moment after opening', async () => {
    mockTold = false;
    mocked.fetchWelcome.mockReturnValue(new Promise(() => undefined));
    await render(<HallScreen />);
    await act(async () => mockComeBack());
    expect(mocked.fetchWelcome).toHaveBeenCalledTimes(1);
  });

  it('asks again when the app comes back, but only while it is in front', async () => {
    const listen = jest.spyOn(AppState, 'addEventListener');
    mocked.fetchWelcome.mockResolvedValue(null);
    await render(<HallScreen />);
    const appReturns = () => act(async () => listen.mock.calls.at(-1)?.[1]('active'));
    await appReturns();
    expect(mocked.fetchWelcome).toHaveBeenCalledTimes(2);
    mockLeave();
    await appReturns();
    expect(mocked.fetchWelcome).toHaveBeenCalledTimes(2);
  });

  it('takes no for an answer', async () => {
    mocked.fetchWelcome.mockResolvedValueOnce(person('San')).mockResolvedValue(null);
    mocked.answerWelcome.mockResolvedValue('declined');
    await render(<HallScreen />);
    await fireEvent.press(screen.getByTestId('welcome-no'));
    expect(mocked.answerWelcome.mock.calls).toEqual([['san-id', false]]);
    expect(screen.queryByTestId('welcome-no')).toBeNull();
  });

  it('keeps the offer when the answer cannot be sent', async () => {
    mocked.fetchWelcome.mockResolvedValue(person('San'));
    mocked.answerWelcome.mockRejectedValue(new Error('offline'));
    await render(<HallScreen />);
    await fireEvent.press(screen.getByTestId('welcome-yes'));
    expect(screen.getByText(ACTION_FAILED)).toBeTruthy();
    expect(screen.getByTestId('welcome-yes')).toBeTruthy();
  });

  it('does not ask again when the answer arrived but the reload failed', async () => {
    mocked.fetchWelcome.mockResolvedValueOnce(person('San')).mockRejectedValue(new Error('offline'));
    mocked.answerWelcome.mockResolvedValue('friends');
    await render(<HallScreen />);
    await fireEvent.press(screen.getByTestId('welcome-yes'));
    expect(screen.queryByTestId('welcome-yes')).toBeNull();
  });

  it('takes the offer away at once, while the reload is still going', async () => {
    mocked.fetchWelcome.mockResolvedValueOnce(person('San')).mockReturnValue(new Promise(() => undefined));
    mocked.answerWelcome.mockResolvedValue('friends');
    await render(<HallScreen />);
    await fireEvent.press(screen.getByTestId('welcome-yes'));
    expect(screen.queryByTestId('welcome-yes')).toBeNull();
  });

  it('shows nothing without an offer, or when it cannot be loaded', async () => {
    mocked.fetchWelcome.mockRejectedValue(new Error('offline'));
    await render(<HallScreen />);
    expect(screen.queryByTestId('welcome-yes')).toBeNull();
  });
});

describe('Friends', () => {
  it('lists requests, friends and sent requests, and accepts one', async () => {
    mocked.fetchConnections
      .mockResolvedValueOnce({ friends: [person('Ana', 'friends')], received: [person('Mina', 'received')], sent: [person('Omar', 'sent')] })
      .mockResolvedValue({ friends: [person('Ana', 'friends'), person('Mina', 'friends')], received: [], sent: [person('Omar', 'sent')] });
    mocked.answerRequest.mockResolvedValue('friends');
    await render(<FriendsScreen />);
    for (const name of ['Ana Lee', 'Mina Lee', 'Omar Lee']) expect(screen.getByText(name)).toBeTruthy();
    await fireEvent.press(screen.getByTestId('accept-mina'));
    expect(mocked.answerRequest.mock.calls).toEqual([['mina-id', true]]);
    expect(screen.queryByTestId('accept-mina')).toBeNull();
    expect(screen.getByText('Mina Lee')).toBeTruthy();
  });

  it('declines, cancels and opens people', async () => {
    mocked.fetchConnections.mockResolvedValue({ friends: [], received: [person('Mina', 'received')], sent: [person('Omar', 'sent')] });
    mocked.answerRequest.mockResolvedValue('declined');
    mocked.cancelRequest.mockResolvedValue('none');
    await render(<FriendsScreen />);
    await fireEvent.press(screen.getByTestId('decline-mina'));
    await fireEvent.press(screen.getByTestId('cancel-omar'));
    expect(mocked.answerRequest.mock.calls).toEqual([['mina-id', false]]);
    expect(mocked.cancelRequest.mock.calls).toEqual([['omar-id']]);
    await fireEvent.press(screen.getByTestId('person-omar'));
    expect(mockRouter.push).toHaveBeenCalledWith({ pathname: '/me/person/[id]', params: { id: 'omar-id' } });
  });

  it('says when there is nobody yet', async () => {
    mocked.fetchConnections.mockResolvedValue(NOBODY);
    await render(<FriendsScreen />);
    expect(screen.getByTestId('no-friends')).toBeTruthy();
  });

  it('does not say there is nobody when the list did not load', async () => {
    mocked.fetchConnections.mockRejectedValueOnce(new Error('offline')).mockResolvedValue(NOBODY);
    await render(<FriendsScreen />);
    expect(screen.getByText(LOAD_FAILED)).toBeTruthy();
    expect(screen.queryByTestId('no-friends')).toBeNull();
    await fireEvent.press(screen.getByTestId('friends-reload'));
    expect(screen.getByTestId('no-friends')).toBeTruthy();
  });
});

describe('Find members', () => {
  beforeEach(() => jest.useFakeTimers());
  afterEach(() => jest.useRealTimers());
  const typing = async (text: string, wait = 400) => {
    await fireEvent.changeText(screen.getByTestId('find-input'), text);
    await act(async () => jest.advanceTimersByTime(wait));
  };

  it('searches once the member pauses, from 2 letters', async () => {
    mocked.searchMembers.mockResolvedValue({ status: 'ok', people: [person('Mina')] });
    await render(<FindScreen />);
    await typing('m');
    await typing(' @m');
    expect(mocked.searchMembers).not.toHaveBeenCalled();
    expect(screen.getByText(SEARCH_HINT)).toBeTruthy();
    await typing('mi', 100);
    await typing('min');
    expect(mocked.searchMembers.mock.calls).toEqual([['min']]);
    expect(screen.queryByText(SEARCH_HINT)).toBeNull();
    await fireEvent.press(screen.getByTestId('person-mina'));
    expect(mockRouter.push).toHaveBeenCalledWith({ pathname: '/me/person/[id]', params: { id: 'mina-id' } });
  });

  it('searches again on coming back, so somebody just blocked is gone', async () => {
    mocked.searchMembers
      .mockResolvedValueOnce({ status: 'ok', people: [person('Mina')] })
      .mockResolvedValue({ status: 'ok', people: [] });
    await render(<FindScreen />);
    await typing('min');
    expect(screen.getByText('Mina Lee')).toBeTruthy();
    await act(async () => mockComeBack());
    expect(screen.queryByText('Mina Lee')).toBeNull();
    await act(async () => jest.advanceTimersByTime(400));
    expect(screen.getByText(NOBODY_FOUND)).toBeTruthy();
  });

  it('searches again when the app comes back', async () => {
    const listen = jest.spyOn(AppState, 'addEventListener');
    mocked.searchMembers
      .mockResolvedValueOnce({ status: 'ok', people: [person('Mina')] })
      .mockResolvedValue({ status: 'ok', people: [] });
    await render(<FindScreen />);
    await typing('min');
    await act(async () => listen.mock.calls.at(-1)?.[1]('active'));
    expect(screen.queryByText('Mina Lee')).toBeNull();
    await act(async () => jest.advanceTimersByTime(400));
    expect(screen.getByText(NOBODY_FOUND)).toBeTruthy();
  });

  it('never shows a late answer to an earlier search', async () => {
    let late: (result: api.SearchResult) => void = () => undefined;
    mocked.searchMembers
      .mockReturnValueOnce(new Promise((resolve) => (late = resolve)))
      .mockResolvedValueOnce({ status: 'ok', people: [person('Omar')] });
    await render(<FindScreen />);
    await typing('min');
    await typing('oma');
    await act(async () => late({ status: 'ok', people: [person('Mina')] }));
    expect(screen.getByText('Omar Lee')).toBeTruthy();
    expect(screen.queryByText('Mina Lee')).toBeNull();
  });

  it.each([
    ['nobody', { status: 'ok', people: [] } as api.SearchResult, NOBODY_FOUND],
    ['too many searches', { status: 'rate_limited' } as api.SearchResult, SLOW_DOWN],
  ])('says so: %s', async (_name, result, message) => {
    mocked.searchMembers.mockResolvedValue(result);
    await render(<FindScreen />);
    await typing('min');
    expect(screen.getByText(message)).toBeTruthy();
  });

  it('says when it could not search', async () => {
    mocked.searchMembers.mockRejectedValue(new Error('offline'));
    await render(<FindScreen />);
    await typing('min');
    expect(screen.getByText(LOAD_FAILED)).toBeTruthy();
  });
});

describe('One member', () => {
  it('sends a request, and then offers to cancel it', async () => {
    mocked.fetchPerson.mockResolvedValueOnce(person('Mina')).mockResolvedValue(person('Mina', 'sent'));
    mocked.sendRequest.mockResolvedValue('sent');
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-ask'));
    expect(mocked.sendRequest.mock.calls).toEqual([['mina-id']]);
    expect(screen.getByTestId('person-cancel')).toBeTruthy();
  });

  it('says when too many requests were sent', async () => {
    mocked.fetchPerson.mockResolvedValue(person('Mina'));
    mocked.sendRequest.mockResolvedValue('rate_limited');
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-ask'));
    expect(screen.getByText(SLOW_DOWN)).toBeTruthy();
  });

  it('shows what the server has when the answer was lost', async () => {
    mocked.fetchPerson.mockResolvedValueOnce(person('Mina', 'received')).mockResolvedValue(person('Mina', 'friends'));
    mocked.answerRequest.mockRejectedValue(new Error('offline'));
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-accept'));
    expect(screen.getByTestId('person-friends')).toBeTruthy();
  });

  it('removes a friend only after asking', async () => {
    mocked.fetchPerson.mockResolvedValueOnce(person('Mina', 'friends')).mockResolvedValue(person('Mina'));
    mocked.removeFriend.mockResolvedValue('none');
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-remove'));
    expect(mocked.removeFriend).not.toHaveBeenCalled();
    await confirm();
    expect(mocked.removeFriend.mock.calls).toEqual([['mina-id']]);
    expect(screen.getByTestId('person-ask')).toBeTruthy();
  });

  it('blocks only after asking, then leaves the page', async () => {
    // The page is left at once, without waiting for the reload.
    mocked.fetchPerson.mockResolvedValueOnce(person('Mina')).mockReturnValue(new Promise(() => undefined));
    mocked.blockMember.mockResolvedValue('blocked');
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-block'));
    expect(mocked.blockMember).not.toHaveBeenCalled();
    await confirm();
    expect(mocked.blockMember.mock.calls).toEqual([['mina-id']]);
    expect(mockRouter.back).toHaveBeenCalledTimes(1);
  });

  it('does not leave another page when the block is answered late', async () => {
    mocked.fetchPerson.mockResolvedValue(person('Mina'));
    let answer: (result: 'blocked') => void = () => undefined;
    mocked.blockMember.mockReturnValue(new Promise((resolve) => (answer = resolve)));
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-block'));
    await confirm();
    mockFocused = false;
    await act(async () => answer('blocked'));
    expect(mockRouter.back).not.toHaveBeenCalled();
  });

  it('stays when the block did not go through', async () => {
    mocked.fetchPerson.mockResolvedValue(person('Mina'));
    mocked.blockMember.mockRejectedValue(new Error('offline'));
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-block'));
    await confirm();
    expect(screen.getByText(ACTION_FAILED)).toBeTruthy();
    expect(mockRouter.back).not.toHaveBeenCalled();
  });

  it('reports with one of the fixed reasons', async () => {
    mocked.fetchPerson.mockResolvedValue(person('Mina'));
    mocked.reportMember.mockResolvedValue('reported');
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-report'));
    expect(screen.queryByText(REPORTED)).toBeNull();
    await fireEvent.press(screen.getByTestId('report-patient_info'));
    expect(mocked.reportMember.mock.calls).toEqual([['mina-id', 'patient_info']]);
    expect(screen.getByText(REPORTED)).toBeTruthy();
  });

  it('cannot be told not to report once the report is on its way', async () => {
    mocked.fetchPerson.mockResolvedValue(person('Mina'));
    mocked.reportMember.mockReturnValue(new Promise(() => undefined));
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-report'));
    await fireEvent.press(screen.getByTestId('report-other'));
    expect(screen.getByTestId('report-cancel')).toBeDisabled();
  });

  it('does not thank anyone for a report that failed', async () => {
    mocked.fetchPerson.mockResolvedValue(person('Mina'));
    mocked.reportMember.mockRejectedValue(new Error('offline'));
    await render(<PersonScreen />);
    await fireEvent.press(screen.getByTestId('person-report'));
    await fireEvent.press(screen.getByTestId('report-other'));
    expect(screen.queryByText(REPORTED)).toBeNull();
    expect(screen.getByText(ACTION_FAILED)).toBeTruthy();
  });

  it('says the same for someone gone, hidden or never there', async () => {
    mocked.fetchPerson.mockResolvedValue(null);
    await render(<PersonScreen />);
    expect(screen.getByText(PERSON_GONE)).toBeTruthy();
    expect(screen.queryByTestId('person-block')).toBeNull();
  });
});

describe('Blocked members', () => {
  it('reports one without unblocking them', async () => {
    mocked.fetchBlocked.mockResolvedValue([person('Mina', 'blocked')]);
    mocked.reportMember.mockResolvedValue('reported');
    await render(<BlockedScreen />);
    await fireEvent.press(screen.getByTestId('person-report'));
    await fireEvent.press(screen.getByTestId('report-harassment'));
    expect(mocked.reportMember.mock.calls).toEqual([['mina-id', 'harassment']]);
    expect(mocked.unblockMember).not.toHaveBeenCalled();
    expect(screen.getByText(REPORTED)).toBeTruthy();
    expect(screen.getByTestId('unblock-mina')).toBeTruthy();
  });

  it('unblocks one', async () => {
    mocked.fetchBlocked.mockResolvedValueOnce([person('Mina', 'blocked')]).mockResolvedValue([]);
    mocked.unblockMember.mockResolvedValue('unblocked');
    await render(<BlockedScreen />);
    await fireEvent.press(screen.getByTestId('unblock-mina'));
    expect(mocked.unblockMember.mock.calls).toEqual([['mina-id']]);
    expect(screen.getByTestId('blocked-nobody')).toBeTruthy();
  });
});
