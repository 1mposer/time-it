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

**2026-12-23, second live read, after the owner moved his pages.** The file now has five pages: App icons, Website layout, Onboarding Flow, App Store 1.0.1 and 1.0.1 (the current screens and the floating plus button screens). Read it live again before use. What this read adds:

- **The pasted screens still depend on the archive file.** The new file has no variable collections and no styles of its own. The screens on the 1.0.1, Onboarding Flow and Website layout pages use the archive's variable collections (Semantic, System Colors, Layout), its "TimeIt/..." styles and its components (the phone frame, the week dots, the ring and others). Only the App icons set and the App Store page are self-contained.
- **Light and dark are separate frames.** A pair is told apart by the word "dark" or "light" in a label beside the frame, or in the frame name on the floating plus button screens. No frame sets a variable mode, although the archive's colour collections have Light and Dark modes.
- **The 1.0.1 page uses a fourth naming pattern:** screens as "Area / Screen", labels as "Label: name dark", row titles as "Row title: name".
- **No status mark** (orange stale outline, red deprecated outline) is on the pages that were moved.

The first thing this ticket must settle is therefore the foundation: where the variables, styles and components of the new file live (the archive as a library, copies inside the new file, or a small library file of their own). The other rules build on that answer.

**2026-12-23, the owner.** He stated that both Figma files are unreliable and that a plan must be set to update them completely. His words are in the map under "Not yet specified". No plan is written yet; he sets it with the session that takes this up.

**2026-12-23, an inventory of every Figma rule already written, by two agents.** Start here.

- Rules in this repo, about 80, each with its place: [research/14-figma-rules-inside-the-repo.md](../research/14-figma-rules-inside-the-repo.md).
- Rules outside the repo (the owner's global instructions, the skills, the session notes and the rest of his setup), about 50: kept out of this public repo, on the Linux machine in `~/time-it-ship-ledger/figma-rules-2026-12-23/`. Read its `README.md` first. It holds the full summary, and one finding that changes the question "where is the one place they are written".

What the repo inventory shows:

- **Rules that carry over as they are:** Figma before code (ADR-0008), no design values in docs (ADR-0009), Figma facts come from a live read only, the session does not call Figma itself and a second agent proves the work with node ids and pictures, owner decisions on one page with a picture per frame.
- **`docs/design/FIGMA.md` is the old file's record.** About 25 of its 282 lines are rules or tool facts that carry over. The rest is addresses, about 477 node ids, gate states and history. It also breaks its own rule: it says it holds no inventory, and it holds page maps and frame lists.
- **The repo defines no status mark.** The orange stale outline, the red deprecated outline, "edit in place", "one current set per page" and "no half-built screen for approval" are written only outside the repo.
- **"Figma before code" has exceptions that no rule lists.** The owner made code-first exceptions several times. The order "approve, then move to the screens page, then build" is written three different ways.
- **Delete or archive:** the old record shows both. One rule is needed.
- **Spacing:** the 1.4x rule asks for 8 and 4 steps. The old file's spacing steps (4, 8, 10, 14, 16) do not fit it, and the new file has no spacing variables.
- **Light and dark:** the old rule is separate pages and a variable mode on the frame. The new file has both on one page, with no mode.
- **Small faults:** ADR-0008 points to a wrong section of FIGMA.md; `ios/README.md` names the old file as the source of truth; Swift comments cite node ids of the old file.
- **No rule exists yet for:** names of frames and layers, the pages of the new file, where its variables, styles and components live, an "approved" mark, and where the new file's link is written.
