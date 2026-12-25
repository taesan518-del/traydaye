import { supabase } from '@/lib/supabase';

// Finding members, friends, blocks and reports. Everything is a database function that takes the
// caller from the session. Failures throw; someone who can't be seen is `not_found` or null.

export type Relation = 'none' | 'sent' | 'received' | 'friends' | 'blocked';
export type Person = { id: string; first_name: string; last_name: string; username: string; relation: Relation };
export type Connections = { friends: Person[]; received: Person[]; sent: Person[] };

async function call<T>(name: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data as T;
}

export type SearchResult =
  | { status: 'ok'; people: Person[] }
  | { status: 'too_short' | 'rate_limited' | 'not_member' };
export const searchMembers = (query: string) => call<SearchResult>('search_members', { p_query: query });

export const fetchPerson = (id: string) => call<Person | null>('member_card', { p_id: id });
export const fetchConnections = () => call<Connections>('my_connections');

/** What an action left between the two people, or why it did nothing. */
export type Outcome = 'none' | 'sent' | 'received' | 'friends' | 'declined' | 'not_found' | 'rate_limited';
export const sendRequest = (id: string) => call<Outcome>('send_friend_request', { p_other: id });
export const answerRequest = (id: string, accept: boolean) =>
  call<Outcome>('answer_friend_request', { p_other: id, p_accept: accept });
export const cancelRequest = (id: string) => call<Outcome>('cancel_friend_request', { p_other: id });
export const removeFriend = (id: string) => call<Outcome>('remove_friend', { p_other: id });

export const fetchWelcome = () => call<Person | null>('welcome_offer');
export const answerWelcome = (id: string, accept: boolean) =>
  call<'friends' | 'declined' | 'answered' | 'not_found'>('answer_welcome', { p_person: id, p_accept: accept });

export const blockMember = (id: string) => call<'blocked' | 'not_found'>('block_member', { p_other: id });
export const unblockMember = (id: string) => call<'unblocked'>('unblock_member', { p_other: id });
export const fetchBlocked = () => call<Person[]>('my_blocks');

export type ReportReason = 'patient_info' | 'inappropriate' | 'harassment' | 'other';
export const reportMember = (id: string, reason: ReportReason) =>
  call<'reported' | 'not_found' | 'invalid_reason' | 'rate_limited'>('report_member', { p_other: id, p_reason: reason });
