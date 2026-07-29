# Fixture recording script (Anthony, ~5 minutes, once)

These recordings become the project's permanent test voices — every future change is checked against them. Record with QuickTime (File → New Audio Recording) in a quiet room, normal speaking pace, one file per item. Say exactly what's written, including the "um"s. Tell Claude when done; conversion and placement are handled for you.

**1. mac-short** (~3 s)
> Sounds good, see you at seven.

**2. mac-medium** (~10 s, keep the fillers and the correction!)
> Um, so I was thinking we could, uh, meet on Tuesday — no wait, make that Wednesday — to go over the, um, the budget numbers.

**3. mac-long** (~35–45 s, read naturally like dictating an email)
> Hi team. Quick update on this week. The reports are almost ready, and I want to walk through three things before Friday. First, the summary page now updates on its own, so nobody needs to copy numbers by hand anymore. Second, I noticed a few claims that need a second look, and I'll send those in a separate message this afternoon. Third, and this is the important one, please double check your sections before Thursday evening, because I'd like to send the final version out first thing Friday morning. Thanks everyone.

**4. vocab-terms** (~10 s)
> At Zion this Sabbath we discussed Ahnsahnghong's teachings, and afterward I emailed the OptimuMedicine billing team.

**5. newline-commands** (~8 s, say the words "new line" and "new paragraph" out loud)
> First point. New line. Second point. New paragraph. Final thoughts go here.

**6. list-test** (~10 s)
> We need three things. One, the projector. Two, the cables. Three, the schedule for Sunday.

**7. noisy** (~8 s) — turn on some background noise (music or a fan), then:
> Sounds good, see you at seven.

**8. silence** (2–3 s) — record the quiet room, say nothing.

That's it. The files land in `daemon/tests/fixtures/audio/` after conversion, with the reference sentences stored in `manifest.json`.
