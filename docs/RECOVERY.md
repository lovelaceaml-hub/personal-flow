# Recovery

What to do when a device, a key or the database is lost. **Nobody has followed these steps yet.** They were written on December 23, 2026 from the source and the setup guide, and checked against the source by a second reader. Correct them the first time they are used, and update G-34 in the [register](intelligence/FINDINGS.md#g-34).

First, always: quit the app and copy the whole `~/.personal-flow` folder somewhere safe.

## The iPhone app will not open

The 7-day profile has ended. The text is still on the phone.

1. Unlock the phone, on the Mac's Wi-Fi or plugged in.
2. In the Mac app choose **Settings → Devices → Renew Now**, or run `bash scripts/resign-iphone.sh --force` from an updated `main` checkout.
3. Do not delete the app first. That removes its library and recordings.

A family iPhone that is on the list: choose **Update App Now** under **Settings → Devices → Family iPhones → Manage**. If it says **Access ended**, scan a new code from **Show Code** there. Its history is only on that phone, so never delete the app.

## A new or erased iPhone

1. Pair it with the Mac in Xcode. Find its identifier with `xcrun devicectl list devices`.
2. Run `PF_IOS_DEVICE=IDENTIFIER bash scripts/resign-iphone.sh --force`. Without it the script looks for the old phone and says it is unreachable, and so does **Renew Now**. After one install it remembers the new phone.
3. Follow [iPhone setup](SETUP-GUIDE.md#2-iphone-setup-free-apple-id-personal-team) and scan the setup code from the Mac. It brings the keys and the synced library.
4. Lost for good: recordings that were waiting for **Retry** on the old phone, and anything it had not synced.

## A new Mac

1. Move the old Mac's data with Migration Assistant if you can. That brings the login keychain, the database and the signing key.
2. Without the old keychain, enter the provider keys again under **Settings → Providers**.
3. The app has no field for an existing sync key. Do not enter the old sync file's id, because the new Mac would not be able to read it. Restore the database first, as below. Then enter a GitHub token under **Settings → Devices**, choose **Create Private Gist**, and scan the new setup code on the iPhone.
4. Sign in to Xcode with the same Apple account, clone the repository, build the Mac app and renew the iPhone app.
5. Load the renewal job again. Its launcher lives outside this repository.

## A damaged database

**Do not open Mac 2.13, iPhone 3.8 or anything older with an older database and the current recordings folder.** On opening, the app adds an empty dictation for each recording it does not find in the database, then syncs. In those versions the empty dictation counts as newer than the real text and replaces it on both devices (D-18). Later versions let the real text or its deletion win, as long as the other device or the sync file still has it. Move the recordings away in any case, and let the first sync finish before pressing **Retry**.

1. Quit the app and make the safe copy above.
2. Pick the newest good database copy. `~/.personal-flow/backups` holds the last two made before installs. The backup project keeps dated copies in Drive and has a rehearsal command that opens one without touching the live file.
3. Check it with `sqlite3 COPY 'pragma integrity_check'` and compare row counts.
4. Move every recording out of `~/.personal-flow/recordings` into the safe copy. Do not leave any behind.
5. Put the database copy in place of `personal-flow.db`, and move any `-wal` and `-shm` files away. An old `-wal` file would damage it.
6. Open the app and let it sync. Text saved on the other device or in the sync file comes back. Text deleted since the copy was made may come back too.
7. Compare **Records → Dictations** with the safe copy before throwing anything away. A recording whose text did not come back is in the safe copy.

## A bad Mac release

1. Quit the app.
2. Copy the version you want from `~/.personal-flow/previous-apps` to `/Applications/Personal Flow.app`.
3. Keep the current database if the older version opens it. Go back to the copy made before that install only if it does not, and then follow **A damaged database**.

## A key that may have been seen by someone

1. Make a new key at the provider and revoke the old one there. Revoking is what protects you.
2. Save the new key in the Mac app, then scan the setup code again on the iPhone.
3. A GitHub token follows the same steps. Give it only the gist permission.
4. The key that encrypts sync cannot be changed on its own today. G-19 covers it.
