/// <reference types="node" />
import { readdirSync, readFileSync } from 'fs';
import { join } from 'path';

import { supabase } from '@/lib/supabase';

import { expo } from '../../../../app.json';
import { deleteTray, fetchPhotoLinks, saveTray } from '../api';

jest.mock('@/lib/supabase', () => ({ supabase: { functions: { invoke: jest.fn() } } }));
jest.mock('expo-constants', () => ({ expoConfig: jest.requireActual('../../../../app.json').expo }));
const { version } = expo;
const invoke = supabase.functions.invoke as jest.Mock;
const tray = { saveKey: 'k', category: 'exam', date: '2026-12-23', photo: 'p' } as const;

beforeEach(() => invoke.mockReset());

it('tells a saved tray from a refused one and from no clear answer', async () => {
  invoke.mockResolvedValueOnce({ data: { status: 'saved' }, error: null });
  await expect(saveTray(tray)).resolves.toBe('saved');
  invoke.mockResolvedValueOnce({ data: { status: 'busy' }, error: null });
  await expect(saveTray(tray)).resolves.toBe('busy');
  invoke.mockResolvedValueOnce({ data: { status: 'deleted' }, error: null });
  await expect(saveTray(tray)).resolves.toBe('deleted');
  invoke.mockResolvedValueOnce({ data: { status: 'invalid_photo' }, error: null });
  await expect(saveTray(tray)).resolves.toBe('refused');
  invoke.mockResolvedValueOnce({ data: { status: 'not_retakeable' }, error: null });
  await expect(saveTray({ ...tray, retakeOf: 'old' })).resolves.toBe('gone');
  expect(invoke).toHaveBeenLastCalledWith('save-tray', { body: expect.objectContaining({ retake_of: 'old' }) });
  invoke.mockResolvedValueOnce({ data: null, error: new Error('offline') });
  await expect(saveTray(tray)).rejects.toThrow('offline');
  invoke.mockResolvedValueOnce({ data: {}, error: null });
  await expect(saveTray(tray)).rejects.toThrow();
});

it('treats a deletion as done only when the server says so', async () => {
  invoke.mockResolvedValueOnce({ data: { status: 'deleted' }, error: null });
  await expect(deleteTray('a')).resolves.toBeUndefined();
  invoke.mockResolvedValueOnce({ data: {}, error: null });
  await expect(deleteTray('a')).rejects.toThrow();
  invoke.mockResolvedValueOnce({ data: null, error: new Error('500') });
  await expect(deleteTray('a')).rejects.toThrow('500');
});

it('asks for links 50 at a time and never dates them later than the server does', async () => {
  jest.spyOn(Date, 'now').mockReturnValue(1000);
  invoke.mockImplementation(async (_name, { body }) => ({
    data: { photos: [{ tray_id: body.tray_ids[0], path: '/p' }], expires_in: 60 },
    error: null,
  }));
  const links = await fetchPhotoLinks(Array.from({ length: 51 }, (_, i) => `t${i}`));
  expect(invoke).toHaveBeenCalledTimes(2);
  expect(Object.keys(links)).toEqual(['t0', 't50']);
  expect(links.t0?.expiresAt).toBe(61_000);
  jest.restoreAllMocks();
});

it('sends the build and platform with a save, for the log event', async () => {
  invoke.mockResolvedValueOnce({ data: { status: 'saved' }, error: null });
  await saveTray(tray);
  expect(invoke.mock.calls[0][1].body).toMatchObject({ app_version: version, platform: 'ios' });
  // A build the database doesn't know can't join or save. A new version needs a migration.
  const migrations = join(__dirname, '../../../../supabase/migrations');
  const known = readdirSync(migrations)
    .map((file) => readFileSync(join(migrations, file), 'utf8'))
    .flatMap((sql) => sql.match(/app_build (as enum|add value)[^;]*/g) ?? []);
  expect(known.join(' ')).toContain(`'${version}'`);
});
