# Running several CotN instances: one Steam account or several

For the maintainer deciding whether the parallel CotN instances of project
`cotn_parallel_games` share one Steam account or each get their own account
and copy. What Valve's and Brace Yourself Games' own terms and support pages
say, read on 2026-12-26. No game or Steam client was run for this note.

## What the sources say

* Valve's support FAQ says one account cannot be in use by two sessions at
  once: the first login is eventually kicked with "Invalid Steam UserID
  Ticket". A game is "licensed for the sole use of the account holder".
* No Valve source says whether one logged-in Steam client may run two copies
  of the same game process. Steam does have an "app already running" error,
  and Valve's FAQ says the error can come from a copy running under another
  OS user.
* The Steam Subscriber Agreement (SSA) sets no limit on how many accounts a
  person may hold. Valve's FAQ says you can use several accounts on one
  computer, but "only one account at a time". Valve tells dedicated-server
  operators to create a separate account.
* The SSA forbids emulating Valve's protocols, tampering with how Steam runs,
  and automating account creation. It also forbids "Automation" that
  interacts with Steam content, a clause that touches the live tests on
  either option.
* CotN is not VAC-enabled. VAC bans are not a risk on either option. Account
  restriction or termination under the SSA is.
* A Steam Family does not let two members play one copy at the same time.
  Every instance running at once needs its own copy.

## Sources

| Short name | Owner | URL | Updated |
|---|---|---|---|
| SSA | Valve | <https://store.steampowered.com/subscriber_agreement/> | 2026-09-10 |
| Account Use | Valve | <https://help.steampowered.com/en/faqs/view/71EA-CDCE-FB5C-82B3> | 2021-08-04 |
| App already running | Valve | <https://help.steampowered.com/en/faqs/view/7CFE-6339-CEA8-DC13> | 2023-06-15 |
| Offline Mode | Valve | <https://help.steampowered.com/en/faqs/view/0E18-319B-E34B-B2C8> | 2023-06-15 |
| Families FAQ | Valve | <https://help.steampowered.com/en/faqs/view/054C-3167-DD7F-49D4> | 2024-09-19 |
| Limited accounts | Valve | <https://help.steampowered.com/en/faqs/view/71D3-35C2-AD96-AA3A> | 2026-02-06 |
| Gifts | Valve | <https://help.steampowered.com/en/faqs/view/2C02-3563-B72F-F117> | 2025-02-19 |
| VAC FAQ | Valve | <https://help.steampowered.com/en/faqs/view/571A-97DA-70E9-FF74> | 2021-07-12 |
| Online Conduct | Valve | <https://store.steampowered.com/online_conduct/> | not shown |
| steam_api | Valve (Steamworks) | <https://partner.steamgames.com/doc/api/steam_api> | not shown |
| Steam DRM | Valve (Steamworks) | <https://partner.steamgames.com/doc/features/drm> | not shown |
| Game Bans FAQ | Valve | <https://help.steampowered.com/en/faqs/view/46DB-4CEC-F7E9-49E5> | not recorded |
| Remote Play Together FAQ | Valve | <https://help.steampowered.com/en/faqs/view/0689-74B8-92AC-10F2> | not recorded |
| Steamworks Testing | Valve (Steamworks) | <https://partner.steamgames.com/doc/store/testing> | not shown |
| Steamworks Demos | Valve (Steamworks) | <https://partner.steamgames.com/doc/store/application/demos> | not shown |
| CotN store page | Valve | <https://store.steampowered.com/app/247080/> | read 2026-12-26 |
| Synchrony store page | Valve | <https://store.steampowered.com/app/2094810/> | read 2026-12-26 |
| BYG Terms | Brace Yourself Games | <https://braceyourselfgames.com/terms-of-use> | 2024-05-27 |
| BYG Modding Policy | Brace Yourself Games | <https://braceyourselfgames.com/mod-policy/> | not read |

The FAQ dates are the `timestamp` fields in each page's embedded FAQ data.
The SSA dates itself in its last section.

No Valve news post, Steamworks announcement or Valve staff reply on either
question turned up in a web search of store.steampowered.com,
steamcommunity.com and partner.steamgames.com. The results were user forum
threads, which this note does not rely on.

## Facts that apply to both options

* **VAC does not apply to CotN.** Its store page
  (<https://store.steampowered.com/app/247080/>) lists no VAC and no other
  anti-cheat. The VAC FAQ points to the store's VAC filter as the list of VAC
  games, and that filter (`/search/?category2=8&term=necrodancer`) returns 0
  results. The same filter returns Counter-Strike titles, so the filter
  works. VAC also only bans "if a user connects to a VAC-Secured server from
  a computer with identifiable cheats installed" (VAC FAQ, "What is VAC?").
* **What can still restrict an account is SSA 4.D (Enforcement):** Valve "may
  restrict or terminate your Account(s) or a particular Subscription" for
  illegal conduct, Cheats or Automation, or a breach of the Online Conduct
  rules. It "is not required to provide you notice". Under SSA 9.C, Valve may
  also terminate for any breach of the agreement. Developers can issue their
  own Game Bans through Steam (FAQ 46DB-4CEC-F7E9-49E5), and the BYG Terms
  let BYG "terminate these Terms and your access to the Games" on breach
  (section 18).
* **SSA 4.C (Automation)** says: "You may not use any form of scripts, bots,
  macros, or other non-human-controlled systems ("Automation") to interact
  with Content and Services on Steam in any manner, including but not limited
  to" automating account creation, "Faking gameplay statistics (e.g.,
  inflated wins or losses, XP, playtime)", and "Earning rewards or progress
  without genuine user input". Read literally, this covers the live tests
  today, on one instance. Running more instances changes how much automation
  happens, not whether it happens. *Inference, moderate confidence:* the
  listed examples are about stats, rewards and community systems, and the
  tests run modded, offline-scored play, so they look outside what the clause
  aims at. The sources give no carve-out for testing, though. Whether the
  test runs submit leaderboard scores or unlock achievements was not checked.
* **Licence scope.** SSA 2.A grants a licence "for your personal,
  non-commercial use". BYG Terms 1.1 grants one for "personal non-commercial
  gameplay". Neither sets a number of devices or instances. BYG Terms 12.1
  says that when the two conflict, "these Terms will take priority".
* **Modding is BYG's call.** BYG Terms 8 ("Do not tamper with the Games")
  bans reverse engineering "except as expressly permitted under our Modding
  Policy" (<https://braceyourselfgames.com/mod-policy/>, not read for this
  note). The SSA (4.B) bars using "Cheats, mods, hacks, or any other
  unauthorized third-party software" on Steam's own processes and interface.
  It defines Cheats in terms of multiplayer advantage.
* **Remote Play Together does not help.** It lets friends "join your local
  co-op sessions remotely, without having to own or launch the game
  themselves" (FAQ 0689-74B8-92AC-10F2). That is still one game process, not
  several instances.

## Option (a): several instances on one account

### What Steam allows technically

* **Two Steam clients logged in to one account:** not supported. "Steam does
  not support multiple players using one Steam account simultaneously -
  games associated with a Steam account are licensed for the sole use of the
  account holder". When two logins play at once, "the user who logged in
  first will eventually receive an "Invalid Steam UserID Ticket" error
  message and be forced to log back in" (Account Use, "Can multiple users
  play simultaneously on one Steam account?"). The same page says one
  account used for a dedicated server and a game client hits the same error.
  So one sandbox or container per instance, each with its own logged-in
  Steam client, is the setup Account Use says breaks.
* **One Steam client launching CotN twice:** no source covers this. Steam has
  an error "Failed to start game (app already running)", and Valve's FAQ adds
  that "the game may already be running under a different user account
  within your operating system" (App already running). *Inference, moderate
  confidence:* Steam tracks running games per app and refuses a second launch
  of the same app. The FAQ only describes the error as a symptom of a crash,
  so whether a deliberate second launch triggers it is unverified.
* **Starting the executable without the Steam launcher:** Steamworks
  documents `steam_appid.txt` "in your game directory next to the executable"
  for running a game directly. `SteamAPI_Init` still needs "A running Steam
  client", a licence "on the currently active Steam account", and the game
  must run "under the same OS user context as the Steam client"
  (steam_api). That route is documented for developers of the game. Whether
  CotN calls `SteamAPI_RestartAppIfNecessary` or uses the Steam DRM wrapper,
  either of which would relaunch it through Steam, is unknown. The Steam DRM
  page says only that the wrapper "verifies game ownership" and requires
  "launching Steam before launching the game".
* **Offline mode** changes none of this. It still runs the Steam client, needs
  a prior online login ("there is no option to bypass that without going
  online"), and "Most games require an initial start-up while connected to
  the Steam Network" (Offline Mode). *Inference, low confidence:* two
  sandboxed clients both kept offline might never meet the UserID-ticket
  check, since that check is a server-side conflict. No source says so, and
  the "sole use" wording still applies.

### What the terms say

* SSA 1.C: the account "is strictly personal". You may not "reveal, share or
  otherwise allow others to use your password or Account". One person running
  several sessions is not sharing with others. *Inference, moderate
  confidence:* nothing in the SSA bars one holder running several sessions as
  such. Account Use frames the limit as a technical "does not support", not
  as a prohibition.
* **Steam API emulators (for example, an instance that fakes Steam so it runs
  without the client):** SSA 2.G(ii) forbids, without written consent, to
  "emulate or redirect the communication protocols used by Valve in any
  network feature of the Content and Services". SSA 4.B adds that "you will
  not tamper with the execution of Steam or Content and Services". If the
  emulator replaces the game's Steam library, that also means modifying the
  game's files, which BYG Terms 1.1 and 8 bar. *Inference, moderate
  confidence:* an emulator breaches 4.B and the BYG Terms as written. Whether
  2.G(ii) reaches an offline instance is less clear, since that clause names
  network features.
* **Sandboxes or containers that run the real Steam client:** the sources are
  silent. Nothing forbids running Steam inside a container. The breakage
  described above is the concurrent login, not the sandbox.

### Risk

* An emulator risks SSA 4.D/9.C termination of the
  one account that holds the maintainer's whole library.
* Without an emulator: the documented outcome is a kicked session, not a
  penalty. No source names a penalty for running sessions at once.
* Everything rides on the maintainer's main account.

## Option (b): one account and one copy per instance

### What the terms say

* **Several accounts per person.** The SSA sets no limit. Account Use: "Can I
  use multiple Steam accounts on one computer? Yes, you can access different
  Steam accounts from one computer. However, you may only access one account
  at a time." The same page, for dedicated servers: "you must create a
  separate Steam account to run the dedicated server software". Steamworks
  Testing tells developers to "add brand-new Steam accounts to your friends
  list in order to test multiplayer functionality", and Steamworks Demos
  covers testing a demo "on a new account". The SSA
  forbids automating account creation (4.C, 4.B), and Online Conduct forbids
  "automatically generating Steam accounts", "buying or selling Steam
  accounts", "smurfing", and "creating a false identity for the purpose of
  misleading others". Creating accounts by hand is not forbidden by any of
  these.
* **"Only one account at a time" on one computer** is not explained. It could
  be the technical limit of one Steam client per OS user, or a rule per
  machine. *Inference, moderate confidence:* it is the former, since the
  sentence sits beside a note on how accounts share game files. Combined
  with the "app already running" note about other OS users, running two
  accounts' CotN on one machine may need separate OS users, containers or
  VMs, and may still hit that error. Unverified.
* **Buying the copies.** Each account can buy its own copy. Alternatively,
  the main account can gift copies: you "may only gift new purchases", the
  recipient must be on your Friends List, and a gift is "a one-time
  transfer" (Gifts). A limited account cannot send friend invites but "can
  still accept friend invites sent from other non-limited users"
  (Limited accounts).
* **Limited accounts.** An account stays limited until it has spent "$5.00
  USD" in the Steam store, and a gift received "doesn't count" (Limited
  accounts). The listed restrictions are community features: adding
  friends, Market, trading, Workshop submissions, Web API access, "Creating a
  Steam Family", and others. Playing games is not on the list. An account
  that buys CotN and Synchrony itself (more than $5 even at the
  2026-12-26 sale prices) is not limited.
* **Steam Families does not replace extra copies.** "If two of you would like
  to play Portal 2 at the same time, someone else in the family will need to
  purchase a copy of the game" (Families FAQ, real-world example). A family
  holds "up to 6" members and "is intended for a household of up to 6 close
  family members". An adult who leaves waits "1 year" before joining another
  family. A family of one's own alt accounts adds nothing, because each
  instance needs its own copy either way. *Inference, moderate confidence:*
  it would also strain the stated household intent.

### Risk

* The SSA 4.C Automation question is the same as for (a), but
  spread over accounts that hold only CotN. *Inference, moderate
  confidence:* the blast radius of
  any enforcement is smaller, though SSA 4.D speaks of "Account(s)", so Valve
  may act on linked accounts.
* No source makes owning several hand-made accounts a breach.

## Trade-offs

Prices are from the US store pages of CotN
(<https://store.steampowered.com/app/247080/>) and Synchrony
(<https://store.steampowered.com/app/2094810/>), read 2026-12-26. The pages
show only "$". USD is an inference from the US-region fetch. The sale
prices hold until January 4, 2027.

| | Sale price | List price |
|---|---|---|
| CotN | $1.49 (-90%) | $14.99 |
| Synchrony DLC (needs only the base game) | $5.24 (-25%) | $6.99 |
| Per extra account | **$6.73** | **$21.98** |
| Essentials bundle (CotN, AMPLIFIED, Synchrony, 2 character DLCs) | $8.85 | $32.95 |

| | (a) one account, one Steam client, CotN launched twice | (a) one account, one logged-in Steam client per instance | (a) one account, Steam API emulator | (b) one account per instance |
|---|---|---|---|---|
| Cost | $0 | $0 | $0 | $6.73 per extra instance at the 2026-12-26 sale; $21.98 at list price |
| Setup effort | None beyond a second launch, if Steam allows it | One sandbox or container per instance, each logged in | Emulator per instance, maintained against game updates | Make accounts by hand, buy or gift copies, one Steam client per account in its own OS user, container or VM. One Steam Guard login per account. |
| Steam-side limit | Unknown: may hit "app already running" (no source covers a deliberate second launch) | Concurrent login on one account is "not supported": the UserID ticket kicks the earlier session. Clients kept offline might avoid this (low confidence) | None technical | "only one account at a time" per computer: meaning unclear |
| Terms risk | No rule found against it (moderate confidence) | No rule found against it (moderate confidence) | Breaches SSA 4.B and BYG Terms 8 as written; 2.G(ii) if it emulates a network feature | No rule found against it |
| What a penalty would hit | Main account and whole library | Main account and whole library | Main account and whole library | The account in question, possibly linked accounts |

VAC does not apply to any column (see "Facts that apply to both options").
SSA 4.C Automation applies to every column alike.

## Not covered by primary sources

* Whether the Steam client lets one account run two CotN processes at once.
  No Valve source covers it, and testing it needs a game run.
* Whether CotN uses the Steam DRM wrapper or `SteamAPI_RestartAppIfNecessary`.
* Whether test runs post leaderboard scores or achievements (SSA 4.C "Faking
  gameplay statistics").
* BYG's Modding Policy, which was not read.
* Forum and Reddit reports on running one game twice on one account. Nothing
  here rests on them.
