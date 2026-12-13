# Design Plan

## Archetype

Menu bar utility plus floating panels plus a Settings window. The app has no main window and no document model (`LSUIElement`); the user presses a global leader-key shortcut, types a short key sequence, and the matching action runs. Toolbar and sidebar rules therefore apply to the Settings window only.

Entry points, in order of importance:

1. Global leader-key shortcut (configurable, recorded in Settings).
2. Floating overlay panels: five themes (Mystery Box, Mini, Breadcrumbs, For The Horde, Cheater) and the cheatsheet panel.
3. Menu bar status item menu (Settings, Show Config in Finder, Reload Config, Quit).
4. Settings window (⌘,), opened from the app menu, status item, Dock menu, `leaderkey://settings`, Help menu, or automatically on first run when no shortcut is configured yet.
5. `leaderkey://` URL scheme (automation, off by default).

## Information Architecture

Settings window, two tabs:

- **General** — Config editor (outline of actions/groups), global shortcut recorder, Keyboard Shortcuts reference, theme, material, tint, launch at login.
- **Advanced** — Config directory, modifier-key behavior, cheatsheet behavior, activation behavior, screen selection, miscellaneous toggles, Reset.

Overlay level: root group, then nested groups as the user types group keys. The cheatsheet is a second level of the overlay, shown with `?` or after a delay, with its own fuzzy search (⌘F).

## Command Map

| Action | Where | Shortcut |
|---|---|---|
| Open overlay | Global shortcut (Settings) | configurable |
| Run action / enter group | Overlay | bound key(s) |
| Run whole group | Overlay | ⌃ or ⌥ + group key (Settings) |
| Sticky action (stay open) | Overlay | ⌥ or ⌃ + action key (Settings) |
| Show cheatsheet | Overlay | `?` |
| Search cheatsheet | Cheatsheet | ⌘F |
| Choose result | Cheatsheet search | ↑ / ↓ |
| Run selection | Cheatsheet search | Return |
| Clear search / close search | Cheatsheet search | Esc |
| Back to top level | Overlay | ⌫ |
| Close overlay | Overlay | Esc |
| Settings | App / status / Dock menus | ⌘, |
| Close Settings window | Window menu | ⌘W |
| Minimize / Zoom / Bring All to Front | Window menu | ⌘M / — / — |
| About | App / status menus | — |
| Keyboard Shortcuts reference | Help menu | opens Settings > General |
| Undo / Redo | Edit menu | ⌘Z / ⇧⌘Z |
| Cut / Copy / Paste / Select All | Edit menu | ⌘X / ⌘C / ⌘V / ⌘A |
| Quit | App / status / Dock menus | ⌘Q |
| Show Config in Finder | Status menu | — |
| Reload Config | Status menu, editor toolbar (Reload Config) | — |
| Duplicate / Delete rows | Row More menu, editor context menu | Delete key when a row is selected (context menu shows no shortcuts) |
| Add Action / Add Group | Editor toolbar, group context menu | — |
| Expand All / Collapse All / Sort | Editor toolbar | — |

Context menus hide items that do not apply: Add Action/Add Group/Expand/Collapse appear only on group rows, and context menus never show shortcuts.

## Empty States

- **Config editor (no actions yet):** "No Actions Yet" with an Add Action button over the empty outline.
- **Cheatsheet (empty config or empty group):** "No Actions" with guidance to add actions in Settings.
- **Cheatsheet search (no matches):** system search empty state naming the query (`ContentUnavailableView.search`).
- **Search results:** result count shown while searching.

## Feeling

Quick. One feeling: the overlay answers in the same frame the key lands in. Motion is short fades and a small shake on a missed key; both are removed under Reduce Motion. The playful themes (For The Horde artwork, pulsating refresh glyph) are decoration on the same quick core, never a separate mode.

## Documented Deviations

- **Settings window implementation.** Settings use the Settings package (`.toolbarItems` tab style, window title follows the selected tab) hosting native grouped `Form` panes, instead of a SwiftUI `Settings` scene. The app lifecycle is `AppDelegate`-based (`@NSApplicationMain`) with panels and a status item created at launch; a Settings scene would force a lifecycle migration for no user-visible gain. Panes use a fixed 760×640 frame: the config editor needs the width (type/value/label columns plus the key button and gutter), and a fixed height stops the window jumping between tabs. Scrolling inside the form is the system behavior.
- **No initial focus.** `noInitialFocus()` is not available in the SDK this app builds against, so Settings pins `initialFirstResponder` to the window's content view on open instead (no focus ring, no selected text, no blinking cursor).
- **For The Horde gold text.** The theme draws its own artwork and sets its glyph in a fixed gold (`Color(red: 1, green: 0.769, blue: 0)`) with a dark shadow for legibility. This is custom theme chrome over the theme's own image, so the semantic-color rule does not apply; the gold is the theme's identity, like a game logo.
- **Key-capture white on blue.** While listening for a new key, the key button shows white text on a fixed system blue bezel. The bezel is a system color, not the user's accent, so white-on-accent does not apply; the fixed pairing keeps contrast constant in light and dark mode.
- **Leader-key Return exception.** In the overlay, bound keys execute or navigate on press — that is the app's core model, so Return is not special there (and Return itself can be bound as an action key). Return keeps its default-action meaning in the cheatsheet search field, where it runs the selected result.
- **Bottom-anchored themes.** Mini and Breadcrumbs anchor to a screen corner by design (HUD-style). Critical feedback (the current key/path) is also available via VoiceOver labels on every theme.
- **First run.** When no leader shortcut is configured and no group shortcuts exist, Settings opens automatically once so the user can record a shortcut. No tour, no splash.
- **Expansion persistence.** Outline expansion restores by model `uiid` within a session and by index path across launches (uiids regenerate when the JSON config is decoded, since the file format is unchanged).

## Accessibility

- Reduce Motion: overlay fades become plain fades, the missed-key shake becomes a brief dim, the refresh pulsate stops, and For The Horde rotation/scale animation is instant.
- Every theme exposes an accessibility label naming the navigation path (or "Leader Key" at the top level); icon-only controls (More buttons, search, clear search, status item) carry labels and tooltips.
- Status is never color-only: validation errors pair red with an icon, a written count, and per-row tooltips; the selected search result pairs its tint with an underlined highlighted label.
- Clear Liquid Glass draws over a 35% black scrim so text stays legible over bright content.
