# JSON themes

A theme changes how YABus looks. It is a small piece of JSON, a bit like CSS
with variables. Open **Settings › Appearance › Themes** to switch between the
skins, copy one as a start, or write your own with a live preview.

```json
{
  "name": "Night ride",
  "vars": { "neon": "#ff4fa3" },
  "colors": { "primary": "$neon", "background": "#140a26" },
  "header": { "background": ["#7a1fd1", "#d6247f"] },
  "radius": { "card": 20, "time": 12 },
  "home": { "layout": "list", "rows": "cards", "times": "filled" }
}
```

To share a theme, copy its JSON and send it. To use one, open the editor, tap
Paste and then Save.

## Rules

- Everything is optional. What a theme does not mention stays as it is.
- Colors are `#RGB`, `#RRGGBB`, `#RRGGBBAA`, `rgb()`, `rgba()` or `hsl()`.
- `vars` holds your own colors. Use them as `$name`.
- Any section can be repeated inside `light` or `dark`, and then counts for that
  mode only.
- Comments (`//` and `/* */`), a comma after the last item, curly quotes and
  code fences from chats are allowed.
- A mistake in one setting does not break the rest. The editor says what is
  wrong.
- Text that could not be read on its background is not used.

## Settings

| Section | Key | What it is |
| --- | --- | --- |
| | `name` | Text, or one for each language: `{ "zh": "夜市", "en": "Night Market" }` |
| | `author` | Text |
| `colors` | `primary` | Buttons, icons, what is selected |
| | `onPrimary` | Text on buttons |
| | `background` | The page |
| | `surface` | Menus, sheets and the bottom bar |
| | `card` | Cards |
| | `text`, `mutedText` | Text, and less important text |
| | `border` | Lines |
| | `error` | Error messages |
| `header` | `background` | Top of the front page: one color, or a list of up to 6 for a gradient |
| | `text` | Text on it |
| `times` | `arriving` | The bus comes within 1 minute |
| | `soon` | Within 3 minutes |
| | `normal` | Later |
| | `unknown` | No time |
| `radius` | `card`, `input`, `button`, `time` | Rounded corners, 0 to 40 |
| `borders` | `width` | Line thickness, 0 to 4 |
| `text` | `font` | `system`, `serif`, `mono` |
| | `weight` | `normal`, `bold` |
| | `size` | 0.8 to 1.4 |
| `home` | `layout` | `classic` (cards, the default) or `list` (a plain list with a tab for each group) |
| | `header` | List only: `color`, `plain` |
| | `rows` | List only: `flat`, `cards` |
| | `times` | List only: `ring`, `filled`, `plain` |
| | `bar` | `docked` (default for `classic`), `floating` (default for `list`) |

The skins in [`lib/core/theme_skins.dart`](../lib/core/theme_skins.dart) are
written in the same format.
