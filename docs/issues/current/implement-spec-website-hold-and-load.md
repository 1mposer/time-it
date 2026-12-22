# Implementation spec — website: a shorter hold, and the libraries on our own host

> Written 2026-12-22 from the owner's rulings of the same day, after the search and speed audit of https://timeit.ae.
> **Repo:** [`1mposer/time-it-site`](https://github.com/1mposer/time-it-site), file `index.html` (one file with its own styles and scripts). This spec lives in the app repo so that GitHub Pages does not publish it.
> **Base branch:** `claude/subtract-first` in the site repo (it removes the `noindex` line and the two old preview folders). If it has been merged, branch from `main`.
> **Do not push to `main`.** `main` is the live site. Push a branch and report; the owner decides when it goes live.
> **Order:** part A first, then part B. One commit for each part. Commit subjects follow the site repo's form: `Home page: <what is now true>`.

---

## 0. Words used here

- **Sequence:** the hero animation, from the flat map to the tagline landing. In code its progress is `x`, from 0 to 1.
- **Hold:** the time during which the page ends at the hero. In code: the class `locked` on `<html>`, set by `setLock()`, which hides everything under the hero with `display: none`.
- **Open:** the moment the sections under the hero exist (`pageReleased` becomes true, the class `page-open` is set).

## 1. What is true today (read the code before changing it)

- The sequence starts only when the visitor scrolls (`goal = t > .02 ? 1 : 0` in the `play` and `adaptive` drivers). A visitor who does not scroll sees the flat map and the word "SCROLL" for ever.
- The sequence takes 9 seconds (`AUTHORED_RATE = 1 / 9`, and `1 / 9` again inside the drivers). A fast scroll can run the part before `FIRE_START` (0.75) at up to twice that pace.
- After the tagline lands (`x >= .985`, `finishedOnce`), the page stays closed. The scene rests (`PAN_REST_SECONDS`), the title pans in, and the chevron waits (`CUE_DELAY_SECONDS`). Only then does `pan()` set `pageReleased`. This adds about 2 seconds.
- The hero is 800vh tall (`len = 8`). The scroll position chooses nothing once the clock runs, but the visitor still has to travel that height.
- Measured in the audit, scrolling without a pause: the page opened after about 9 seconds on a phone, 15 on a tablet and 18 on a desktop with a mouse wheel.
- With motion turned off on the device there is no hold. That stays as it is.

## 2. Part A — the shorter hold

**Owner's ruling:** keep the rule that nobody scrolls past an unfinished sequence. Shorten it three ways.

1. **The sequence starts by itself** when the hero is ready (the first frame has been drawn). No scroll is needed.
2. **The sequence takes about 5 seconds** in place of 9. Keep the proportions of its chapters. Keep the rule that the part from `FIRE_START` plays at the authored pace, and that a fast scroll may speed up the part before it to at most twice the pace. Put the duration in one named constant; today the number 9 is written in three places.
3. **The page opens the moment the tagline lands** (`finishedOnce`). The rest, the title pan and the chevron keep their look and their timing, but they no longer keep the page closed.

**Target:** from the hero's first frame to the open page, 5.5 seconds or less with no input at all, on a phone and on a desktop.

### The part that needs design: the scroll height

Once the sequence plays on the clock from the top of the page, 800vh of scroll height has no purpose. A visitor who watched the sequence without scrolling must not then scroll through eight empty screens.

- Requirement: after the sequence has finished, the title rest position is at most one screen of scroll below where the visitor is.
- Requirement: the change must not move anything on screen (layout shift stays 0), also when the visitor did scroll during the sequence.
- The existing `applyLen()` and `measureScroll()` already resize the hero when the pan stretch is added; start there. The desktop guided scroll reads rest positions from the layout, so check it after the change.
- If two designs meet the requirements, take the one that removes more code. If none does, stop and report the choices to the owner. Do not add a second mechanism to repair the first.

### What must still be true after part A

- The sequence cannot be scrolled past before it finishes, on every visit. Nothing is remembered between visits.
- Scrolling back to the top after the page has opened does not replay the sequence and does not close the page. (Today the drivers rewind at the top; with a clock start that would loop.) The debug bar's "replay" still works.
- `?hold=0`, `?len=`, `?driver=` and the debug bar keep working.
- Motion turned off: unchanged (no hold, the still, all parts shown).
- The failure path is unchanged: if a library, WebGL or the data fails, the page shows the finished still and is fully open.
- The README section "How the home page behaves" is rewritten to state the new behaviour. Its sentence about the title having to land and rest before the page opens is no longer true.

## 3. Part B — the libraries and the first second

**Owner's ruling:** measure first. The audit's speed reason for a static poster did not hold up against its own numbers: the hero was ready 1.5 to 2.5 seconds after load on a slow phone profile, and the hold was 9 to 18 seconds. The page also already has a finished still, which is the default without the class `js`.

### B1. Measure (before any change in part B)

Measure the **gap**: the time from navigation start to the hero's first drawn frame (`window.__timeitReady`, or the first call of `frame()`), during which the screen shows only the dark ground and "SCROLL".

- On the built branch after part A, with the real hosts (`unpkg.com`, `cdn.jsdelivr.net`, `tiles.openfreemap.org`). If the container's network refuses them, say so at once; do not substitute local copies for this measurement, because the hosts are what is being measured.
- Two profiles: desktop 1440×900 unthrottled, and a phone at 390×844 with 150 ms latency, 1.6 Mbps and CPU slowed 4 times. Cold cache. Ten runs each. Report the median and the worst run, and how much of the gap each host accounts for.

### B2. Self-host the two libraries (do this whatever B1 shows)

The reason is reliability, not speed: each outside host is one more thing whose failure swaps the hero for the still.

- Copy `maplibre-gl@4.7.1` (`dist/maplibre-gl.js`, `dist/maplibre-gl.css`) and `three@0.160.0` (`build/three.module.min.js`) into `assets/vendor/`, with each package's licence file. Do not change the versions: the dot field reads `map.transform.pixelMatrix`, which is not public API.
- Check that the sha384 of each copied file equals the `integrity` value in `index.html` today. If one differs, stop.
- Point the stylesheet, the script, the import map and the `modulepreload` at the local files. Remove the two `preconnect` lines and the now needless `integrity` and `crossorigin` attributes.
- The map tiles and fonts stay on OpenFreeMap.
- Read `privacy.html`. If it names the hosts a visitor's browser contacts, correct the list. Do not change the page's address.
- Measure the gap again, same method, and report before and after.

### B3. Cover the gap only if the measurement asks for it

- If the median gap on the phone profile after B2 is **1.0 second or less**: do nothing more. Report the number.
- If it is **more than 1.0 second**: show the existing still until the hero's first frame is ready, in place of the dark screen. Reuse the still that the page already has; today the inline script in `<head>` hides it by adding `js` at once. The handover from still to live scene must not flash or shift.
- **Do not make a new poster image.** If the existing still cannot be reused, stop and report what would be needed.

## 4. Not in this spec

- The title, description, heading and other search markup; `robots.txt`; `sitemap.xml`. They are a separate piece of work.
- New pages, the idle render loop, image formats, the guided scroll's design, the footer.
- Any change to `privacy.html` or `support.html` beyond the one correction in B2.

## 5. How to check the work

Serve the repo locally and drive it with the installed Playwright. For each of 390×844 (touch), 820×1180 (touch) and 1440×900 (mouse):

| Check | Passes when |
|---|---|
| No input after load | The sequence plays and the page is open 5.5 seconds or less after the hero's first frame |
| Fast scroll from the first moment | The sections cannot be reached before the tagline has landed |
| After the sequence, no scroll during it | The title rests within one screen of scroll |
| Scroll to the top after the page opened | The sequence does not replay; the page stays open |
| Layout shift across the whole visit | 0 |
| Motion turned off | No hold, the still, all sections shown, as before |
| A library request blocked | The still shows and the page is fully open |
| Desktop guided scroll | One gesture moves one rest position: title, score, hours, activity cards |

Take a screenshot of each rest position at each size, at `deviceScaleFactor: 2`, and look at them.

## 6. What to report

- The timings table: before (from this spec's section 1), after part A, after part B.
- The B1 and B2 gap numbers, and the B3 decision with its reason.
- The design chosen for the scroll height, in two or three sentences, and what it removed.
- Each row of the section 5 table as passed or failed, with the measured value.
- Anything this spec got wrong about the code.
