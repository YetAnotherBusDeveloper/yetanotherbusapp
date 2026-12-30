請依我另外描述的使用需求，產生一份原創 YABus UI Pack。只回傳一個符合下列契約的 JSON 物件。若我尚未描述需求，先詢問想在第一眼看到什麼、最常點的功能及偏好的字級與亮暗。不要要求真實位置、帳號、行程或收藏。

Design an original YABus UI Pack for my stated needs. If no brief follows, first ask what I want to see and do first and how I like to read. Return only one JSON object, not implementation code. Do not ask for location, account, journey history or saved stops. The app binds live data locally. Do not invent arrival times, imitate a real service or use protected artwork.

Contract (v1, UTF-8, maximum 16384 bytes):

- Start from the example below, but choose a new lowercase id and original design. `schema` is 1. `version` is a positive increasing integer up to 999999. `id` matches `^[a-z][a-z0-9.-]{0,47}$`. `author` is a literal name up to 40 characters. `name` (48), optional `description` (160), titles and labels can be plain strings or pairs `{"zh":"繁體中文","en":"English"}`. No markup, control characters, scripts, URLs, remote resources, private values or unlisted fields.
- `pages`: 1–5 entries with a stable unique `id` matching `^[a-z][a-z0-9-]{0,23}$`, a `title` up to 32 characters, optional `icon` (page/bus/rail/clock/walk/bike) and nonempty `blocks`. First page opens first. `navigation`: `tabs` or `stack`. With `stack`, provide a path from the first page to every other page using `page:ID` shortcuts. Back is provided by YABus. Optional `modes` must be a full permutation of `bus,metro,thsr,tra,youbike`.
- A page may specify integer `splitAfter` between 1 and its root block count minus 1. Wide displays can position the remaining blocks in a second column. Small displays keep document order.
- Optional `theme`: `seed` in #RRGGBB, `shape` square/soft/round, `spacing` compact/regular/airy, `motion` fade/none, `font` system/serif/mono, `scale` integer 100–130, `bold` boolean. Optional `light` and `dark` palettes take opaque hex values for `primary`, `background`, `card`, `text`, `border` and up to six `header` gradient colors in an array. Preserve high contrast. No custom warning colors.
- Maximum 16 blocks per `blocks` array, 48 total blocks, 48 total shortcut items. Any block can have `when` = `dark`, `wide`, `hasFavorites`, `flag.KEY` or `time:HH:mm-HH:mm`, optionally negated by `!`. Times are local 24-hour values, start inclusive, end exclusive; overnight ranges OK, same start and end not allowed. Limit 12 unique times per pack. Only use these six block types:
  1. `text` with either `text` (140) or `bind` = `clock`, `favorites.count`, `regions.count`. `style` = eyebrow/headline/title/body.
  2. `panel` with `tone` card/soft/ink and `blocks` (no nested panels or departures).
  3. `actions` with `layout` rows/grid/pills and `items` (1–8 distinct strings): search, favorites, nearby, map, metro, thsr, tra, youbike or `page:ID`. Never provide custom native action labels.
  4. `toggle` with globally unique `key` (same rules as page ids), `label` (64) and boolean `initial`. Use `when:"flag.KEY"` on other blocks.
  5. `departures` at most once per page, `layout` cards/board/lines, `limit` 1–8, `times` filled/ring/plain. Provide a useful alternative when there are no favorites.
  6. `divider`.
- Optional `surfaces.search`: `input` top/bottom, `layout` cards/lines, `badge` leading/trailing/above, `fields` a permutation of `["stop","route","details"]`. The native search and result actions cannot be replaced.
- Optional `surfaces.station`: `sides` tabs/overview, `layout` cards/board/lines, `times` filled/ring/plain. All directions and routes remain visible. Never put a limit on station rows.
- Optional `surfaces.transit`: `mobile` bar/express, `rail` start/end. Express keeps the first two `modes` as shortcuts and all five available through the third button.
- For a custom live UI, design the **inside** of a row. `surfaces.route` takes a required `item` tree and optional `header` tree, `directions` top/bottom/picker, `map` start/end on wide screens, `gap` 0–20 and `dock` (1–3 different route tools). `surfaces.arrival.item` is shared by favorite boarding stops and station results; include a departures block or a station surface. No arbitrary routes, loops or sorting; the app supplies one item at a time.
- Transit trees use a separate vocabulary. Each node has `type`. Optional root `components` is a list of 1–12 entries `{"id":"part-id","body":NODE}`. Insert using `{"type":"use","id":"part-id"}`. Use every component, never create a cycle. Each header/item allows up to 36 nodes including every expanded use and alternative, depth 8 and 8 buttons. Raw JSON nesting limit: 12. A reused fragment must be valid in **each** context.
  - `row`, `column`, `wrap` take `children` (1–8 nodes); optional `align` start/center/end, `tone` plain/card/tint/ink/outline, `gap` and `inset` 0–20, `radius` 0–32. Only `row` may have `fold` 0–900 (stack below this width). Any node may specify `weight` 1–6 for horizontal space.
  - `field` takes `bind` route/direction (any), stop (items), number (route item), stops (route header or item), optional `style` caption/body/title/headline, `ink` normal/muted/accent, `size` 12–34, `bold` boolean and `align` start/center/end. `eta` (items) takes optional `times` filled/ring/plain and `size` 48–76. `vehicles` (route item) preserves native vehicle controls. `fleet` (header) jumps to reported vehicle stops. `icon` takes `name` bus/stop/clock/arrow/transfer/flag/walk/rail and optional `ink` and `size` 16–40. `rule` is a divider. No literal text, numbers passed as ETAs, or private fields in these trees.
  - `button` takes `action` and optional `look` icon/label/filled. `expand` is local; `open` opens the current item's native actions or destination. Route tools: map/info/saveRoute/trip/nextDirection/jumpDestination. Extra route item actions: favorite/schedule/remind. The app supplies localized labels, icons and targets.
  - Transit `when` accepts dark/wide/expanded. Route adds loading/hasVehicles/hasDestination/tripEnabled/paused; route item adds first/last/odd/boarding/destination/hasAlert. Prefix `!` to negate. Optional `surfaces.route.layers` declares 1–3 local display switches, each `{"key":"compact","label":"Compact","initial":false}`. Use `layer.compact` on the route only. Keys use page id rules, labels must be distinct, at most 24 characters.
  - Every item must have exactly one `field` bound to stop and one `eta`; arrival also needs exactly one route and direction. Do not put `when` on these fields, `vehicles` or their parents. To change their arrangement use `{"type":"choose","test":"destination","children":[YES,NO]}`. Both branches must keep the same required fields and vehicle controls. `test` uses the same vocabulary as `when`.
  - `tap` on `route` or `arrival` defaults to `open`. For `tap:"expand"` include an always-visible `open` button and a branch using `expanded`. Otherwise `expanded` requires an unconditional `expand` button. Never use expand without expanded content.
- Never hide all the useful actions behind a condition. Check page and flag references, narrow screens and both light and dark modes before responding. Do not include a `$schema` field or wrap the response in prose.

```json
{
  "schema": 1,
  "id": "rider.quick",
  "version": 1,
  "name": {"zh": "出門看板", "en": "Out the door"},
  "author": "Local",
  "theme": {"seed": "#066D65", "spacing": "compact"},
  "navigation": "stack",
  "components": [
    {"id":"time","body":{"type":"eta","times":"ring","size":54}}
  ],
  "surfaces": {
    "route": {
      "directions":"bottom",
      "dock":["map","trip"],
      "header":{"type":"fleet"},
      "item":{"type":"row","align":"center","children":[
        {"type":"field","bind":"stop","style":"title"},
        {"type":"vehicles"},
        {"type":"use","id":"time"}
      ]}
    },
    "arrival":{"item":{"type":"row","align":"center","children":[
      {"type":"use","id":"time"},
      {"type":"column","children":[
        {"type":"field","bind":"route","style":"title"},
        {"type":"field","bind":"stop"},
        {"type":"field","bind":"direction","style":"caption"}
      ]}
    ]}}
  },
  "pages": [
    {
      "id": "now",
      "title": {"zh": "現在", "en": "Now"},
      "blocks": [
        {"type": "text", "bind": "clock", "style": "headline"},
        {"type": "actions", "layout": "grid", "items": ["search", "page:change"]},
        {"type": "departures", "layout": "board", "limit": 3, "when": "hasFavorites"},
        {"type": "actions", "items": ["nearby"], "when": "!hasFavorites"}
      ]
    },
    {
      "id": "change",
      "title": {"zh": "轉乘", "en": "Connections"},
      "icon": "rail",
      "blocks": [
        {"type": "actions", "items": ["metro", "tra", "thsr", "youbike"]}
      ]
    }
  ]
}
```
