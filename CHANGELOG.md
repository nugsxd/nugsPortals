## 0.4.0

- **A new look.** The window has been redrawn from scratch, with a bar at the top for how
  many portals you've earned. The panel beside the Mythic+ page matches it, and is a little
  wider so long dungeon names fit.
- "Hide unearned" is now a "Show unearned" switch. Your setting carries over.

## 0.3.2

- **The right portal for "Operation" dungeons.** Operation: Floodgate could be matched
  with Mechagon's portal because both names start the same way.
- A portal the game won't give a cooldown for shows "?" instead of "Ready".
- Searching for a portal you haven't earned says it's hidden, rather than that nothing
  matches.
- Raid portals say how raid portals are earned, not how Mythic+ ones are.
- Switching the panel beside the Mythic+ page back on works right after closing it.
- Lighter: the lists aren't rebuilt every time you press an ability.

## 0.3.1

- **Updated for patch 12.1.7.** No behaviour changes — this marks the addon as current
  so the client stops reporting it out of date.

## 0.3.0

- **First version.** Every Mythic+ dungeon and raid teleport in one window, listed by
  the place it takes you to rather than by the portal's name — "Ara-Kara, City of
  Echoes" first, "Path of the Ruined City" underneath.
- **Three sections: This season, Dungeons, Raids**, each in its own colour. This season
  lists the current Mythic+ dungeons with their portals, wherever in the game those
  live; Dungeons and Raids are grouped by expansion, newest first. The header says which
  expansion and season it is.
- **This season's portals beside the Mythic+ page.** Open the Mythic+ Dungeons tab of the
  Group Finder and a small panel docks beside it listing this season's dungeons — click
  one to teleport there. It closes with the page, has its own close button for when you
  just want it gone this time, and can be switched off from the main window or with
  `/np attach`. It only reads Blizzard's window to line up with it and never changes it.
- **Everything folds.** Click a section or an expansion to fold it; the earned count
  stays visible when folded, and the window remembers what you folded. A search looks
  inside folded groups too.
- **Click a portal to teleport.** Ones you have not earned are listed greyed out, so you
  can see what exists; a button hides them.
- **Search** by dungeon, portal or expansion.
- Shows each portal's cooldown, counting down while the window is open.
- One row per destination: where the game lists an Alliance and a Horde spell for the
  same door, you see one row, the one you can cast.
- Read from the game rather than from a list: a new season or expansion appears with no
  update needed.
- `/np` (or `/nport`) to open it, a minimap button, and a keybinding.
