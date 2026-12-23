# Slice 02b review request: camera and privacy check

Branch `taesan518-del/slice/02b-camera-privacy-check`, built on 24 Dec 2026.

## Questions for San
Each has a working choice in place that is easy to undo.

1. **Are you comfortable with Google's terms?** Google's Gemini API terms say "You may not use the Services in clinical practice, to provide medical advice". TrayDaye checks photos of tray set-ups for privacy and gives no advice, so I read it as allowed, but I'm not a lawyer. The same terms say paid use isn't used to improve Google's products, that prompts are logged "for a limited period of time" to detect misuse, and that data may be held in any country where Google has facilities. The privacy notice says photos may be processed outside Australia. Please read https://ai.google.dev/gemini-api/terms before any real member joins, and check that your key belongs to a paid-tier project.
2. **Should members see a "Try again" button for an unchecked photo?** privacy-rules.md describes one. You didn't list it, so I left it out. The server retries by itself up to eight times over 24 hours.
3. **Should the app say why a photo was deleted?** For now it says the photo didn't pass the privacy check, not whether it was a face, a screen, a name or an X-ray. The reason is stored, so this is a small change.
4. **Should a tray say "waiting to be checked"?** For now an unchecked photo looks the same as a checked one to its owner.
5. **After nine failed checks, the photo stays until the 24 hours are up.** privacy-rules.md said to delete it straight away, which would be 15 minutes sooner. You asked for deletion after 24 hours, so I kept one rule and updated the doc.
6. **The privacy notice covers photos and Gemini only.** It is in Me > Settings, and the camera screen has a one-line version. Joining doesn't show it. The other lines in privacy-rules.md (hosting, PostHog, carrying data over, member search) are still to be added before any real member joins.
