import { supabase } from '@/lib/supabase';

import * as api from '../api';

jest.mock('@/lib/supabase', () => ({ supabase: { rpc: jest.fn() } }));
const rpc = supabase.rpc as unknown as jest.Mock;

it.each([
  ['search_members', { p_query: 'min' }, () => api.searchMembers('min')],
  ['member_card', { p_id: 'x' }, () => api.fetchPerson('x')],
  ['my_connections', undefined, api.fetchConnections],
  ['send_friend_request', { p_other: 'x' }, () => api.sendRequest('x')],
  ['answer_friend_request', { p_other: 'x', p_accept: false }, () => api.answerRequest('x', false)],
  ['cancel_friend_request', { p_other: 'x' }, () => api.cancelRequest('x')],
  ['remove_friend', { p_other: 'x' }, () => api.removeFriend('x')],
  ['welcome_offer', undefined, api.fetchWelcome],
  ['answer_welcome', { p_person: 'x', p_accept: true }, () => api.answerWelcome('x', true)],
  ['block_member', { p_other: 'x' }, () => api.blockMember('x')],
  ['unblock_member', { p_other: 'x' }, () => api.unblockMember('x')],
  ['my_blocks', undefined, api.fetchBlocked],
  ['report_member', { p_other: 'x', p_reason: 'other' }, () => api.reportMember('x', 'other')],
])('%s: never sends who is asking, and a failure throws', async (name, args, run) => {
  rpc.mockResolvedValueOnce({ data: 'answer', error: null });
  await expect(run()).resolves.toBe('answer');
  expect(rpc).toHaveBeenLastCalledWith(name, args);
  rpc.mockResolvedValueOnce({ data: null, error: new Error('offline') });
  await expect(run()).rejects.toThrow('offline');
});
