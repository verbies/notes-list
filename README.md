# Notes

A list, timer and notes app for iPhone. The app itself is a web page hosted on Vercel; the iPhone app is a thin full-screen wrapper around it.

**Live site:** https://notes-app-vercel-chi.vercel.app/
**Latest iPhone build:** [Notes.ipa](../../releases/latest/download/Notes.ipa) (see [all releases](../../releases))

## How it fits together

| Folder | What it is | How it ships |
| --- | --- | --- |
| `web/` | The whole app: `index.html`, offline support (`sw.js`), icons | Deployed to the Vercel project `notes-app-vercel` |
| `ios/` | Swift wrapper that opens the site full screen | Built into an unsigned IPA by GitHub Actions |
| `tools/` | `subset-icons.py` rebuilds the icon file; `badges.py` redraws the task badges into `web/index.html` | Run by hand when icons or badges change |

Because the iPhone app loads the site, **changes to `web/` reach the phone on the next launch with no new IPA**. Only changes to `ios/` (app name, icon, bundle ID, native behavior) need a rebuild.

## Getting the IPA

Every push that touches `ios/` runs **Build IPA** and publishes a release with `Notes.ipa` attached. You can also run it by hand: Actions → Build IPA → Run workflow.

The IPA is unsigned. Install it with a sideloading tool that signs it for your device, such as AltStore or Sideloadly.

## Working offline

`web/sw.js` saves a copy of the app the first time it loads. After that, the app opens and works without a connection, and your data stays on the phone (browser storage key `notes.v3`). The iPhone wrapper lists the site under `WKAppBoundDomains`, which is what lets that offline copy run inside the app.

## Changing icons

The app ships only the icons it uses (about 10 KB instead of 770 KB). After adding a new `ti-...` icon to `web/index.html`:

```bash
pip install fonttools brotli
python3 tools/subset-icons.py
```

## Moving the site

If the Vercel address changes, update it in two places: `appURL` in `ios/Sources/WebViewController.swift` and `WKAppBoundDomains` in `ios/project.yml`. Then rebuild the IPA.
