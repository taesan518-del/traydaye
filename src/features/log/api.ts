import Constants from 'expo-constants';
import { Platform } from 'react-native';

import { supabase } from '@/lib/supabase';

import type { Category } from './categories';
import type { Day } from './dates';

// The private log: totals and trays come from the database under row-level security. Saving,
// deleting and photo links go through Edge Functions. Failures throw.

/** `latest` is the latest tray whose photo is still there, or a tray without one if none is. */
export type LogDay = { date: Day; count: number; latest: string };

export type LogMonth = {
  total: number;
  weeks: number;
  days: LogDay[];
  categories: { category: Category; count: number }[];
  recent: Category[];
};

export type Tray = {
  id: string;
  procedure_category: Category;
  tray_date: Day;
  saved_at: string;
  /** `private`: passed the privacy check. `blocked`: failed it. Otherwise not checked yet. */
  status: 'checking' | 'check_failed' | 'private' | 'blocked';
  check_cutoff_at: string;
  photo_purged_at: string | null;
  /** Why a `blocked` photo failed its check. */
  blocked_for: BlockReason[];
};

export type BlockReason = 'face' | 'screen' | 'name' | 'xray' | 'patient_document';

const TRAY_COLUMNS = 'id, procedure_category, tray_date, saved_at, status, check_cutoff_at, photo_purged_at, blocked_for';

export async function fetchLog(month: Day): Promise<LogMonth> {
  const { data, error } = await supabase.rpc('my_log', { p_month: month });
  if (error || !data) throw error ?? new Error('my_log returned no data');
  return data as LogMonth;
}

export async function fetchDay(day: Day): Promise<Tray[]> {
  const { data, error } = await supabase
    .from('trays')
    .select(TRAY_COLUMNS)
    .eq('tray_date', day)
    .order('saved_at', { ascending: false })
    .returns<Tray[]>();
  if (error) throw error;
  return data ?? [];
}

/** Null if the tray has been deleted. */
export async function fetchTray(id: string): Promise<Tray | null> {
  const { data, error } = await supabase.from('trays').select(TRAY_COLUMNS).eq('id', id).maybeSingle<Tray>();
  if (error) throw error;
  return data;
}

export type NewTray = {
  /** One per tray being saved, kept across retries, so a retry never adds a second tray. */
  saveKey: string;
  category: Category;
  date: Day;
  /** Base64 of a photo from preparePhoto. */
  photo: string;
  /** The tray whose deleted photo this one replaces. Its category and date are kept. */
  retakeOf?: string;
};

/**
 * `saved`: it is in the log. `refused`: it isn't, and never will be without changes. `busy`: an
 * earlier copy of this save is still running. `deleted`: it was saved, then deleted elsewhere.
 * `gone`: the entry being retaken was deleted, or already has a new photo. Anything else throws, and may or may not have saved.
 */
export async function saveTray(tray: NewTray): Promise<'saved' | 'refused' | 'busy' | 'deleted' | 'gone'> {
  const { data, error } = await supabase.functions.invoke<{ status?: string }>('save-tray', {
    body: {
      save_key: tray.saveKey,
      category: tray.category,
      date: tray.date,
      photo: tray.photo,
      retake_of: tray.retakeOf,
      app_version: Constants.expoConfig?.version ?? '',
      platform: Platform.OS,
    },
  });
  if (error || !data?.status) throw error ?? new Error('save-tray returned no status');
  if (data.status === 'saved' || data.status === 'busy' || data.status === 'deleted') return data.status;
  if (data.status === 'not_retakeable') return 'gone';
  return 'refused';
}

/** Resolves only once the server confirms that the tray and its photo are gone. */
export async function deleteTray(id: string): Promise<void> {
  const { data, error } = await supabase.functions.invoke<{ status?: string }>('delete-tray', {
    body: { tray_id: id },
  });
  if (error || data?.status !== 'deleted') throw error ?? new Error('deletion not confirmed');
}

export type Notice = {
  id: string;
  procedure_category: Category;
  tray_date: Day;
  saved_at: string;
  purge_reason: 'unsafe' | 'check_expired';
  blocked_for: BlockReason[];
};

/** Trays whose photo was deleted by the privacy rules, and whose owner hasn't been told. */
export async function fetchNotices(): Promise<Notice[]> {
  const { data, error } = await supabase
    .from('trays')
    .select('id, procedure_category, tray_date, saved_at, purge_reason, blocked_for')
    .not('photo_purged_at', 'is', null)
    .is('owner_notice_seen_at', null)
    .order('photo_purged_at', { ascending: false })
    .limit(20)
    .returns<Notice[]>();
  if (error) throw error;
  return data ?? [];
}

export async function markNoticesSeen(ids: string[]): Promise<void> {
  const { error } = await supabase.rpc('mark_notices_seen', { p_tray_ids: ids });
  if (error) throw error;
}

export type PhotoLink = { uri: string; expiresAt: number };

const LINKS_PER_REQUEST = 50;

/** Links to the caller's own photos. A photo that can't be shown is simply missing. */
export async function fetchPhotoLinks(ids: string[]): Promise<Record<string, PhotoLink>> {
  const links: Record<string, PhotoLink> = {};
  for (let at = 0; at < ids.length; at += LINKS_PER_REQUEST) {
    // Counted from before the request, so the app's expiry is never later than the link's.
    const asked = Date.now();
    const { data, error } = await supabase.functions.invoke<{
      photos: { tray_id: string; path: string }[];
      expires_in: number;
    }>('photo-urls', { body: { tray_ids: ids.slice(at, at + LINKS_PER_REQUEST) } });
    if (error || !data) throw error ?? new Error('photo-urls returned no data');
    for (const { tray_id, path } of data.photos) {
      links[tray_id] = {
        uri: `${process.env.EXPO_PUBLIC_SUPABASE_URL}${path}`,
        expiresAt: asked + data.expires_in * 1000,
      };
    }
  }
  return links;
}
