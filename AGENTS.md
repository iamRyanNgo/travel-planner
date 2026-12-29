# WhereToNext — orientation for an AI agent

Read this before touching the code. It explains what this project is, the
handful of rules that are easy to violate by accident, and the workflow that
gets a change in front of the user.

*(Claude Code users: this is the project's agent brief — same content you'd
expect in CLAUDE.md.)*

---

## 1. What this is

**WhereToNext** is a collaborative travel planner. A user creates a trip, then
fills in an itinerary, flights/trains, accommodations, a map, packing lists, a
budget with expense splitting, traveler documents and a journal. Trips can be
shared with other people (editor/viewer) with live sync, or published as a
read-only public link.

It was built for a specific group of people planning real trips (a wedding in
Jeju, a bachelor party in Chicago, a wedding in Mallorca). It is in **real use**
by non-technical people — treat production breakage as a genuine problem, not a
hypothetical one.

### The stack, in one breath

- **Frontend:** one file, `index.html`, which holds
  *all* of the HTML, CSS and JavaScript. Vanilla JS. **No framework, no build step, no bundler, no
  npm install.** You edit the file, commit it, and it's live.
- **Backend:** Supabase — Postgres with Row Level Security, Google OAuth (plus
  a username/password path), Storage, and Realtime.
- **Hosting:** Vercel, deploying from the `main` branch. `vercel.json` holds
  headers, CSP and rewrites.
  `.vercelignore` keeps `supabase/` and the `.md` files off the public site: the seed
  scripts name real trips and were readable by anyone until December 2026.
- **Offline:** `sw.js` service worker + a `localStorage` data cache + an outbox
  of pending writes.
- **Vendored:** `supabase.js` (the client), `vendor/leaflet/` (maps, lazy
  loaded only when the Map tab opens) and `vendor/fonts/` (Inter, Cormorant Garamond, and
  the logo's letters cut from Fraunces). All self-hosted on purpose — do not
  swap them for CDN or Google Fonts links, the CSP forbids it.

### One app, and one leftover page

- **`index.html`** at `/` is the app ("V4" in older notes). Every change goes here. `/v4`
  opens it too, for old installs.
- **`v1.html`** is what's left of the classic site. Nobody is sent to it as an app any more: it
  only draws `/guide` (the handbook, which still describes the earlier screens) and the
  public share page. Anything else that reaches it goes to `/`. Most of its code is unused;
  don't build on it, and don't carry fixes over to it unless they affect those two pages.
- V1, V2 and V3 were taken down in December 2026, by request: "base and new version only 4".
  Their addresses redirect to `/` in `vercel.json` and keep an open trip (`#/t/<trip>`).
  `adopt()` sends changes that were made offline in one of them and clears the rest.
- `/admin` redirects to `/?requests=1`, which opens the list of people waiting for access.

Only the classic site had importing places, the saved-travelers list and data export. They are
in git history if the user wants them in V4.

**Links given to other people always use the main address**: `/?invite=<token>` opens the
app, and `/?share=<token>` is sent on to `/v1` by `vercel.json` (and by the page itself, as a
fallback).

### Inside Mainframe

Mainframe (dashboard.cynax.dev, the `life-dashboard` repo) shows this site live in its Trips
panel. The code is under "INSIDE MAINFRAME" and in everything that checks `IN_HUB`.

- `HUB` is the only address that may frame this site: `frame-ancestors` in `vercel.json`.
  Don't add `X-Frame-Options` back, it would blank the panel.
- The two pages talk with `tell()` and a message listener that checks both the origin and the
  sender. This site sends its address, title, theme, trip names and dates, and `plans`:
  flights, stays and plans with a day, for Mainframe's calendar and from there Google's.
  **What, when and where only** (for a flight also its number, terminal and seat), never a price,
  a confirmation number, a note or a traveler. Ideas aren't sent.
- `readPlans()` reads every trip (only the open one is loaded otherwise) and `tellPlans()` sends the
  list when it changed. `sure` is false until all of it is what the server has; Mainframe then
  leaves Google alone. Each time goes with the time zone of its place (`zoneFor()`), or without
  one when that isn't certain. Airport codes are only looked up in the `AIR` list. Add missing ones there.
- Google refuses to open in a frame, so Mainframe opens it in the whole window and `TO_HUB`
  brings the person back. `confirm()`, `alert()` and notifications don't work in a frame.
- Signing out means this device only (`scope:'local'`; Supabase's default is every device).
  Mainframe's "Sign out everywhere" sends `{hub:'out',all:true}`, which signs out of all of them here too.
- Both sites share one design. Change a color, a button or the phone's bar in one, and
  change it in the other.

### How it works, and what the user asked for

- Clicks go through `data-act="name"` to the `ACT` table, forms through `data-submit` to
  `SUBMIT`, other inputs to `CHANGE`. No inline `onclick`.
- Routes are `#/t/<trip>/<section>/<day>`. Sheets push a history entry, so Back closes
  them; use `closeSheet()`.
- Rows listed in `ROWS` slide when dragged with a mouse. Add any new one that scrolls
  sideways; `data-drag` items inside still win.
- Schema flags live in `S` (see `FEATURES`), a trip's data in `TD[id]`, screens in `V`, and
  anything slow that fills in after a render in `AFTER`.
- **The app never waits for the network**, by request ("quick, seamless"). See "Offline and speed" below
  before touching start-up, loading or saving.
- Everything has a **status**, worked out by `statusOf()` and never stored: no day = Idea, a day
  but not `confirmed` = To confirm, `confirmed` = Confirmed. Flights and stays are never
  ideas. Moving something to Ideas clears its `date`.
- `items(t,d)` is the one list behind Overview, Plan and Ideas. Views are `overview`,
  `plan`, `ideas`, `budget` (tabs) and the ones in `REST` (under More).
- Charcoal by default; "light" is a **light gray, never white** (the user finds white
  too bright). `wtn4-*` localStorage keys are its own, including `wtn4-theme`.
- No covers, scenes or cover picker, by request. Trip settings still carry
  `banner_url` and `gradient_idx` through a save; the public share page uses them.
- One name per state on every screen: **Confirmed, To confirm, Idea**. The code still
  says `tentative`. A button that books something says Confirm, and so does its toast.
- `tripLine()` opens Overview: a stop per day, solid where the night is confirmed,
  hollow where it isn't, a gap where there's no bed. `nights()` works out the stretches
  (an overnight flight counts as covered) and `towns()` names them.
- **Until the trip starts, Overview lists what's missing under "Before you go"** (`ready()`): beds,
  bookings, money, documents, packing. A row opens on what's left and the button that settles it,
  and turns into a plain link once nothing is. It took the place of Still to confirm, Money and
  Packing there; those come back with the day view. `UI.rd` remembers which rows are open.
  - **Paid** is `paid_by` for anything booked and `actual` for an expense (`paidFor()`), not a
    column of its own. Someone travelling alone gets one switch, "Already paid". Booked and
    paid are two different things: something can be confirmed and still to pay.
  - Passports only count when the trip leaves the country the device is set to (`abroad()`), or
    when someone has already saved one. They're never kept on the device, so before the server
    has answered the row says nothing rather than "missing".
  - `due_on` and `todo_by` (v20) say by when and whose job it is. In the last week that person is
    reminded, or everyone when it's nobody's. They stop showing once the thing is settled.
- **While a trip is under way, Overview opens on the day**, by request with this
  version's trip line on top and v2's simple list below. `dayView()` draws the line, the
  date, the timeline, a line to type into and where you're sleeping. The line picks the
  day there (`tripLine(t,d,day)`), takes plans dropped on a day, and is shown once only.
  The rest of Overview follows underneath. Before and after the
  trip it opens on the trip's name as usual. `onDay()` says which day is showing; another
  day is `#/t/<trip>/overview/<day>`. `sosFor()` picks the emergency numbers for the
  country that day is in. A free cancellation, or a due date, that's today or tomorrow is always in the
  reminders at the top; later ones wait in the list.
- Plan opens as a calendar unless the person last picked List (`planAs()`, saved in
  `wtn4-plan`); "to confirm only" always shows a list (`asCal()`). `board()` is the
  calendar: Ideas pinned on the left, plans dragged between days, accommodations as
  bands across the top from check-in to check-out. The user asked for this one by name;
  keep it.
- **Where you are is set under each date**, by request ("allow a spot to set where you are per day"):
  `whereIs()` draws the place there, in the calendar, the list and Overview's day, and for editors it's a
  real `<select>` lying over the words. "Set days", in the row of places, opens
  `whereSheet()` with every day in one list. You pick a place on the day you get there and the days after
  it follow (`wSet()`), up to a day that's already somewhere else or has a bed elsewhere.
  - `placeOf()` is the one answer to "where is this day": what someone picked (`setAt()`, saved in
    `wtn_trips.day_places`), else `placeAuto()`, worked out from that night's bed or the day's plans.
    Only picked days are saved, so the others keep up when a booking moves.
- **Picking a place shows only that place**, by request ("I hit da nang, I want only da nang to show"):
  `planDays()` leaves the other days out of the calendar, the list, the row of days and the "No bed yet"
  bars, and `inPlace()` says which plans, beds and ideas belong. Hiding the cards but keeping the empty days
  is what was wrong before. A second tap, "All" or a faded day in the small calendar goes back.
- **The places are a row under the title in Plan and Ideas, on every size of screen**, by request ("i want
  the places we're going to on the bottom of PLAN"). They were in the panel on the left for a day; don't put
  them back. `filterBar()` draws them: names only on computers, with their dates on phones.
- Weather fills any element with `data-wx="<date>"` (`data-short` for the calendar's narrow
  headings). Forecasts only reach 16 days ahead, so later trips show none yet.
- **Computers have two menus, by request.** `#bar` is the slim one with every section; `#side`
  is the panel beside it, whose content follows the section you're in (`panel()`): the
  small calendar in Plan, amounts in Budget, the list's groups in Packing. The panel holds the
  page's own filters, apart from the places, so `duo()` leaves those and the row of days out of the page there;
  phones, tablets and Mainframe still get them. The sizes are Mainframe's: change both.
  `dayBar()` is whichever of the two calendars is showing, for `spy()` and dragging.
- **The panel has no list of trips**, by request. The round arrow beside the logo opens the same dropdown
  phones have. Under it the panel names the trip you're in, except on Overview, where that's the headline.
- **Inside Mainframe there is no `#bar`**, because Mainframe's own slim menu is in that spot.
  The panel lists the sections instead.
- Phones and tablets have **no row of trips**, by request. `tripBtn()` is the trip's name
  with a round arrow after it; it opens a dropdown of trips (`ACT.trips`), which is the
  ordinary sheet with a `drop` class, so Back, Escape and tapping away all close it.
  `render()` puts it above every page, except where the name is already the headline.
- On phones the tabs are a **floating island**, by request: `#dock`, a rounded bar set in
  from the edges with the page running underneath. `--dock` is the room it takes, so
  anything that scrolls to the bottom needs that much padding. It steps aside while a plan
  is being dragged. The + sits in its middle and Ideas is a third segment in Plan; there
  is no separate floating +, because that covered prices.
- **Print itinerary** (`paper()`, `ACT.print`) fills `#paper`, which only shows on paper. It leaves
  out passports and everything else in `wtn_travelers`; keep it that way. Ctrl+P prints it too.
  `printFile()` saves the same page as a file, for phones that won't print from an installed app.
  Anything fixed to the screen has to be hidden in `@media print`, or it covers a strip of every page.
- **Download your trips** (`ACT.getAll`, `takeAll()`) puts every trip the person can see in one zip, spreadsheets and files.
  It's built in memory from fresh answers because it has passport numbers in it. A new column people fill in goes in `takeTrip()`.
- **Backups** of this database are made every night by Mainframe: `BACKUPS.md` in the `life-dashboard` repo. The function
  that seals them (`backup`) is deployed in this Supabase project too, and `migration_v22.sql` is its half here.
- **Finding places** is `findSpot()`, by name first and address second, only near the town the plan
  belongs to and only in the trip's countries. It accepts an answer when the words match
  (`sameName()`, `byAddr()`), so "no pin" is a normal result and better than a wrong one. A street
  or a neighborhood is `rough`: a hollow pin, listed under the map. A city alone is never a pin.
  "Set spot" (`SETPIN`) saves `lat`/`lng` for everyone on the trip, and saved spots are never looked up.
  Answers are kept under `spot1|` in `geoCache`; change that prefix if the matching changes, or
  devices keep the old answers. Photon's public server is for occasional use: search when someone
  presses Find, never as they type.
- **The map never waits for a lookup.** Saved and remembered spots are drawn at once and the rest join
  as they're found; the first version waited for all of them, which looked like a map that didn't
  load. `askMap()` gives a service five seconds and leaves it alone for a minute after three failures.
  Don't trust `navigator.onLine` for this. `MAP.held` means someone moved the map: don't move it back.
- **Every place keeps its own pin; never group them**, by request ("so you can see where things are").
  On trips with several cities, `cities()` puts a button per city over the map (`#mapGo`) that goes
  there. Pressing Everything, or a day, brings the whole view back.
- `whoPaid()` in Budget says where you stand in a sentence, then draws it: solid is a
  person's own share, lighter is paid for others, hollow is still owed.
- **Sizes are in rem, and 1rem grows with the monitor**: 16px on phones and laptops, 18 to
  24px on bigger screens (see "Bigger monitors" at the end of the styles). Write new sizes
  in rem, in inline styles too; px is only for hairlines and for positions measured in JS.
  From 1800px every page shares one width, so nothing jumps between tabs; the calendar and
  the map take all the room. `.halves` puts sections side by side there and does nothing
  on smaller screens. The sidebar tightens in a short window so no section is hidden.
- **`.sh-b`, the part of a sheet that scrolls, must never be `flex:1`.** Safari makes that 0 high inside
  a box sized by its content, so on an iPad every form was a title, a slit and a Save button.
  The keyboard doesn't make the page shorter either: `lookRoom()` measures it and the sheet stays
  above it. Inside Mainframe the frame can't see the keyboard, so Mainframe sends `{hub:'room'}`.
- `--accent` is for words and thin marks, `--btn` for filled gold. In light gray they
  are different golds, because the bright one can't be read as text.

### The other docs

| File | What it's for |
|---|---|
| `DESIGN.md` | The visual design system — color tokens, typography, the "liquid glass" treatment, component specs. Read before any visual change. |
| `MOBILE.md` | The mobile/PWA system — safe areas, bottom nav, gestures, service worker. Written to be portable to other projects. |
| `supabase/wheretonext.sql` | The base schema: tables, RLS policies, triggers. |
| `supabase/migration_v*.sql` | Incremental schema changes, v2 → v23 (v21 scrambles passport numbers, v22 is for backups, v23 is where you are each day). v18 is the security one: run it again after re-running any older file, and v23 after v18 (both hold the function that copies a trip). v19 locks the empty tables an old copy of Mainframe left in this project (`profiles`, `spaces`, `tasks` and so on, without `wtn_`); nothing here uses them. |
| `supabase/seed_*.sql` | One-off data scripts the user runs by hand. |

---

## 2. The rules that matter most

These are the ones an agent gets wrong without realising.

### 2.1 You cannot write to the database. Ship SQL instead.

RLS blocks direct writes from this environment, and there is no service key
here. **Never try to insert/update the user's data yourself.** When the task is
"add these trips / fix this data", the deliverable is a **SQL script in
`supabase/`** that the user runs in the Supabase SQL Editor. Established
conventions for those scripts:

- Wrap logic in `do $$ ... end $$;` so it runs as one transaction and a failure
  rolls everything back cleanly.
- Be **idempotent where you can**, and say in a header comment whether
  re-running is safe (seeds usually create duplicates — say so).
- **Guard every optional column** you touch with
  `alter table X add column if not exists ...`, mirroring the migration that
  introduced it. Not every migration has been applied to the live database —
  this has bitten us before (`lat`/`lng` from v10 were missing).
- **Never put a secret in a committed script.** Passwords and keys are set in
  the Supabase dashboard; committed SQL may only reference the account (e.g. by
  email). Git history is forever.
- Prefer **additive** scripts. If a script deletes rows, say so loudly in both
  the header comment and your message to the user.

### 2.2 Never break the single-file architecture

No build tooling, no module splitting, no framework, no new runtime
dependencies. Everything stays inline in the one page. This is a deliberate choice:
the user can read and host the whole app as one file. If a change seems to need
a bundler, it is the wrong change.

### 2.3 Schema feature flags — the app must run against an older database

Optional columns/tables are detected at boot and gated behind flags, so the app
degrades gracefully when a migration hasn't been run:

| Flag | Detects | Feature |
|---|---|---|
| `SCHEMA_V2` | `wtn_budget_items.paid_by` | expense splitting, documents |
| `SCHEMA_V3` | `wtn_flights.paid_by` | splits on flights/stays/events |
| `SCHEMA_V4` | `wtn_flights.mode` | train/bus/ferry/car transport modes |
| `SCHEMA_V5` | `wtn_events.transport` | per-event transport |
| `SCHEMA_V6` | `wtn_trips.destinations` | multi-destination + region filtering |
| `SCHEMA_V7` | `wtn_journal` | journal, saved travelers, realtime |
| `SCHEMA_V8` | `wtn_comments` | comments + votes |
| `SCHEMA_V9` | `wtn_travelers.known_traveler_number` | traveler docs |
| `SCHEMA_V10` | `wtn_events.lat` | exact coordinates / Google Maps import |
| `SCHEMA_V13` | `wtn_trips.share_token` | public read-only share links |
| `SCHEMA_V14` | `wtn_trips.emergency_contacts` | custom emergency contacts |
| `SCHEMA_V15` | `wtn_stays.cancel_by` | cancellation windows, travel insurance |
| `S.todo` | `wtn_budget_items.due_on` | due dates and who's on it (v20) |
| `S.lock` | `wtn_travelers.wtn_open_numbers` | scrambled passport numbers (v21) |
| `S.where` | `wtn_trips.day_places` | saying where you are each day (v23) |

**If you add a column, add a flag**, detect it in the boot `Promise.all`, and
gate both the UI and the save path on it. Never assume a column exists.

A yes is remembered on the device (`wtn-schema`, or `wtnN-features` in the others) and
only the no's are asked again at start-up, because migrations only ever add. If one ever
has to drop a column, those keys must be renamed.

### 2.4 Security is enforced in the database, not the client

Hidden buttons and the `/admin` route are **conveniences**. The real boundaries are
the RLS policies. A past audit found and fixed genuinely serious holes here, so:

- Don't "fix" a permission problem by hiding a button — fix the policy.
- **Escape everything** that reaches `innerHTML`. `esc()` is the helper. Two
  stored-XSS bugs have already been found in this codebase (an unescaped emoji
  field, and a URL interpolated into a `style` attribute — see
  `safeBannerUrl()`, which percent-encodes characters that could break out).
  User-controlled data in an **attribute** context needs more than `esc()`.
  A third was the trip's **currency symbol**, which
  looks like a constant but is stored text. `money()` and `curSym()` strip it. Treat
  every column as hostile, short ones included, and never put one in an `onclick`.
- **A new `wtn_` function is callable by anyone, signed in or not, until you revoke it**
  (v18 did this for all of them; only `wtn_get_shared_trip` is meant for visitors). A
  `security definer` one skips every policy, so it must check `wtn_is_approved()` and
  the caller's role itself. Write policies `to authenticated`.
- A person's own profile row is **read-only** to them: `approved` lives on it.
- `wtn_get_shared_trip` lists its fields one by one. If the public page needs another,
  add it there on purpose; never go back to sending whole rows.
- **Passport, known traveler and redress numbers are scrambled in the table** (v21), so a stolen copy
  of the database doesn't show them. A trigger does it on the way in; `wtn_open_numbers` gives them
  back, to the trip's owner only. `LOAD.travelers` asks for it and `pull()` puts them in place, so
  the rest of the app never notices. The key is in Supabase's Vault: never select it, never print it.
- **Check Supabase errors.** `await DB.from(...).update(...)` returns
  `{error}`; ignoring it and toasting success caused silent data loss. Always
  destructure and handle it.

### 2.5 Verify by actually running it

There is no test suite. Two checks are cheap and expected before you commit:

```bash
# 1. every inline <script> parses
node -e '
const fs=require("fs");const html=fs.readFileSync("index.html","utf8"); // and v1.html if you touched it
const re=/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/g;let m,i=0,bad=0;
while((m=re.exec(html))){i++;try{new Function(m[1]);}catch(e){bad++;console.log("Block #"+i+":",e.message);}
  const seen=new Set;for(const x of m[1].matchAll(/^(?:async )?function ([\w$]+)/gm)){if(seen.has(x[1])){bad++;console.log("Two functions called",x[1]);}seen.add(x[1]);}}
console.log("blocks:",i,"errors:",bad);'
```

The second half matters: everything shares one scope, and of two functions with the same name
the last one silently wins. A second `planList()` once turned the whole Plan list into
"[object Promise]" with no error anywhere (caught before it went out).

```bash
# 2. boot it for real — Chromium + Playwright are preinstalled
python3 -m http.server 8777 &   # then drive http://127.0.0.1:8777/index.html
```

Playwright can render the signed-out screen directly. To exercise the
**signed-in** paths without a network, assign the app's state in page context
and call the renderers. Note the app uses top-level `let` bindings, so
`window.TRIPS = ...` does **not** work — assign `TRIPS = ...` (no `window.`)
inside `page.evaluate`, then call `go('#/t/<trip>/<section>')` for each section. This has
caught real regressions.

Chrome isn't enough: iPads and iPhones run Safari. Its engine is in Ubuntu's
`webkit2gtk-driver` package (`WebKitWebDriver`, with `MiniBrowser`), good for checking layout.

---

## 3. How the code is laid out

`index.html` is one file but it is sectioned with banner comments. Search for these to
navigate (line numbers drift — search, don't trust them):

```
CONFIG · STATE · HELPERS · PLACES, RATES, EMERGENCY DATA · OFFLINE · LOADING · SAVING
ROUTES · SHELL · WHAT'S ON THE TRIP · OVERVIEW · DRAGGING · BOOKINGS · BUDGET · MAP
SHEETS · ADDING AND EDITING · TAPS · SIGN-IN AND START-UP · INSIDE MAINFRAME
```

### Core state (top-level `let`)

- `ME` — the signed-in profile; `TRIPS` — the user's trips; `TD[tripId]` — one trip's loaded
  detail (`events`, `flights`, `stays`, `packItems`, `budgetItems`, `members`, `travelers`,
  `journal`, `docs`, `comments`, `votes`).
- `R` — `{view, trip}`, where in the app you are; `UI` — filters and folds, per trip.
- `READY` — signed in and showing something, perhaps still the copy saved on the device.

### Rendering model

Full re-render into `innerHTML`, not a virtual DOM. `render()` calls the screen in `V` for the
route. Slow extras (weather, hospitals, durations) are fired *after* the synchronous render
and fill in placeholder elements — always find the element again after an `await`, because the
person may have moved on. `softRender()` skips when someone is typing or dragging.

### Offline and speed

Before December 2026 a flight mode phone took 25 seconds to open, or landed on the sign-in page, and a
save took as long as two requests. Now nothing on screen waits for an answer:

- **Start-up:** `boot()` draws from the device (`fromDevice()`) before Supabase has even looked at the
  session, then `start()` catches up. A session that can't be renewed is *no signal*, not signed out:
  only `SIGNED_OUT`, or no token at all, shows the sign-in page.
- **The page itself** comes from `sw.js`, always from the device first. It looks for a newer one meanwhile
  and tells the page its `BUILD` (a hash in `<meta name="build">`; `build` must change whenever the page
  does, or nobody gets it). `swap()` reloads quietly if nobody has touched anything, else the next time
  they come back. Bump `CACHE` in `sw.js` when `PARTS` changes. Any new file the app needs offline goes in `PARTS`.
- **`net()`** is the one road to Supabase. It gives up after 12 seconds, sets `SIGNAL`, and refuses to ask
  without a session: supabase-js falls back to the public key then, the policies answer "nothing", and that
  would replace a good copy with an empty trip. `SIGNAL` is the truth; `navigator.onLine` only knows about the Wi-Fi.
- **Saving:** `DB.from(t).insert/update/upsert/delete` on `wtn_trips` and the tables in `LOCAL` goes to a queue on
  the device, onto the screen (`applyLocal()`), and only then to the server, in order. So don't `await` one to
  show it. If the server refuses, the change is taken back. Ids are made here, so a retry whose first
  answer was lost is recognized (23505) and never doubled.
- **Tables not in `LOCAL` go straight to the server and must be awaited**: `wtn_travelers`, because the queue is
  kept on the device and passports never are, and `wtn_trip_members`, because "Removed" has to be true.
- **Loading:** whatever `pull()` or `loadTrips()` brings, `ontop()` puts changes still on their way back on top.
  A trip that has never arrived has `away` and shows "Not on this device yet", never an empty trip.
- `keepAll()` keeps every trip on the device, soonest first, at most every ten minutes. `prune()` drops the
  copies of trips the person is no longer on. `wipe()` clears all of it at sign-out, map tiles too.
- Map tiles are kept once looked at (`wtn-tiles`), never fetched ahead: that's OpenStreetMap's rule.
- Files in Documents still need a connection.

### Saving

After a write to one of the tables that isn't in `LOCAL`, refetch only what changed with
`pull(tripId, ['members'])` and `render()`. Don't reload the whole trip.

A Supabase query is only sent once it is awaited or given a `.then()`. A bare
`DB.from(...).update(...)` line does nothing and says nothing.

### Tables and RPCs

Tables: `wtn_profiles`, `wtn_access_requests`, `wtn_trips`, `wtn_trip_members`,
`wtn_events`, `wtn_flights`, `wtn_stays`, `wtn_pack_items`, `wtn_budget_items`,
`wtn_travelers`, `wtn_saved_travelers`, `wtn_trip_docs`, `wtn_journal`,
`wtn_comments`, `wtn_votes`.

RPCs: `wtn_clone_trip`, `wtn_join_by_invite`, `wtn_set_share`,
`wtn_get_shared_trip`, `wtn_find_user_by_email`.

### Access model

Invite-only. New users land on a **Request Access** screen; an admin approves
them (`wtn_profiles.approved`). Per trip, a user is **owner**, **editor** or
**viewer** — `canEdit(t)` gates every edit affordance. Traveler/passport data
is **owner-only**, by policy as well as UI.

### External APIs (all keyless, all in the CSP)

Open-Meteo (weather + geocoding + timezone offsets), Photon and Nominatim
(geocoding, amenity lookups — Nominatim is throttled to 1 req/sec via a shared
`GEO_LAST` gate), Frankfurter/open.er-api (currency), Unsplash (banner search).
**Adding any new host requires editing `connect-src` in `vercel.json`,** or the
browser will block it.

---

## 4. Workflow

The user works from a deployed site, so "done" means **deployed**, not
committed. The established sequence:

```bash
# work on the feature branch
git add -A && git commit -q -m "…"
git push -u origin claude/login-issue-a0z2ay
# then fast-forward main, which is what Vercel deploys
git checkout main -q && git merge --ff-only claude/login-issue-a0z2ay -q
git push origin main
git checkout claude/login-issue-a0z2ay -q
```

Conventions that have held throughout:

- **Deploy every change** unless told otherwise; the user tests on the live site.
- **Don't open pull requests** unless asked.
- After deploying, a device opens on the version it has and swaps to the new one by itself a moment
  later. If the user doesn't see a change, ask them to close the app and open it again.
- When a change needs a migration, **say so prominently** and name the file.
  Migrations are run by the user, by hand, and are easy to forget.
- Comments in this codebase explain *why*, not *what*. Match that. Several
  non-obvious decisions (the geocoder's exact-match ordering, the realtime echo
  guard, the mousedown-origin modal check) are documented in-line — read the
  nearby comment before "simplifying" something that looks odd.

---

## 5. Known rough edges

Honest state of things, so you don't rediscover them the hard way:

- **CSP still allows `'unsafe-inline'`** for scripts, because the app is built
  from inline handlers. It's a known gap; tightening it means externalising all
  the JS, which conflicts with §2.2. Don't half-do it.
- **Reminders use device-local time**, not airport-local, so a check-in window
  can be off by the timezone offset for a traveler in another zone. The correct
  machinery (`tzOffsetFor`) exists and is used for flight durations.
- **No push notifications while the app is closed.** Alerts fire when the app is
  opened. Real push needs a server (Supabase Edge Functions) to send them.
- **The free-tier Supabase project auto-pauses** after about a week of
  inactivity. Symptom: the page shell loads but hangs forever. It is not a code
  bug — the fix is Resume in the Supabase dashboard.
- **`geoCache` in `localStorage` grows unbounded** and is re-parsed on every
  read. Fine for now, worth an in-memory layer plus a cap if it misbehaves.
- Some migrations were **not applied in order** on the live database. Assume
  nothing; guard columns (§2.1).

---

## 6. Working with this user

- They are **non-technical**. Explain in plain language, lead with the outcome,
  and keep implementation detail short unless asked.
- They iterate fast and in small steps, often from screenshots. Expect "make it
  nicer" — consult `DESIGN.md` rather than inventing a new direction.
- They will say when something looks wrong on the live site. **Believe the
  report and go reproduce it**; don't argue from the code. Several real bugs in
  this project were found exactly that way (a stray UI element, a popover
  painting behind a card, a geocoder landing in the wrong country).
- When something can't be done from here (database writes, dashboard settings),
  **say so plainly and hand over the exact steps or link** — don't pretend it's
  done.
