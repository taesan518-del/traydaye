# Data model

## Guesses to confirm with San
1. Sign-in is Supabase Auth email one-time code. Public sign-up is switched off. The Edge Function `redeem-invite` checks a code San issued and creates the account.
2. Friends are added only by friend code or link (there is no search). The other person has to accept the request.
3. Procedure category is required and is picked from a fixed list: `exam_hygiene`, `restorative`, `endodontic`, `extraction_surgical`, `prosthodontic`, `other`.
4. Trays have no caption or other free-text field (rule 7).
5. Sharing is chosen at capture time. A private log cannot be shared later.
6. Bites: one per person per tray, can be undone, and you cannot Bite your own tray.
7. Waves go only between friends, at most one per pair in 24 hours.
8. San awards achievements and handles reports in the Supabase dashboard. The app has no admin screens.
9. Push notifications cover social events only (friend request, accepted, wave, Bite). There are never reminders to log, because the pilot asks whether people log without being chased.
10. Avatars are built from bundled art. There are no profile photos.
11. Android is in scope as well as iPhone. The widget is iPhone only.

## Conventions
- Ids are `uuid`. Times are `timestamptz`, stored in UTC.
- RLS is on for every table. Anything not listed under Access is denied.
- "Friend" means an accepted friendship with no block in either direction. Helper SQL functions `are_friends(a, b)` and `is_blocked(a, b)` are `security definer`.
- "Service" means an Edge Function using the service role, or San in the dashboard.
- Every user foreign key is `on delete cascade` from `auth.users`.

## Tables

### profiles
| column | type | notes |
|---|---|---|
| id | uuid PK | = auth.users.id |
| display_name | text | 2 to 30 chars |
| friend_code | text unique | 8 chars, generated |
| outfit | jsonb | `{slot: outfit_item_id}`, trigger checks the user owns each item |
| created_at | timestamptz | |

Access: read by self and friends. Anyone else can only use the RPC `lookup_friend_code(code)`, which returns `id`, `display_name` and `outfit`, and returns nothing if either person has blocked the other. Self can update `display_name` and `outfit`. Insert is service only (`redeem-invite`).

### cohort_invites
| column | type | notes |
|---|---|---|
| code | text PK | single use |
| expires_at | timestamptz | |
| used_by | uuid null | |
| used_at | timestamptz null | |

Access: service only.

### friendships
| column | type | notes |
|---|---|---|
| requester_id | uuid | |
| addressee_id | uuid | |
| status | enum `pending`, `accepted` | |
| created_at, responded_at | timestamptz | |

PK (requester_id, addressee_id). One row per pair regardless of direction (unique index on least/greatest). The two ids must differ.
Access: read by either party. Insert by the requester as `pending`, refused if either has blocked the other. Update by the addressee to `accepted` only. Delete by either party (decline or unfriend).

### blocks
| column | type | notes |
|---|---|---|
| blocker_id | uuid | |
| blocked_id | uuid | |
| created_at | timestamptz | |

PK (blocker_id, blocked_id).
Access: read, insert and delete by the blocker only. An insert trigger deletes any friendship between the pair.

### trays
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| owner_id | uuid | |
| procedure_category | enum | see guess 3 |
| photo_path | text | `tray-photos/{owner_id}/{id}.jpg` |
| intent | enum `private`, `share` | chosen at capture |
| status | enum `private`, `checking`, `shared`, `blocked`, `check_failed` | |
| created_at | timestamptz | |
| shared_at | timestamptz null | |

Access: the owner reads all of their own trays. Friends read only rows with `status = 'shared'`. Insert is by the owner, and a trigger sets `status` from `intent` (`private` or `checking`). The owner can update `procedure_category` only. `status` and `shared_at` are service only (privacy-check). Delete by the owner.

### privacy_checks
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| tray_id | uuid | cascade |
| result | enum `safe`, `unsafe`, `error`, `timeout` | |
| reasons | text[] | `face`, `screen`, `name`, `xray`, `patient_document` |
| model | text | Gemini model id |
| duration_ms | int | |
| created_at | timestamptz | |

Access: read by the tray owner. Write is service only.

### bites
| column | type | notes |
|---|---|---|
| tray_id | uuid | cascade |
| user_id | uuid | |
| created_at | timestamptz | |

PK (tray_id, user_id).
Access: rows are read by the biter and by the tray owner (rows from blocked users are hidden). Friends see only a count, through the `security definer` RPC `bite_counts(tray_ids)`. Insert by self on a tray the user can see that is not their own. Delete by self.

### waves
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| from_id | uuid | |
| to_id | uuid | |
| created_at | timestamptz | |

Access: read by the sender and the recipient. Insert with `from_id = self` to a friend, at most one per pair per 24 hours. No update or delete.

### hall_seen
| column | type | notes |
|---|---|---|
| viewer_id | uuid | |
| tray_id | uuid | cascade |
| seen_at | timestamptz | |

PK (viewer_id, tray_id). Drives the "new" marker: a friend's latest shared tray with no row here is new.
Access: read and write by the viewer only.

### outfit_items
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| slot | enum `head`, `face`, `body` | |
| name | text | |
| asset_key | text | bundled art |
| source | enum `starter`, `founding`, `achievement` | |

Access: read by any signed-in user (needed to draw friends' avatars). Write is service only.

### user_outfit_items
| column | type | notes |
|---|---|---|
| user_id | uuid | |
| item_id | uuid | |
| source | enum `starter`, `founding`, `achievement` | |
| unlocked_at | timestamptz | |

PK (user_id, item_id).
Access: read by self. Write is service only. Sign-up grants the starter items and the founding sunglasses. An achievement award grants its item.

### achievements
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| name | text | |
| description | text | |
| outfit_item_id | uuid | the item it unlocks |

Access: a user can read only the achievements they have been awarded, so the rest stay hidden. Write is service only.

### user_achievements
| column | type | notes |
|---|---|---|
| user_id | uuid | |
| achievement_id | uuid | |
| awarded_at | timestamptz | |

PK (user_id, achievement_id).
Access: read by self. Write is service only, and a trigger grants the outfit item.

### reports
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| reporter_id | uuid | |
| tray_id | uuid null | set null on delete |
| reported_user_id | uuid | |
| reason | enum `patient_info`, `inappropriate`, `harassment`, `other` | no free text |
| status | enum `open`, `actioned`, `dismissed` | |
| created_at | timestamptz | |

Access: the reporter reads their own reports and can insert reports about a tray or user they can see. Update is service only.

### push_tokens
| column | type | notes |
|---|---|---|
| user_id | uuid | |
| token | text unique | Expo push token |
| platform | enum `ios`, `android` | |
| updated_at | timestamptz | |

Access: read and write by self. The service reads tokens to send notifications.

## Storage
- The bucket `tray-photos` is private. The path is `{owner_id}/{tray_id}.jpg`, JPEG only, at most 1 MB.
- Insert: by the owner into their own folder only, for a tray row they own.
- Read: by the owner, and by friends when the tray is `shared`. Photos are served only by signed URLs that last 10 minutes.
- Delete: by the owner, and done automatically when the tray or account is deleted.
