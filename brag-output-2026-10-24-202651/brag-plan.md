# Brag Plan: Perch (hype reel, 86.5 s)

## What is this app?
A menu-bar app (and Windows tray app) that manages your peripherals and runs your presentation tools: per-mouse button remapping, a Home of live quick actions, Zoom and Draw, Keystrokes, Workspaces, Vial keyboards, and a Stream Deck plugin. Release 2.8.1.

## The angle
A movie trailer for a utility. Quiet cold open lists everything on the desk ("a trackball, a mouse, a keyboard, a Stream Deck, a talk to give") and "four apps to run them" (ELECOM Mouse Assistant, Logi Options+, G HUB, Scroll Reverser, all named in the README). Then the drop: a bird lands on a mouse and the title slams. The rest is real UI, built up in layers and pushed into with the camera.

## Hook (0 to 8.7 s)
Black, one word-group per beat: A TRACKBALL. / A MOUSE. / A KEYBOARD. / A STREAM DECK. / A TALK TO GIVE. then AND FOUR APPS TO RUN THEM. with the four app names struck through. Music dips to near silence at 8.3 s.

## Key moments (storyboard, all times are seconds on the master timeline, locked to the music bars of 2.183 s)
1. Cold open 0.00-8.73. Quiet music bed. Ghost art of real devices and screens behind each line. Sequential text: five lines at one per 1.09 s (2 beats, each 0.8 s settled after a 0.3 s entrance), then the 2-line sentence held 2.1 s, chips staggered 0.3 s.
2. Title 8.73-13.10 (strong cue 8.74). Bird drops onto the mouse in the app icon (real icon layers), PERCH slams in, "Peripheral and Presentation Manager", "A menu-bar app, Mac and Windows".
3. ONE HOME 13.10-21.83. Real Home screen. Layers light up one at a time: live status, quick actions ("One click to switch things on or off"), the three hubs. Camera pushes into each.
4. EVERY BUTTON / EVERY MOUSE 21.83-34.90. Real Buttons pages: ELECOM IST Pro (pins, Button 6 = Highlighter / magnifier hold), Logitech MX Master 3S, Logitech G PRO X2 Superstrike. Per-app profiles.
5. KEYBOARDS TOO 34.90-43.65 (the music's own breakdown). Ergohaven Velvet (the app's built-in demo board: Vial 6, RMK, native key actions) and QK Alice Duo key maps; Key Tester and Typing Test named. "Then there's the stage." Music ducks to near silence 43.0-43.65.
6. PRESENT. 43.65-61.10 (the drop, strong cue 43.65, then cuts on the strong-cue run every 2 beats). Presenting hub, then 14 tools at 1.09 s each, each with a real UI crop (Cursor Ring preview, Keystrokes key caps, Mirror, and the real Home tiles for Zoom, Draw, Break Timer, Focus Dim, Keep Awake, Hide Desktop, Always On Top, Cursor Wrap, Auto Hide, Mouse Jump) and a big label. Progress line along the top.
7. DETAILS 61.10-69.80. Workspaces (drag to reorder, "Run one. Nothing quits."), Command-K search ("wrap"), Macros, "Undo. Not 'are you sure?'", drag to reorder, live previews.
8. STREAM DECK 69.80-78.56 (8.8 s, dedicated). 22 keys drawn from the plugin's real SVG art (on and off versions). Keys press in rhythm and light up; a screen beside it shows the matching effect for each press (Keep Awake, Cursor Ring, Keystrokes key caps, Mirror, Focus Dim) and the finale: the Workspace key launches Conference talk (Keynote, Zoom, Slack, Notes laid out). Caption: plugin 1.1.0, Shortcuts, CLI, perch:// links.
9. Final title 78.56-86.50 (strong cue 78.56). Icon, PERCH, version 2.8.1, macOS and Windows, backup and sync across Macs and PCs, "By Paul O'Malley". Music fades out.

## Tone
- Preset: cinematic. Creative direction: movie trailer for a utility, restrained-to-loud arc with a fake silence before each drop.
- Interpretation: big League Gothic caps, short declarative lines, hard cuts on strong cues, quiet-then-slam.

## Format: landscape 1920x1080, 30 fps. Duration: 86.5 s (user override of the 15-25 s default).

## Visual identity (from the project)
- Background: #06161C (teal-black, from the app icon fill #125261 / dark #082938). Text: #F4EEE6. Accent: #FF8A5B (the bird). UI blue #2F6BFF appears in the real screenshots.
- Fonts: League Gothic (display), JetBrains Mono (labels).
- Strongest visual: the bird-on-mouse icon (real layers) and the real dark UI.

## Source visuals (all real)
Snapshots of the app via `--snapshot-settings` on a scratch debug copy with demo data (PERCH_DEMO_HOME, made-up devices and workspaces; PERCH_DEMO_VELVET for the made-up Velvet), the app icon layers, device art bundled in the app, Stream Deck plugin SVG icons. No real config, devices or tokens. The Backup and Sync page was deliberately NOT used (it shows an account path and a host name).

## Audio direction
- Role: cinematic support. Music: bundled "Happy Beats / Business Moves vol 12" (110 BPM, quiet 8 s intro, steady build, the most trailer-shaped of the five). Volume automation: dip to near silence 8.3-8.73 and 43.0-43.65 so the two impacts land as drops; fade out 79-86.5.
- Music cue guidance: preset `happy-beats-business-moves-vol-12...music-cues.json`. Bars at multiples of 2.183 s. Strong cues used: 8.74 (title), 43.65 (drop), 61.1 (strong-cue run), 78.56 (final title); montage cuts every 1.09 s sit on the 2-beat strong-cue run 48-51 s and the beat grid.
- Audio-reactive: none (the dips and impacts carry it; no waveform graphics).
- SFX: impactBell_heavy_000 (title), impactPunch_heavy_000 (drop), impactBell_heavy_004 (final), soft impacts on section changes, bong_001. Restraint: no per-item SFX in the montage.
- No voiceover.

## Share copy (draft)
See share-copy.txt.
