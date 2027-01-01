# Relationships

### Bonds that SkyrimNet characters earn with you

Everyone you get close to forms their own opinion of you — and it changes.

**[How it works, in pictures](https://deadohiosky48.github.io/SkyrimNet-Relationships/)**

---

> ### 2.8: go for a walk with someone
>
> Ask, and they stroll along beside you instead of trailing behind. It works on
> SkyrimNet **1.4 and 1.5**. Using MARAS? Read **Moving from MARAS** below
> before you play: your marriages come with you.

---

## What this is

Relationships tracks the bond between you and the people of Skyrim across the
whole spectrum of human connection. Romance is one of the ways a bond can go,
not the only one and not the destination. A shield-sister who will never be a
lover and would die for you is a first-class outcome here, tracked with the same
care as a marriage. Two people who become inseparable without ever being in love
is a story this mod is built to tell.

It does not ask *how far up the ladder are we*. It asks *what kind of person is
this, what do they want, what will they refuse, and has any of that changed*.

## The principle everything follows from

**Describe objectively, let each NPC judge.**

There is no central "how good is the player" score — not for deeds, not for
looks. Every NPC receives the same objective facts and their own disposition
decides what those facts mean. The same act earns warmth from one person,
nothing from another, and contempt from a third, because they are different
people rather than the same person at different tiers.

That is why there are no archetypes. Each character is written from their own
bio by an LLM, once, and is theirs.

## What it does

**Enrolls the people who matter.** Anyone can be enrolled, follower or not:
the innkeeper you flirt with, a jarl whose trust you have earned, a spouse
waiting at home. Point at them and press the Enroll hotkey, or use the button
in the dashboard. Followers are also enrolled for you once they have stayed
with you a couple of game hours, even if you have told them to wait somewhere.
Enrollment means "this person is being watched", not "something has started":
everyone begins as a Stranger with no points.

**Or everyone you talk to, if you want it.** Turn on **Enroll People You Talk
To** and anyone with a name of their own is enrolled the first time you talk
with them, or they talk to you. Lines you overhear do not count, and neither do
generic guards and bandits or children. It is off by default because it costs:
each new person is one LLM call to write their character, and the more enrolled
people are around you, the more is judged in the background. Someone you remove
from the roster stays removed - nothing enrolls them again except you.

**Writes a character for each of them.** From their actual bio: what they are
drawn to, what closeness requires of them, how much of what they feel they show,
how singular they need a bond to be, one line explaining why, and one line they
will not cross whatever they feel.

**Two tracks, not one ladder.** Bond depth is earned by time together and is
open to everyone. The romantic track is separate, and getting onto it takes more
than time — see below.

**Scores conversation.** Talking matters. A background judge reads what actually
passed between you and decides whether it moved anything — usually it did not.
Anyone enrolled who is near you is judged, following you or not, and nothing is
lost when either of you walks away: someone who storms off mid-argument is still
judged on what was said, and anyone you leave behind has everything since their
last look read the next time you are around them. Characters can also mark a moment themselves, mid-conversation,
when something you did or said genuinely changed how they feel. Pacing lives in
code, not in the prompt: daily caps, cooldowns, and a rarity limit on the moments
where two people redefine what they are.

**Lets people change.** Dispositions are reviewed as people live, and can move
in either direction — but only on a pattern of behavior across days, never on
one memorable evening, and only one step at a time. Someone who swore off
commitment can come to want it. Someone badly treated can close up.

**Tells you when something shifts, quietly.** When a bond deepens or cools you
get a notice — never in the middle of a fight, an OStim or SexLab scene, or a
pause; it waits until you can see it. The person themselves notices the shift
privately, as a thought of their own. Nobody nearby hears a narrator announce it.

**Walks with you.** Ask anyone you're on decent terms with, follower or not, or
one of your children, and if they say yes they walk at your side. They look over
while you talk and turn to face you when you both stop. The walk ends when
either of you says so, or from **End the walk** on their card. It also ends by
itself if a fight breaks out, you mount up, or the two of you are parted. Time
spent walking counts as time together, but earns no points.

**Keeps the record.** Every bond remembers what moved it and why, in that
person's own words, saved with your game so an older save has an older history.

**It can go the other way.** Below Stranger are three tiers of ill will.
**Disliked** keeps their distance and is civil at best. **Resentful** has been
hurt and is holding on to it: they want you kept away and will not cover for
you. **Enemy** wishes you ill and is waiting. Most bad days cost a little, and a
quarrel between two people who care about each other may cost nothing at all.
Watching you mistreat someone else counts too, judged by how the person watching
took it. What breaks a bond outright is a **betrayal** - breaking what the
relationship itself rested on, as that person understood it - and it is checked
a second time before it costs anything. Even then it lands at Resentful, never
straight at Enemy: Enemy is reached by mistreatment that goes on. What you do
with other people costs only what it means to them: nothing to someone who
truly doesn't mind sharing you, though lying to them about it is another matter. A romance ends
when the bond falls below zero; a marriage stays a marriage, and they say so.
Trust comes back at half the pace it went. Someone back at zero after being
close reads **Estranged**, not Stranger. Nobody turns hostile or leaves your
party because of it: a follower who resents you says they would rather not be
there.

## The gate between friendship and romance

This is the part that most distinguishes the mod, and there are two locks on it.

**Nothing becomes romantic on its own.** Spending a year together does not make
someone fall in love with you. An assessor watches for the moment romantic
interest begins on their side - flirting aimed at who you are, wanting your
company in particular, something said or written that goes past friendship -
and until it finds one, a person stays platonic no matter how deep the bond
runs. It can begin early, even with someone you have only just met, and a
conversation that shows it is judged right away. Someone can climb the whole
ladder as a friend and remain one. That is a real ending, not a failure state.

**And crossing takes both of you.** A spark is only their half of it. When
someone reaches the point of wanting more, they raise it themselves, in their
own words, and you answer plainly:

| your answer | what happens |
|---|---|
| you feel the same | the romantic track opens and the bond can keep climbing |
| you do not | they stay a friend, and the bond steps back to make room |
| say nothing for now | the question stays open; they will raise it again later |

**You can turn someone down.** Declining is a real answer with real weight. It
does not erase what they feel and it does not end the friendship, but the bond
does step back to the middle of Friend, because a refusal that left them one
good conversation short of asking again would be no refusal at all. It may sting
for a while, in whatever way that person shows hurt, and it eases as the
friendship grows again. **A no is an answer for now, not forever.** When they
climb back to where they were when they asked, they ask again, exactly as the
first time, and you can answer differently or the same.

**Nothing creeps past the question while it is unanswered.** The gate is on
romance, not on depth: someone who has sparked but whose question you have not
answered is held just short of Lover, so nobody becomes your lover by
accumulation alone. An award that would carry them across is held back rather
than paid and taken away, so you never see a tier arrive and vanish. Say yes and
it is granted in full. A purely platonic bond has no question to answer and
climbs to the top of the ladder freely.

**Wanting someone is not falling for them.** Desire never counts as a crossing:
not attraction, not a night together, however often. Intimacy itself follows each
person's disposition. A casual one can be your bedmate as a friend, with no
romance involved. A romantic one needs their romantic interest in you to have
begun, though nothing has to be declared yet. A guarded one waits for the deepest bond there
is. A recorded engagement or marriage counts as having fallen. And being free to
is not the same as wanting to: whether they want you tonight is its own question
each time, and yes one evening promises nothing about the next.

**Beloved is the rung that makes marriage possible, and it is enforced.** Until
someone has earned it, a proposal is gently turned aside, however the moment
arises. Reaching Beloved is ordinary progression, and talking about marriage is
part of it. Two people who are already lovers discussing a future, and meaning
it, is one of the largest things that can happen between them — so it moves the
bond like one, and it is often what carries them the last of the way.

**Big promises wait for the bond.** Agreeing to be yours means less from someone
you met last week. Before Confidant, even the finest words move a bond like a
good conversation, not like a turning point. Someone possessive takes longest:
if you already have partners, they need to be close to you, and to have known
you for two weeks, before agreeing to be one of several truly counts.

## Marriage, weddings and divorce

From 2.5 Relationships runs marriage itself. No other marriage mod is needed.
Walked through step by step, with pictures:
[To Have and to Hold](https://deadohiosky48.github.io/SkyrimNet-Relationships/weddings.html).

**The proposal is a conversation.** Ask in your own words, or be asked. A yes is
theirs to give, and when it comes you confirm that the two of you are promised.
Give them a ring if you have one. Engagement rings and wedding bands in gold,
silver and ebony are sold by Skyrim's jewellers - Radiant Raiment in Solitude,
Madesi in Riften, Fralia Gray-Mane in Whiterun and Kerah in Markarth, the
trader at Frostmoon Crag on Solstheim, and any merchant your other mods add who
sells jewellery. The person wearing yours keeps it on.

**Then marry the way you want.** Any priest, priestess or jarl will marry you,
there and then if you would rather elope, or on a day you choose. For a proper
wedding, hire one of the five wedding planners, one at the temple in each great
city, and settle everything with them by talking it through:

- the day and the hour;
- the place: a temple, an inn, a crag in the Reach, or simply *right here*;
- who marries you;
- who comes, and whose guests they are;
- where everyone stands, marked by standing on each spot as you tell them;
- the ceremony: an address, a reading or blessing, the rings, the kiss;
- the wedding rings, and what your betrothed will wear.

Your betrothed has opinions and joins in. The plan is on their dashboard card.
If something you agreed was not written down, change it there by hand.

**On the day, everyone comes.** The guests make their way to the place, the
officiant and the couple take their marks, and the ceremony is spoken by the
people in it, step by step: your vows and theirs, each "do you take", the rings
exchanged, the pronouncement, the kiss. You are asked on screen when it is your
turn. Afterwards the guests stay to celebrate. If the day comes with the plan
unfinished, the wedding is simply put off; if you never come, your betrothed
will feel it.

**The kiss, played and painted.** When the officiant invites the kiss and your
betrothed kisses you only in words, a kiss is played for you: OStimNet's, then
Baka's KissLove, or whatever you list under **Wedding Kiss Animations**. As it
plays, a painter catches the moment your lips meet: the world holds still for a
breath, the camera finds the two of you, and the painting hangs on your
spouse's card with a description of what it shows, written by SkyrimNet's
vision model. Sit for another whenever you like from a spouse's or betrothed's
card, standing together or in the middle of a kiss. The full-size paintings are
kept in your SKSE folder under `Relationships\Paintings`. Turn **Paint the
Wedding Kiss** off to keep the camera where it is at the altar.

**One spouse, unless you choose otherwise.** In Skyrim one spouse is the rule.
Turn on **Marry More Than One Spouse** in the settings to marry again while
married. Turning it off never undoes a marriage you have. If your spouses have a
word for one another, such as sister-wife or co-spouse, set it under **Your
Spouses Call Each Other**: they use it, and you can invite them to a wedding by
it.

**Already married the old way? It counts.** Someone you married at the Temple
of Mara before installing, or through another mod that marries the way Skyrim
does, is recorded as your spouse on their own: enroll them if they are not on
the roster yet, and the marriage is on their card the next time you open the
dashboard. The game never kept the date, so that wedding has no anniversary on
the calendar.

**Or by their own mod's.** Some followers come with a marriage of their own. On
such a follower's card, **Leave marriage to their own mod**: Relationships then
offers them no proposal, engagement, ring or wedding, so it never gets in that
mod's way, and everything else about your bond goes on. When their mod marries
you and the game records it, the marriage is on their card.

**And the rest of a marriage.** The dashboard's calendar keeps your wedding days,
anniversaries, the birthdays of your children, the day each person joined you
and Skyrim's festivals. Your spouse knows your anniversary when it comes round.
Each card
shows family: parents, children, adopted or born, and who they had them with.
The **family tree**, from the top of the dashboard, draws your spouses, former
and late, the other parents of your children, and the children of all of them,
a branch at a time; with SkyrimNet Kinship installed, its children are there
too. Beside each partner stands their own family as the game knows it: their
parents and grandparents, their brothers and sisters, and their children, your
children's aunts, uncles and cousins. Sleep near any of your spouses, not only the first, and you wake with
Lover's Comfort.

**When it isn't working.** Either of you can say so, and nothing happens by
itself: whenever a separation or a divorce comes up between you, the game asks
you who said it, and *neither of us* records nothing.

- **Separate**, and you live apart but are still married. You can make up at
  any time.
- **Ask for a divorce**, and your spouse agrees or refuses. Wanting one is not
  getting one: a jarl, a priest or a priestess has to grant it.
- **Petition one**, with or without your spouse there. They may ask what
  happened first; once you have answered, they grant it, refuse it, or put it
  off for some days. Whom you ask matters. A jarl who loves you, a priest who
  hardly knows you and your spouse's own mother will not see it the same way,
  and each knows only what they have been told or have heard. It helps when you
  both want it, and so does being somebody in Skyrim.
- **Refuse a spouse who wants out**, and after a few days they may go to a jarl
  themselves.

A divorce ends the romance as well as the marriage, and they will not marry you
again for thirty days. A marriage that ended where the game never saw it can be
recorded as a divorce from the card.

**Getting the most out of it.** What this mod reads about the people you know,
and how to make sure your save has something worth reading — especially if you
are installing mid-playthrough with companions who already have history:
[Give It Something To Read](https://deadohiosky48.github.io/SkyrimNet-Relationships/preparing.html).

## The dashboard

Bind the **Dashboard Hotkey** (under *Dashboard* in the settings panel) and press
it anywhere. You see everyone you have a bond with: how deep it runs, whether
you are married or they are a marriage candidate, and the last thing that moved
each bond, right under their name. Open someone for their full card. **About them** says who
they are, what they want, what they refuse, and the last several things that
brought you closer or pushed you apart. **Actions** is what you can do about
them: write your history together, make them forget a wrong name for you,
divorce, remove them from the roster.

If someone not yet enrolled was under your crosshair when you opened it, the
dashboard offers to **enroll** them.

The gear in the corner sets the dashboard's **theme** and **size**: six
themes, the same as Kinship's, one of them light. The dashboard keeps your
choice for every save.

Removing someone also offers to block their **factions**, so nobody else from
them is enrolled automatically: a guard post, a bandit camp, a follower mod's
whole household. The block holds in every playthrough, enrolling by hand still
works, and the dashboard lists each one under *Factions never enrolled*, where
it can be allowed again.

**Developer view** (a setting, off by default) shows what characters have not
said aloud — feelings they have not spoken, a question they are waiting to ask,
points held back until you answer. It also adds a **Developer** tab to each
card, with the repairs (re-read their standing, re-author their character,
correct one trait) and a few developer tools. The re-read and the re-author
are on hotkeys too, so you never need the developer view to play.

Press Escape to close it. The dashboard needs Magelight UI, Meridian UI or
Prisma UI. SkyrimNet itself uses Magelight, so you almost certainly have it.
With more than one installed it uses Magelight, then Meridian, then Prisma -
and in Skyrim VR, where Meridian does not run, Magelight, then Prisma. The
same view asks you every question the mod has for you - where the two of you
stand, whether you are engaged, which ring - so one of them is required.

## Hotkeys

Four keys, all under SkyrimNet's plugin panel, all **unbound until you set
them**, each with an optional modifier (hold Left Shift with it, for example).
Changes take effect a couple of seconds after you save the settings — no reload.

| key | point at someone and press it to… |
|---|---|
| **Dashboard Hotkey** | open or close the dashboard |
| **Enroll Hotkey** | start a bond with them, following you or not |
| **Re-Read Hotkey** | read their standing again from the record as it now stands |
| **Re-Author Hotkey** | write their character again, keeping how they've changed in play — no undo |

The three crosshair keys do nothing during an OStim or SexLab scene or a
conversation, where the crosshair rests on a partner or a speaker and scene
mods use the keyboard. The Re-Author Hotkey refuses a second press on the same
person within a minute.

A modifier is only checked by this mod: another mod bound to the same key still
fires, modifier or not. Pick keys nothing else in your load order uses.

## Requirements

| | |
|---|---|
| [SkyrimNet](https://github.com/MinLL/SkyrimNet-GamePlugin) | required — **1.4 or newer**, 1.5 included. Checked through 1.5.1 |
| SKSE64 | required |
| [Address Library for SKSE Plugins](https://www.nexusmods.com/skyrimspecialedition/mods/32444) | required — for the included SkyrimNetRelationships.dll |
| PapyrusUtil SE | required — StorageUtil, JsonUtil, MiscUtil |
| [powerofthree's Papyrus Extender](https://www.nexusmods.com/skyrimspecialedition/mods/22854) | required — the marriage gate uses it to hold a keyword on someone. Most load orders already have it |
| Magelight UI 0.30.5 or newer (SkyrimNet uses it, so you likely have it), Meridian UI 1.5.0 or newer, or Prisma UI 1.5.1 or newer | required, any one of them — the dashboard, and every question the mod asks you. In Skyrim VR, Magelight UI or Prisma UI |
| An LLM backend SkyrimNet can reach | required — local or hosted |

The included **SkyrimNetRelationships.dll** is required from 2.0: it runs the
dashboard, the hotkeys, the held notices and the bond history. If it does not
load, the mod tells you once per load, in game, what to check.

### Optional, and genuinely optional

Each of these is detected at runtime. Absent, the feature it powers is simply
inert; nothing errors and no prompt breaks.

| | adds |
|---|---|
| SeverActions | follower detection, including for companions you already know: while SeverActions leads your followers, its roster decides who is following you. From **3.9.11** it detects this mod and steps its own Intimacy & Consent section aside, so nobody is handed two ideas of how receptive they are. From **4.0.1** everyone you enroll gets this mod's Relationships bio blocks, chosen from their character - see *Bio blocks* below. At a wedding, your betrothed's chosen clothes are kept as a SeverActions outfit, and guests travel to the place on their own; without it they wear what they wear, and you bring the guests. From **4.9.2** it also leaves your guests alone until the celebration is over |
| OStim Community Resource | physical attraction as an input, for characters whose disposition allows it to matter |
| Body Language | your looks as an input to attraction: each person judges your body's description against their own tastes. See **Attraction Source** in the settings |
| OStimNet, or Baka's kiss animations through SkyrimNet | the wedding kiss played, and painted |
| OStim NG or SexLab | tier notices wait until a scene is over |
| [SkyrimNet-Kinship](https://github.com/deadohiosky48/SkyrimNet-Kinship) | your own children are barred from the romantic and sexual ladders, and appear in the family and the calendar. A child Kinship gives an adult body keeps their bond and history with you |
| MARAS | only to bring its marriages over — see *Moving from MARAS* |
| Romantasy | only to bring 1.x bonds over — see *Upgrading from 1.x* |

## Installation

Install with a mod manager. The installer asks which plugin file you want:

- **`SNRom_Integration.esl`: most players.** It is light, so it takes no
  load-order slot, and like every `.esl` it loads among the master files,
  ahead of all `.esp` plugins.
- **`SNRom_Integration.esp`, light-flagged: large load orders.** The same
  plugin, also taking no slot, but it can load where you put it: put it
  **last**. Choose it if you are adding Relationships to a playthrough you
  already have and your load order has hundreds of light-flagged `.esp`
  plugins, or if a save crashed on load after installing the `.esl`.
  Installing an `.esl` gives every light-flagged `.esp` after it a new slot,
  and some older mods do not follow their saved records to it (Schlongs of
  Skyrim on 1.5.97 crashed on load). Loaded last, the `.esp` moves nothing.
  SeverActions recognises Relationships by the `.esl` name when it switches
  off its own Intimacy & Consent layer, so with the `.esp` turn that off in
  SeverActions' settings if you want it off.

Don't switch between the two in a playthrough that already uses one: a save
remembers the plugin by its name, and switching loses what Relationships
recorded in it.

Installing by hand: copy `00 Core` and one of `10 Plugin as ESL` or
`11 Plugin as ESP` over your `Data` folder.

Settings appear in SkyrimNet's plugin panel under **SkyrimNet Relationships**.

## Upgrading from 2.7.0

Install over 2.7.0 with Replace, DLL included, restart the game and load your
save: bonds, histories, marriages and characters carry over. There is nothing to
add to your `settings.yaml`.

- **Some people may feel differently about sharing you.** Where nothing in
  someone's bio says how much they need to be the only one, it was nearly always
  written as the usual arrangement. It now varies from person to person. Anyone
  still a Stranger to you is looked at again once; nobody you've grown close to
  is touched.
- **Number settings can be put back.** Some, such as the daily conversation cap,
  stopped at 100 once touched. They now have their proper range, so set yours
  again if it was stuck.
- **Children have no romantic traits.** Any written for a child on your roster are
  cleared, and their bond is kept. Their character is written once they are
  grown.

## Upgrading from 2.6.1

**Update SkyrimNet to 1.4 or newer first.** Then install over 2.6.1 with
Replace, restart the game and load your save: bonds, histories, marriages and
characters carry over.

- **Sparks and other lightning spells have their bolts back.** Every version
  from 2.0.0 to 2.6.1 could leave them invisible. If yours still are after a
  full restart, another mod is doing the same thing.
- **The dashboard's size moved.** *Dashboard Scale* and *Dashboard Text Size*
  have left the settings page for the gear in the dashboard's corner, beside
  the themes. The size you had is carried over.
- **The day someone joined you** is kept from now on. For people already on
  your roster it is an estimate, the earliest day anything remembers of them,
  and their card says so.

Two settings are new, both empty by default. SkyrimNet does not add new
settings to a `settings.yaml` that already exists, so to be able to set them,
add these lines to
`SKSE\Plugins\SkyrimNet\config\plugins\SkyrimNet Relationships\settings.yaml`
while the game is closed:

```yaml
coSpouseTerm: ""
coSpouseTermPlural: ""
```

## Upgrading from 2.6.0

Install over 2.6.0 with Replace. Romantic interest is now judged as beginning,
not as falling, and can spark early. One default changed: **Days Together
Before Romance Can Begin** is now 0.25 (six game hours), but a `settings.yaml`
you already have keeps the old 2. To take the new default, change this line in
`SKSE\Plugins\SkyrimNet\config\plugins\SkyrimNet Relationships\settings.yaml`
while the game is closed, or set it in the settings page:

```yaml
sparkMinDaysEnrolled: 0.25
```

Under 2.6.0, nobody whose character was written was given SeverActions' bio
blocks, only this mod's own. To give one of them theirs, point at them and
press the **Re-Author Hotkey**. That writes their whole character again, keeping
how they've changed in play, so leave anyone you're happy with as they are.

## Upgrading from 2.5

Install over 2.5 with Replace and load your save: bonds, histories, marriages
and characters carry over.

Three settings are new. SkyrimNet does not add new settings to a
`settings.yaml` that already exists, so they work at their defaults
(**Attraction Source** Both, **Wedding Kiss Animations** OStim, KissLove,
**Paint the Wedding Kiss** on) but will not remember being changed. To be able
to change them, add these lines to
`SKSE\Plugins\SkyrimNet\config\plugins\SkyrimNet Relationships\settings.yaml`
while the game is closed:

```yaml
attractionSource: Both
weddingKissActions: "OStim, KissLove"
weddingPainting: true
```

## Upgrading from 2.4

Install over 2.4 with Replace and load your save: bonds, histories and
characters carry over. 2.5 needs SkyrimNet Beta 28 or newer, and one of Meridian
UI, Magelight UI or Prisma UI, which used to be optional: every question the
mod asks you is asked there now.

Two settings are new. SkyrimNet does not add new settings to a `settings.yaml`
that already exists, so they work at their defaults (**Marry More Than One
Spouse** off, **Guests Applaud the Newlyweds** on) but will not remember being
changed. To be able to change them, add these lines to
`SKSE\Plugins\SkyrimNet\config\plugins\SkyrimNet Relationships\settings.yaml`
while the game is closed:

```yaml
marriagePolygamy: false
weddingApplause: true
```

## Moving from MARAS

Relationships runs marriage from 2.5, and brings MARAS's marriages over once:

1. **Keep MARAS installed and load your save.** Until its marriages are brought
   over, MARAS keeps running marriage and nothing changes.
2. **Bring them over.** Open the dashboard and use **Bring marriages over from
   MARAS** under *Playthrough repairs*. Your spouses, your betrothed, and anyone
   divorced or jilted are copied into Relationships' own record. MARAS itself is
   not changed.
3. **Restart the game.** From then on Relationships runs marriage, and MARAS is
   set aside even while it stays installed.
4. **Then remove MARAS**, the clean finish. Saves made while it was installed
   still list its plugins and may refuse to load without them: install the
   optional **MARAS Stub** download, two empty plugins with MARAS's names and
   nothing from MARAS in them. **Never enable the stub alongside the real
   MARAS**, and keep it enabled for as long as you play saves that needed it.

Every marriage you bring over stands, however many there are. To marry again
while married, turn on **Marry More Than One Spouse**. If MARAS is removed
before its marriages are brought over, Relationships says so: reinstall MARAS
to bring them across.

What happens underneath is in [MARAS and Relationships](docs/MARAS_INTEGRATION.md).

## Upgrading from 2.0

Install over 2.0 and load your save. On that first load, everyone already
enrolled is given the Relationships bio blocks that match their character, in
any category they do not already have one in (see *Bio blocks* below). Blocks
you applied yourself are left exactly as they are.

SkyrimNet does not add new settings to a `settings.yaml` that already exists,
so the two new switches - **Assign Relationships Bio Blocks** and **Enroll
People You Talk To** - work at their defaults (on, and off) but will not
remember being changed. To be able to change them, add these lines
to `SKSE\Plugins\SkyrimNet\config\plugins\SkyrimNet Relationships\settings.yaml`
while the game is closed:

```yaml
bioBlocksAssign: true
enrollByConversation: false
```

If you imported this mod's block library into SeverActions by hand, you are
done with that: the blocks now arrive by themselves. Any block whose text you
had edited, or that an older import damaged, may show twice, once with
` (2)` after its title. Delete whichever copy you do not want.

## Upgrading from 1.x

1.x kept each bond's points inside Romantasy. 2.0 keeps its own, and brings
yours over **once per save**, the first time that save loads with 2.0:

1. **Keep Romantasy installed for that first load.** Install 2.0 over 1.x, load
   your save, and wait for the notification that your companions were brought
   over. Nothing else needs doing; it runs in the background.
2. **Then Romantasy is optional.** Once a save has been brought over, 2.0 never
   reads Romantasy for it again. Keep it if you like it for its own sake — 2.0
   releases your companions from its scoring, so the two do not fight over them.
3. **Removing Romantasy entirely?** Saves made while it was installed still list
   its plugin, `CS_Romantasy.esp`, and may refuse to load without it. Install the
   optional **Romantasy Stub** download: an empty plugin with that name and
   nothing in it, which lets those saves load. **Never enable the stub alongside
   the real Romantasy**, and keep it enabled for as long as you play saves that
   needed it.

If a 1.x save is loaded with 2.0 and Romantasy already gone, nothing breaks:
everyone starts from zero and is read again from their history, as on a new game.

**What does not come over:** Romantasy's likes and dislikes. They were built on
game statistics ("Dungeons Cleared") rather than on who someone is, and 2.0
drops them entirely; preferences return in a later update, written in the mod's
own terms. Characters, histories, marriages and the answers you have given all
carry over unchanged.

**Your hotkeys need setting again.** 1.x took the re-read and re-author keys as
DirectX scan codes; 2.0 uses SkyrimNet's key picker, under the new *Hotkeys*
section. If that section is missing from the panel after upgrading, add these
lines to `SKSE\Plugins\SkyrimNet\config\plugins\SkyrimNet Relationships\settings.yaml`
while the game is closed, then set them in the panel:

```yaml
rereadKey: 0
rereadKeyModifier: None
reauthorKey: 0
reauthorKeyModifier: None
enrollKey: 0
enrollKeyModifier: None
```

### Bio blocks (SeverActions)

SeverActions lets you give anyone short **bio blocks** - snippets that become
part of their character. This mod has two libraries of its own, and with
SeverActions **4.0.1 or newer** both appear in SeverActions' Bio Blocks page by
themselves, marked as this mod's, and stay up to date with each release.

**Relationships** - four tabs, one per trait this mod reads:

| tab | what it settles |
|---|---|
| Relationships: Attachment | how much they need to be the only one |
| Relationships: Expression | how much of what they feel they show |
| Relationships: Drawn To | who they are drawn to |
| Relationships: Limits | lines they will not cross |

**Everyone you enroll gets these for you.** When someone is enrolled and their
character is written, they get the Attachment, Expression and Drawn To blocks
that match it, and the LLM picks up to two Limits for them in the same call.
Nobody has to be done by hand, and nothing is invented twice: the blocks say
what the character already says. Drawn To is only given when their orientation
is actually established; a guess stays a guess. Children get none.

**Your choices always win.**

- A block is only added to a tab that is **empty**. Anything you applied
  yourself is never touched.
- **Take one of ours off and it stays off** - that tab is yours for that
  person from then on.
- A block **you** apply settles its trait outright, and change over time
  stops moving that trait. On SeverActions **4.3.0 or newer** that happens the
  moment you apply it; on older versions, from the next load or the next time
  they are authored.
- Ours **follow the character**: when someone changes over time, the block
  changes with them. Re-authoring someone takes ours off first, so the old
  answer is not read back as yours, then puts the new ones on.
- **Deleting one of ours from SeverActions' page hides it**, from everyone,
  and the mod tells you so when the game loads. Get it back from **Hidden**,
  under the page's categories. While any are hidden, nobody's blocks are
  judged taken off. If you deleted them on 2.1.0, restore them, then run
  **Give everyone our bio blocks again** from the dashboard's *Playthrough
  repairs*: 2.1.0 read the deletion as you taking each one off.

To apply blocks only by hand, turn off **Assign Relationships Bio Blocks**
under *Enrollment*. The libraries stay in SeverActions' page either way.

Attachment, Expression and Drawn To take **one** block each. On SeverActions
4.3.0 or newer the tabs enforce it: applying a second replaces the first. On
older versions, apply one yourself; two from the same tab contradict each
other, so neither wins and the trait is read from the bio instead. A recorded
marriage still outranks a Drawn To block. Limits can take several.

**Balance matters more than restraint.** Blocks describing physical taste say
nothing about how someone expresses feeling, so a character carrying twenty of
those and none of these leaves the emotional questions to be answered from
whatever else is lying around - and what is lying around is the physical.

**Arousal** - a second library, describing desire rather than disposition. On
SeverActions 4.3.0 or newer it's **chosen for you** when someone's character is
written (see below), by the same rules as the rest - never over a block you
put there yourself. On older versions it's offered in the page for you to
apply:

| tab | what it describes |
|---|---|
| Arousal: Appetite | how readily desire comes to them - apply one |
| Arousal: Stirred By | what wakes it - a few is normal |
| Arousal: Cooled By | what puts it out for a while - a few is normal |

**It unlocks nothing.** Whether someone is free to be intimate with you is still
settled by their disposition and your bond. These blocks shape whether they want
to *right now*, so the same person can say yes one evening and no the next, and
mean both. Someone cooled by danger is not in the mood in a crypt, and someone
stirred by kindness might be after watching you give your coin away. **Wanting
is never read as falling:** it can lead a casual character to bed; it never
makes anyone fall in love with you. Keep them consistent with the rest of a
character's blocks - someone carrying SeverActions' *Shy* or *Reserved* is more
likely *Slow to Kindle* than *Easily Stirred*.

**SeverActions' own blocks.** On SeverActions **4.3.0 or newer**, writing
someone's character also picks a few blocks from the rest of your library:
Adventuring Behavior first, then Sexual Behavior and Kinks, and Dislikes,
Religion, Phobias, Sexual Dislikes and Vices only when their character clearly
shows it. Cognitive Level is only for someone a bit slow or unschooled. There's
no set number: someone richly written may get many, someone thinly written few
or none, because every block is read in every conversation they have. Plus an
Appetite and a few Stirred By and Cooled By from our Arousal library. Same rules as ours: never in a tab where
you've put something yourself, and anything you take off stays off. People
already written get theirs the next time they're re-authored. Turn it off with
**Choose Other Bio Blocks** under *Enrollment*.

**On an older SeverActions** (before 4.0.1) nothing is offered or applied, and
the libraries can still be imported by hand. Its import window takes **pasted
JSON text**, not a file: open
[relationships_bio_blocks.json](https://raw.githubusercontent.com/deadohiosky48/SkyrimNet-Relationships/main/library/relationships_bio_blocks.json)
or [arousal_bio_blocks.json](https://raw.githubusercontent.com/deadohiosky48/SkyrimNet-Relationships/main/library/arousal_bio_blocks.json)
in a browser, copy all of it, and paste it in. Copies also ship in the download
under `Docs\SkyrimNet Relationships\`. (This is not the repository's `docs`
folder; the libraries live in `library/`.)

## Configuration

Everything is tunable from SkyrimNet's settings page. A tier is 500 points and
Beloved is 2,500, and the defaults are calibrated so that nothing moves quickly.

**Bond Pace** is the setting most people will want. Very Slow, Slow, Normal,
Fast or Very Fast, under *Pacing* — roughly four times as long, twice, as-is,
half, or a quarter. No single award moves a bond more than one tier at any
pace, and a refusal, a breakup or a betrayal lands in the same place at every
pace. It multiplies what is earned in both directions, so on Slow a misstep
also costs less, and it never changes where a relationship can end up: only how
long the road is. Finer knobs
sit underneath it and all of them still work; this moves them together.

Notable knobs: how much conversation can move a bond in a day, how long between
moments where a relationship is allowed to be redefined, how long someone must
have been enrolled before romance can begin at all, whether personalities are
allowed to change over time and how much must have happened first.

Under *Seeding*, **Limit Seeds by Time Known** caps a newly enrolled person's
head start by how long you have actually known each other, read from the oldest
thing they remember about you. Met today or yesterday and they start as a
stranger, however eventful the day was; a week in, an acquaintance; a month, a
friend. Longer than that, or married, and the record alone decides. Nothing else
is affected: what happens once they are enrolled is earned at the usual pace,
and the Re-Read Hotkey will lift someone later once there is more history to
read. Turn it off if you would rather a single memorable day count for
everything.

If someone's points sit just short of Lover and do not move, they are waiting
for your answer: someone who has reached the point of asking is held below the
threshold until you answer. Everything held is returned in full the moment you
say yes.

**Language**, under *Enrollment*, sets the language Relationships speaks:
the dashboard, notices, the question and your answers, the bio blocks it gives
characters, and everything the model writes for you to read - why someone feels
as they do, their limit, what happened between you. *Game* follows Skyrim's own
language setting; or pick one of the eighteen SkyrimNet lists: English,
Arabic, Chinese, Czech, Dutch, French, German, Hebrew, Hindi, Hungarian,
Italian, Japanese, Korean, Polish, Portuguese, Russian, Spanish and Turkish.
Arabic and Hebrew turn the dashboard right to left. Changing it takes effect at
once; what was already written stays in the language it was written in until
it is written again.

The setting that matters most to whether the mod works at all is **LLM
Variant**, which chooses the model serving every background assessment this mod
makes. See [Diary entries, and which model sees what](docs/DIARY_AND_LLM_ROUTING.md)
for what to point it at and why — and for how SkyrimNet's automatic diary
entries work, since this mod leans on them harder than on anything else.

## Status

**Released.** Enrollment, authoring, conversational scoring, the romantic gate,
disposition drift, the consent prompt and the dashboard are all built and
confirmed in live play across more than a hundred characters. Marriage and
weddings came in 2.5, and are confirmed in play from the proposal to the
reception. Separation and divorce came in 2.7. Walking side by side is new in
2.8.

Known limitations, honestly:

- **Marrying more than once is a setting, for now.** A quest to earn Mara's
  exception may come in a later release; until then, **Marry More Than One
  Spouse** stands in for it.
- **A divorce settles only the marriage, for now.** Who keeps the house, where
  the children live and what anyone is owed are left to the two of you.
- **The painter frames what it can.** A wall or foliage close by can stand
  between the camera and the two of you, and in a kiss one face can be turned
  from it. Sit again for another; the card keeps the newest.
- **A wedding plan is written by a model.** What you agree with the planner is
  recorded by the model choosing actions, with a second reading of the
  conversation behind it, and once in a while something is still missed.
  Change it by hand on your betrothed's card.
- **No likes or dislikes, for now.** 2.0 removed Romantasy's, which were built on
  game statistics. They return in a later update, written in the mod's own terms
  and able to change over time.
- **A small background model can garble a sentence.** Each character's WHY and
  LIMIT are written by the model you point LLM Variant at; a small local model
  occasionally repeats a word. Re-authoring rewrites them.
- **The translations are drafts.** Every language but English was translated
  by machine and has not yet been read by a native speaker. Corrections are
  welcome as issues or comments; each is a single file under
  `SKSE/Plugins/SkyrimNet Relationships/l10n/`. Skyrim's own notice font may
  not draw every script, so a notice can show boxes where the dashboard shows
  the words.
- **Uninstalling does not fully reverse it.** What this mod writes lives in the
  save and its co-save. Removing the mod stops anything new from happening; it
  does not return a save to the state it was in before.

## Troubleshooting

Most repairs are in the game now: point at someone and use a hotkey, or open
their card on the dashboard and use the tools there.
The same tools are reachable through SkyrimNet's web API while the game is
running, for scripting or for someone nowhere near you: every call is a POST to
`http://127.0.0.1:8080/game-data?api=execute-quest-script-function`, and
`http://127.0.0.1:8080/game-data?api=nearby-actors` lists everyone loaded, with
their FormIDs.

**Nothing seems to be happening at all.** Check
`Data\SKSE\Plugins\SkyrimNet Relationships\logs\snrom.log`. A healthy log shows
follower sweeps, `Talk assessment sent`, and verdicts, each line stamped with
the time. If it is silent, the usual causes are that SkyrimNet cannot reach an
LLM backend, or that a model preset was applied in the SkyrimNet UI and dropped
this mod's `snrom_background` variant. The DLL keeps its own log as
`SkyrimNetRelationships.log` beside SKSE's logs, in
`My Games\Skyrim Special Edition\SKSE\`.

**Bonds feel slow.** Everything here is counted in game days, so a lowered
timescale stretches it: at timescale 10 a game day lasts 2.4 real hours instead
of 72 minutes, and the same day's worth of bond is spread over twice the real
time. Raise **Bond Pace** (Fast roughly matches the default at timescale 10;
Very Fast is there for lower). The log's load line says what your timescale
means and which pace would match it.

**"SkyrimNetRelationships.dll did not load."** Check that SKSE and Address
Library are installed for your game version, and that the DLL is in
`Data\SKSE\Plugins\`.

**"SkyrimNet is not loading Relationships' content."** Relationships needs
SkyrimNet 1.4 or newer. On a supported version, reinstalling this mod is the usual fix.

**They won't hear my petition again.** A jarl or priest who refused you, or put
you off, has set a wait, and it holds whoever you ask next. The notice says how
many game days are left.

**My save will not load after removing MARAS.** Install the MARAS Stub — see
*Moving from MARAS*.

**Something we agreed for the wedding was not written into the plan.** The
model deciding what was agreed occasionally misses one. Open your betrothed's
card and change that part of the plan by hand; it is made exactly as if it had
been agreed.

**My save will not load after removing Romantasy.** Install the Romantasy Stub —
see *Upgrading from 1.x*.

**Someone was enrolled who should not have been.** Open their card and use
**Remove from roster**, or by name, from anywhere. They will not be enrolled
again on their own - not by following you, nor by talking with you - until you
enroll them by hand:

```json
{"questEditorId":"SNRom_Quest","scriptName":"SNRom_Bridge",
 "functionName":"UnenrollByName","arguments":["Lydia"]}
```

**An authored character reads wrong.** Point at them and press the **Re-Author
Hotkey**, or use **Re-author their character** on their card's Developer tab. It writes their
character again from scratch, then puts back the ways they've changed through
play since 2.2 (anything that drifted before 2.2 wasn't recorded, so that part
is lost). There is no undo — the old one is written to the mod's log first, so
a mistaken press is legible afterwards. **Reach for this rather than
the re-read when the problem is the person, not the progress** — a devoted
companion who still refuses to share you, or whose stated reasons are about
someone they are not. Bio blocks you chose are kept unless you tick **Also
replace bio blocks you chose**: then every block in the tabs Relationships
picks from comes off first, yours included, and new ones are chosen. Blocks you
wrote yourself, or gave through a faction, can't be taken off that way; the
answer names them. By hand:

```json
{"questEditorId":"SNRom_Quest","scriptName":"SNRom_Bridge",
 "functionName":"ReauthorCharacter","arguments":["0x000A2C95"]}
```

**One trait is wrong and the rest are right.** Turn on the developer view and
use **Correct one trait** on their card's Developer tab. By hand: field 0 is intimacy (0 casual, 1 romantic, 2 guarded,
3 never), 1 is ardor (0–4), 2 is exclusivity (0–100), and all three arguments
are required:

```json
{"questEditorId":"SNRom_Quest","scriptName":"SNRom_Bridge",
 "functionName":"SetCharacterField","arguments":["0x000A2C95",2,60]}
```

**Someone you knew long before Relationships reads as a stranger.** SkyrimNet
keeps only so much: short meetings never become memories, and old ones get
deleted. Open their card and write **Your history with them** in a sentence or
two ("Beirand and I have been friends since his apprenticeship in Hammerfell").
Their record is read again at once, taking your words as fact, including how
long you have known each other, and they remember it when they talk to you.
It never makes them your lover or spouse on its own. Save it empty to clear it.

**Someone calls you something garbled or wrong.** Use **Forget what they call
you** on their card. They go back to having no saved name for you, as when they
were enrolled, until a conversation sets one again: tell them what to call you
and it sticks. By hand:

```json
{"questEditorId":"SNRom_Quest","scriptName":"SNRom_Bridge",
 "functionName":"ClearAddress","arguments":["0x000A2C95"]}
```

**Someone was read from a bio or a journal that was wrong, and you have since
fixed it.** Fix the material first — correct the bio, write the missing diary
entries, apply the blocks — then point at them and press the **Re-Read
Hotkey**, or use **Re-read their standing** on their card's Developer tab. You get a
notification that the read was sent and another with the answer a few seconds
later; every refusal says why. **It can raise someone but never lower them**:
the seed is a floor, so it cannot pay twice for the same history and cannot take
anything away. By hand:

```json
{"questEditorId":"SNRom_Quest","scriptName":"SNRom_Bridge",
 "functionName":"ReseedActor","arguments":["0x000A2C95"]}
```

**A new game remembers people from an old one.** Points, tiers, and everything
this mod decides about someone belong to one playthrough, and SkyrimNet keeps
its memories per playthrough too. Two things can still make a new game look
familiar:

- **On SeverActions before 4.0, bio blocks were shared by every save.** Blocks
  applied to someone in one playthrough were applied in every other, and this
  mod reads them; a Drawn To, Expression or Attachment block decides that trait
  outright. SeverActions 4.0 and later keep them per save. Remove a block in
  SeverActions if it doesn't belong in this playthrough.
- **A new game started before 1.8.1 could inherit an older playthrough's
  characters**, if it was the first save to run 1.4.1 or later. Give the
  playthrough a store of its own (nothing is deleted, and `AdoptLegacyStore`
  undoes it), then re-author anyone who still looks wrong:

  ```json
  {"questEditorId":"SNRom_Quest","scriptName":"SNRom_Bridge",
   "functionName":"StartFreshStore","arguments":[]}
  ```

## Credits

Built on [SkyrimNet](https://github.com/MinLL/SkyrimNet-GamePlugin)
by MinLL. The dashboard is hosted in Meridian UI by ColdSun, whose Romantasy
carried 1.x, in Magelight UI by Severause, or in Prisma UI. Their public API
headers are in this repository, unmodified, to build the DLL; none of their
programs ships with this mod.

The engagement ring and the braided wedding band are built from "Women's wedding
ring and engagement ring combo modder's resource" by ModdersResources (Nexus
Mods, Skyrim Special Edition, mod 60450), with vanilla's ring textures; the wide
band is our own. How they were made is in [tools/rings](tools/rings/README.md).

## For other mod authors

SKSE plugins can read each enrolled person's bond - tier, points, spark, the
player's answer, commitment, orientation, intimacy disposition and gate, when
they were first seen following, and from 2.2 their **standing**, the signed tier
from -3 (Enemy) to 5 - and be told when any of it changes. The header says what
each standing means for a mod that wants to act on it. Points can be negative
from 2.2; `tier` stays 0 to 5.
Copy [`SNRelationships_API.h`](native/include/SkyrimNetRelationships/SNRelationships_API.h)
into your project; the header says how to use it, and that file may be
shipped with your plugin.

From 2.7 a second version of the interface adds two reads, and leaves the first
as it was: what anyone is to the player, by family and marriage, and every date
the mod's calendar knows. All reads, the first version's included, are now safe
from any thread.

## License and permissions

**Source-available, not open source** — see [LICENSE](LICENSE) for the full text.

Freely permitted, no need to ask: use it, modify your own copy, and publish
patches, add-ons or translations that *require* this mod rather than containing
it. **Interoperating is expressly permitted and encouraged** — read its
StorageUtil keys, its SNRom_Bond and SNRom_Enmity faction ranks, call its decorators, render its
submodules, build a mod that depends on it. None of that needs permission.

Ask first for: redistributing it or a substantial part of it, publishing a
modified version, or including its files in a collection or modpack. Permission
is usually given quickly; the point is to keep one canonical version so users
are not split across divergent copies.

Not permitted: commercial use, or presenting the work as your own. Videos,
streams, guides and reviews are all fine, including monetized ones.

Covers this mod's own code and content only. Every mod it integrates with keeps
its own terms, and none is redistributed here.
