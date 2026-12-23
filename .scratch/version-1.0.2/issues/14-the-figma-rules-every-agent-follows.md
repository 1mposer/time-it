# The Figma rules every agent follows

Type: grilling
Status: open

## Question

The owner, 2026-12-23: "Figma is a bottleneck for this project. The Figma rules are not clearly defined, which means that any agent that you and I send to Figma has their own way of doing things, which is not going to work." The same day he renamed the old design file to "Time it archive" and started a new working file (the link is in `docs/design/FIGMA.md` once that file is updated; until then ask the owner). He moves over only the pages he judges necessary.

Rules exist today, but in many places: `docs/design/FIGMA.md` (about 90 KB, written for the old file), ADR-0008 (Figma comes before code), the `edit-loop` skill, the owner's global instructions (an orange outline on a stale frame) and session notes (a red outline on a deprecated screen, edit in place for a small change, one current set per page, the 1.4x spacing rule, no half-built screen for approval).

Which rules does every agent follow in the new file, and where is the one place they are written? Cover at least: the pages and what each is for, where a new frame goes, names of frames and layers, the status marks (stale, deprecated, approved), variables and styles, what an agent may never change, and how an agent proves what it did (node ids and a picture). Four tickets of this map need a Figma frame and wait for this answer.

## Comments

**2026-12-23, a live read of the new file by a read-only agent, while the owner was still pasting pages.** The file changes; read it live again before use. What the read showed about rules:

- The new file has no variables and no paint, text or effect styles, and one local component. The token collections and the `Meta / Stale outline` style of the old file did not come over.
- Each page names its frames in its own way: the App Store page uses "01 · light · One score for each day", the website page uses "A · Centred phone with floating cards", the onboarding page uses sentence case with a hyphen.
- The deprecated mark is in use (two App Store frames, name prefix "DEPRECATED · ", red outline). No frame carries the orange stale mark.
- The App Store page holds two sets that both look current (the first set and the site-theme set, in a different order). The rule "one current set per page" needs a ruling there.
- The website page has loose nodes outside any section and one layer with a default name.
- Auto layout is used on the website frames and not on the App Store or onboarding frames.
