# Tour resources

Bundled as `Welcome/Tour/` (xn_tour.mm, `XNTourResourcePath`).

- `you-need-access.html`: the staged Pathfinder step's page.
- Clips (not produced yet): `swipe.mp4`, `edge-drag.mp4`, `archive.mp4`, `peek.mp4`.
  2-4 s, muted, looped, recorded from the real UI on the Testing Display.
  A missing clip means the callout shows text only. Drop the files in this folder; the
  standalone build copies the whole folder, the Chromium build lists them in
  `src/BUILD.gn` (`welcome_tour`).
