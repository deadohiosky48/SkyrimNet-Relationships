Scriptname SNRom_Bridge extends Quest
{ Relationships: SkyrimNet bonds, owned end to end.

  This script owns the bonds - points, tiers, enrollment, the consent gate -
  and everything SkyrimNet needs to read or move them, plus the disposition
  store the LLM authors into.

  ROMANTASY IS NOT A DEPENDENCY FROM 2.0 (design 8.1, 10). It is read once
  per save, if installed, by the points import (StartPointsImport), and never
  called otherwise: every Romantasy.* call in this file sits behind
  SNRom_RomantasyReadable, which is only ever set from Game.IsPluginInstalled.
  Papyrus cannot tell a missing native from a refusal, so an unguarded call
  would fail silently - grep for "Romantasy\." before adding one. }

; ---------------------------------------------------------------------------
; State
;
; DELIBERATELY ZERO PROPERTIES. Nothing here is ever set in the Creation Kit -
; SNRom_Bond is resolved at runtime from our own plugin, and the rest are
; constants. Declaring them as properties gave CK a property list to
; enumerate when saving the quest, for no benefit. A script with no properties
; is the least CK has to chew on, and there is nothing for a user to leave
; unfilled.
; ---------------------------------------------------------------------------
; SNRom_Bond, SNRom_Integration.esl 0xD63: membership is enrollment, the rank
; is the tier (0-5). The successor to ROM_RomanceLevel, for everything that
; reads bond state without Papyrus: action eligibility, the optional Baka
; tier gates, vanilla conditions and native plugins (design 6.6 a, 8.1).
Faction  _bond
; SNRom_Enmity, SNRom_Integration.esl 0xD64 (2.2, WP-N): the negative tiers, as
; rank 1 Disliked, 2 Resentful, 3 Enemy; not a member at tier 0 or above.
; SNRom_Bond's rank cannot carry them: in Skyrim rank -1 means "not in the
; faction", and SNRom_Bond membership is enrollment. So SNRom_Bond stays 0-5
; (0 for anyone at or below Stranger) and its readers never see a value they
; were not promised. None with an ESL older than 2.2: the tiers still work,
; only this faction is not written.
Faction  _enmity
; THE DASHBOARD'S VIEW OF THIS SESSION (SkyrimNetRelationships.dll, natives v3).
; Cached by ArmDashboard at every bootstrap, and the store pair again by the two
; store repairs, because the refresh handler must not call SkyrimNet's API: the
; dashboard pauses the game, and SkyrimNet has been seen refusing VM calls while
; it is paused. See OnDashboardRefresh.
Int      _dashNatives       ; SNRom_Native.Version(); 0 without the DLL, or one too old
String   _dashStore         ; StoreFile()
String   _dashPlaythrough   ; PlaythroughId()
Int      _dashKinGuard      ; SNRom_Decorators.KinGuardOn(), as 1 or 0
Bool     _dashMaras         ; MarasPresent(), for the refresh's batch fetch
Bool     _dashSever         ; SeverActionsPresent(), the same
; A FULL REFRESH HAS ANSWERED THIS SESSION, so the DLL holds everyone's text and
; the functions that write it push the change. Bootstrap clears it: the DLL
; clears its model whenever a save loads.
Bool     _dashText
; THE ONE-TIME POINTS IMPORT IS RUNNING (OnImportPoints). Not saved as True in
; any way that matters: a save made mid-import resumes it, and the per-actor
; stamps skip whoever is already done.
Bool     _importing
; WHO CAN OBSERVE THE PLAYER THIS TICK (Observers): the enrolled characters
; near them, taken once at the top of OnUpdateGameTime. The assessors and the
; per-actor housekeeping pick from these, not from the whole roster.
Actor[]  _observers
Int      _seq
; HAS OUR CONTENT LAYER LOADED? 0 not looked yet, 1 present, 2 missing. Reset to
; 0 by Bootstrap so the answer is reported once per session and again every load
; until it is fixed. See CheckContentLoaded.
Int      _contentSeen
Float    _lastBootstrap
String[] _ledgerBuf
Int      _ledgerCount
Bool     _ready

Int Function LOG_ERROR() Global
    Return 1
EndFunction
Int Function LOG_WARN() Global
    Return 2
EndFunction
Int Function LOG_INFO() Global
    Return 3
EndFunction
Int Function LOG_DEBUG() Global
    Return 4
EndFunction

Float Function PaceMultiplier() Global
    { The one lever, resolved from the named speed the player picked.

      FIVE SPEEDS FROM 2.4. 1.1.2 shipped half, normal and double as a first
      cut, to be widened once they had been felt. A player at timescale 10
      found Fast not fast enough: his game day lasts twice as long in real
      time, and everything here is counted in game days. Very Slow and Very
      Fast are a quarter and four times. Timescale is deliberately NOT read
      into this: game time is the story's clock, and the player chooses how
      long a bond should take in it (TimeScaleNote logs what theirs means).

      NAMED SPEEDS, NOT A NUMBER. Players understand "relationships take about
      twice as long"; nobody understands 0.5. The select carries the words and
      this maps them, so the mapping can be retuned without retraining anyone.

      Unknown or empty means Normal. A typo in a config file must not silently
      stop a relationship from moving. }
    String w = SNRom_Decorators.Upper(SNRom_Decorators.Trim( \
        SkyrimNetApi.GetConfigString(CFG(), "bondPace", "Normal")))
    If w == "SLOW"
        Return 0.5
    ElseIf w == "FAST"
        Return 2.0
    ElseIf w == "VERY SLOW"
        Return 0.25
    ElseIf w == "VERY FAST"
        Return 4.0
    EndIf
    Return 1.0
EndFunction

String Function TimeScaleNote() Global
    { What the player's timescale means for pacing, for the load log (2.4).

      Everything here counts game days: the daily conversation budget, the talk
      cooldown, spark tenure. At the default timescale (20) a game day is 72
      real minutes; at 10 it is 2.4 hours, so the same budget is spread over
      twice the real time and bonds feel half as fast. Pace is never adjusted
      for this - game time is the story's clock - but the log says so, and
      which Bond Pace would roughly restore the default's real-time feel.
      TimeScale is Skyrim.esm's global 0x3A, read live: other mods change it. }
    GlobalVariable ts = Game.GetForm(0x0000003A) as GlobalVariable
    If ts == None || ts.GetValue() <= 0.0
        Return "Timescale unreadable - pacing notes skipped."
    EndIf
    Float v = ts.GetValue()
    Float dayMinutes = 1440.0 / v
    String feel = "Normal"
    Float ratio = 20.0 / v
    If ratio >= 3.0
        feel = "Very Fast"
    ElseIf ratio >= 1.5
        feel = "Fast"
    ElseIf ratio <= 0.35
        feel = "Very Slow"
    ElseIf ratio <= 0.7
        feel = "Slow"
    EndIf
    String note = "TimeScale " + (v as Int) + ": a game day is " + (dayMinutes as Int) + \
        " real minutes (72 at the default 20). Bond Pace is " + \
        SkyrimNetApi.GetConfigString(CFG(), "bondPace", "Normal") + "."
    If feel != "Normal"
        note = note + " Bond Pace " + feel + " would roughly match the default's real-time pace."
    EndIf
    Return note
EndFunction

Int Function ONE_TIER() Global
    { The most any single award may move a bond, at any pace (2.4). }
    Return 500
EndFunction

Int Function ScaleBudget(Int aiPoints) Global
    { The pace multiplier on a BUDGET - the daily conversation cap - rather
      than an award. Kept apart from ScaleAward from 2.4, because an award is
      held to one tier and a budget must not be: Very Fast's day is 800. }
    Return (aiPoints * PaceMultiplier()) as Int
EndFunction

Int Function ScaleAward(Int aiPoints) Global
    { THE ONLY PLACE THE PACE MULTIPLIER IS APPLIED. Points leave this mod
      through ten separate Romantasy calls and seven of them are earnings, so the
      arithmetic lives here once and each site says for itself whether it is an
      earning or a transfer. A wrapper around ModifyPoints was the other option
      and was rejected: it would need telling which kind it was anyway, and two
      near-identical wrappers hide the distinction that actually matters.

      NEVER CALL THIS ON A TRANSFER. HoldShortOfLover banks an award short of
      Lover; AcceptRomance returns the banked amount in full.
      Scale either and points evaporate - claw back 200, hand back 50 - and the
      player watched those points accrue and was promised them back. Seeding is
      excluded too: "Prior history together" describes a relationship that
      existed before this mod was installed, and a slow setting has no business
      retroactively shrinking someone's past.

      THE FLOOR IS THE WHOLE POINT AT THE SLOW END. Points are Ints, so at 0.25x
      a SMALL award of 10 becomes 2 and an award of 1 becomes 0 - the axis stops
      registering entirely and the player learns their behaviour does not matter.
      Any non-zero award stays non-zero and keeps its sign. Better to move the
      needle by one than not at all; that is the entire reason this exists.

      ONE TIER AT MOST, AT ANY PACE (2.4, the author's call). Very Fast makes a
      LANDMARK 1400, and landmarks skip the daily budget: one conversation would
      jump nearly three tiers. No single award moves more than ONE_TIER. At Slow
      and Normal nothing reaches it; Fast's landmark is trimmed from 700. }
    If aiPoints == 0
        Return 0
    EndIf
    Float mult = PaceMultiplier()
    If mult == 1.0
        Return aiPoints
    EndIf
    Int scaled = (aiPoints * mult) as Int
    If scaled == 0
        If aiPoints > 0
            Return 1
        EndIf
        Return -1
    EndIf
    If scaled > ONE_TIER()
        Return ONE_TIER()
    ElseIf scaled < -ONE_TIER()
        Return -ONE_TIER()
    EndIf
    Return scaled
EndFunction
String Function CFG() Global
    { SkyrimNet namespaces plugin manifests as "Plugin_<plugin name>" - see
      /config?api=list, which shows "Plugin_SeverActions" and
      "Plugin_SkyrimNet Relationships". Reading from "game" silently returns the
      caller's default for every key, so the manifest renders in the dashboard
      and changes nothing. }
    Return "Plugin_SkyrimNet Relationships"
EndFunction

String Function LedgerPath() Global
    Return "Data/SKSE/Plugins/SkyrimNet Relationships/logs/ledger.jsonl"
EndFunction

String Function NL() Global
    { Papyrus string literals support no escape sequences - NL() is a
      literal backslash-n. Build the newline from its char code. }
    Return StringUtil.AsChar(10)
EndFunction

String Function DiagPath() Global
    Return "Data/SKSE/Plugins/SkyrimNet Relationships/logs/snrom.log"
EndFunction

; ===========================================================================
; Lifecycle
; ===========================================================================

Event OnInit()
    Bootstrap()
EndEvent

Function Bootstrap(Bool abForce = False)
    { Called from OnInit and from the player alias on every game load.
      Everything here MUST be idempotent - decorator and ModEvent
      registrations do not survive a save/load and must be re-established.

      Debounced: quest OnInit, alias OnInit and OnPlayerLoadGame all fire
      within moments of each other, so this ran four times per load and
      quadrupled every log line for no benefit.

      abForce bypasses the debounce entirely and is passed by
      OnPlayerLoadGame, the one event that unambiguously means "new session".
      The debounce is a REAL-TIME window compared against a value persisted in
      the save, and real time cannot tell sessions apart: load a save at a
      similar point in the launch as last time and the delta falls inside the
      window, skipping bootstrap on a fresh session. That silently cost an
      entire play session's spark timer - RegisterForSingleUpdateGameTime is
      inside the skipped region, and a single-update registration that is
      never made simply never fires. Nothing errored; the feature was just
      absent. }
    Float now = Utility.GetCurrentRealTime()
    If abForce
        _lastBootstrap = 0.0
        ; A save made while a yes was being asked about must not hold that
        ; person's next yes back (AgreeToMarry's one-question guard).
        _agreeAsking = None
        ; A save made while an answer was being applied: that handler is gone.
        _authorApplying = False
        ResumeLostAuthoring()
    EndIf
    ; The `now >= _lastBootstrap` term is load-bearing, not defensive noise.
    ; GetCurrentRealTime counts from GAME LAUNCH and resets every restart, but
    ; _lastBootstrap is a script variable and PERSISTS in the save. Load a save
    ; faster than you did last session and the delta goes NEGATIVE, which
    ; satisfies "< 5.0" and silently skipped the whole bootstrap - no
    ; decorators, no ModEvents, no log line, on the one path that exists
    ; precisely because those do not survive a save/load. Intermittent and
    ; timing-dependent, so it looked like nothing at all. A negative delta
    ; means "new game session", which is exactly when we MUST run.
    If _lastBootstrap > 0.0 && now >= _lastBootstrap && (now - _lastBootstrap) < 5.0
        Return
    EndIf
    _lastBootstrap = now
    ; SESSION COUNTER, not a boolean. The marriage reconciliation needs to know
    ; whether it has checked a GIVEN ACTOR this session, and StorageUtil values
    ; persist in the save, so there is nothing per-actor that resets on its own.
    ; Incrementing one None-scoped Int here makes every actor's stored marker
    ; stale at once, which is the reset - and it costs one write per load rather
    ; than a walk over the roster clearing flags.
    StorageUtil.SetIntValue(None, "SNRom_SessionId", \
        StorageUtil.GetIntValue(None, "SNRom_SessionId", 0) + 1)
    _ledgerBuf = new String[32]
    _ledgerCount = 0

    ; Register FIRST, unconditionally. If our plugin is missing the decorators
    ; must still exist, or every prompt referencing them errors out instead of
    ; rendering "not enrolled". Degrade quietly, never disappear.
    ; BEFORE ANYTHING TOUCHES THE STORE. StoreFile() reads the save id, so a
    ; decorator or a sweep that ran first would read and write the previous
    ; playthrough's file. Same ordering constraint Kinship documents.
    EnsureSaveId()
    WriteStorePointer()

    RegisterDecorators()
    RegisterEvents()
    ; Same place, same reason: the dashboard needs nothing from the gate. Once
    ; per bootstrap; the DLL watches the saved settings itself after that.
    ; The DLL cleared its read model when this save began loading, so it holds
    ; no text until the next full refresh answers, and the writers stop pushing.
    _dashText = False
    ArmDashboard()

    ; OUR OWN PLUGIN'S BOND FACTION is the one thing the mod cannot run
    ; without; Romantasy is no longer required (design 8.1: "_ready must stop
    ; meaning 'Romantasy resolved'").
    _bond = ResolveBondFaction()
    If _bond == None
        _ready = False
        Diag(LOG_ERROR(), "SNRom_Bond unresolved - SNRom_Integration.esl (or .esp) is missing or older than " + \
            "these scripts. Integration inert.")
        Return
    EndIf

    _enmity = ResolveEnmityFaction()
    If _enmity == None
        Diag(LOG_WARN(), "SNRom_Enmity unresolved - SNRom_Integration.esl (or .esp) is older than these scripts. " + \
            "Negative tiers still work; only the faction that publishes them is not written.")
    EndIf

    _ready = True
    ; THE POINTS ARE OURS. A save that has not been brought over yet is, once,
    ; on its own stack: from Romantasy if it is installed, from nothing if it
    ; is not. Until someone is reached, PointsOf reads Romantasy's number for
    ; them where it can. Before anything below reads a point.
    ;
    ; _importing is cleared first: a save made mid-import carries it as True,
    ; and if that stack is not resumed the import would never run again. Two
    ; running at once is harmless - each actor's stamp is checked before it is
    ; written.
    _importing = False
    StartPointsImport()
    ; WHICH SKYRIMNET WE ARE RUNNING AGAINST, logged every session.
    ;
    ; Beta 25 moved content into a plugin library and stopped reading the old
    ; folders, so from here on there are two possible layouts and only one of
    ; them is live on any given install. This line plus the one from
    ; CheckContentLoaded is what turns "my companions have gone blank" into a
    ; readable bug report - without it, the two failures are indistinguishable.
    Diag(LOG_INFO(), "SkyrimNet build " + SkyrimNetApi.GetBuildVersion() + \
        " (" + SkyrimNetApi.GetBuildType() + ")")
    ; ASKED AGAIN THIS SESSION. Not a latch that outlives the problem: Bootstrap
    ; runs on every load, so a player who fixes their install is told it is fixed,
    ; and one who does not is reminded.
    _contentSeen = 0
    ; AND ASKED RIGHT NOW, not only on the tick. See CheckContentLoaded for why
    ; a "no" here is not yet an answer.
    CheckContentLoaded()
    ; ONE-TIME WARNING: SEVERACTIONS' INTIMACY & CONSENT SECTION.
    ;
    ; SeverActions 3.9.10 renders its own receptivity stance into every NPC bio
    ; from an assessor that states outright "Do NOT derive desire from
    ; friendship, trust, or relationship rank", where a single welcomed evening
    ; can reach "willing". This mod's model is earned tier. Two contradictory
    ; sets of instructions in one bio reads to the player as an NPC that cannot
    ; make up its mind.
    ;
    ; IT SHIPS ENABLED - IntimateHistoryEnabled defaults to true - and it does
    ; not skip followers, so anyone running both mods has the conflict and no
    ; reason to suspect it. That is the whole reason this is a MessageBox and
    ; not a Diag line: the people affected are exactly the people not reading
    ; the log.
    ;
    ; DELIBERATELY NOT READING THEIR SETTING, so this fires even for users who
    ; have already turned it off. Reading it means a compile-time reference to
    ; SeverActions_FollowerManager and a hard build coupling to their releases,
    ; to save one dismissible box once per save. Their toggle is also mirrored
    ; into a native settings store, so the Papyrus property is not reliably the
    ; live value anyway.
    ;
    ; Once per save, not once per install: a new playthrough is exactly when
    ; someone would want reminding, and the flag rolling back with a reload is
    ; the harmless direction for a warning.
    ; NO SEVERACTIONS WARNING HERE ANY MORE, and the reason is worth keeping.
    ; 1.0.4 popped a MessageBox telling the player to disable SeverActions'
    ; Intimacy & Consent section, because it shipped enabled and contradicted
    ; this mod's pacing. Sever fixed it at the source in 3.9.11:
    ; IntimacyGate::DetectExternalRomance looks for SNRom_Integration.esl by
    ; name and stands the whole layer down - blurb, stance decorator AND the
    ; assessments, so it stops spending LLM calls too. A player can revert that
    ; deliberately in his settings, and if they do, our bio block still
    ; countermands because it is gated on HIS intimacySurfaced flag rather than
    ; on the plugin being present. So the override survives and the nag does not.
    ;
    ; Warning about a conflict another author has already fixed is how a mod
    ; teaches players to dismiss its warnings.
    ; Arm the tick. Safe to call on every bootstrap - a single-update
    ; registration simply replaces any prior one rather than stacking.
    ;
    ; Armed on the ASSESSMENT cadence, which reads a follower count cached in the
    ; co-save, so the first tick of a session already knows how large the party
    ; was when it ended. SweepFollowers runs at the end of this function and
    ; refreshes it before the tick after that.
    RegisterForSingleUpdateGameTime(AssessIntervalHours())
    Diag(LOG_INFO(), "Writing for the player in " + TextLanguageName() + \
        " (game language '" + Utility.GetINIString("sLanguage:General") + "').")
    Diag(LOG_INFO(), "Bridge ready. SNRom_Bond resolved. Assessing every " + \
        AssessIntervalHours() + "h, housekeeping every " + SparkIntervalHours() + "h.")
    Diag(LOG_INFO(), TimeScaleNote())
    Diag(LOG_INFO(), "Following is decided by " + FollowerFrameworkWords() + ".")
    ; Catch up immediately rather than waiting a game hour or two. This is the
    ; path that finds followers SeverActions never announces.
    SweepFollowers()
    ; Join dates for bonds from before they were kept (2.7), once each.
    NoteJoinDatesAbout()
    ; Our bio block libraries, and the player's blocks read back into the
    ; character (2.1, WP-B). Last, so nothing above waits on the roster walk.
    BioBlocksOnLoad()
    ; The read API (2.1, WP-A): everyone, after the block walk has settled
    ; their traits.
    ApiPublishAll()
EndFunction

String Function OurPlugin() Global
    { OUR PLUGIN, AS AN .esl OR A LIGHT-FLAGGED .esp (2.5; the author,
      2026-10-25). The same file either way, with the same FormIDs, chosen in
      the installer. An .esl always loads among the masters, ahead of every
      .esp, so adding one moves every light-flagged .esp after it down a slot;
      on a large load order that broke a save for a mod that does not follow
      its saved forms (Schlongs of Skyrim on 1.5.97). The .esp can be placed
      last, where it moves nothing. The DLL's twin is native/src/OurPlugin.h. }
    If Game.IsPluginInstalled("SNRom_Integration.esl")
        Return "SNRom_Integration.esl"
    EndIf
    Return "SNRom_Integration.esp"
EndFunction

Faction Function ResolveBondFaction() Global
    { SNRom_Bond, from our own ESL by its plugin-local FormID; SKSE handles
      the ESL indirection, as it did for ROM_RomanceLevel for a year. }
    Return Game.GetFormFromFile(0x00000D63, OurPlugin()) as Faction
EndFunction

Faction Function ResolveEnmityFaction() Global
    { SNRom_Enmity (2.2), beside SNRom_Bond in our own ESL. }
    Return Game.GetFormFromFile(0x00000D64, OurPlugin()) as Faction
EndFunction

Faction Function RomantasyFaction() Global
    { ROM_RomanceLevel, or None when Romantasy is not installed or only a stub
      of its plugin is. Read by the release in MoveToBondFaction, and by
      StartPointsImport as the test that Romantasy is really there; nothing is
      put into it any more. }
    If !Game.IsPluginInstalled("CS_Romantasy.esp")
        Return None
    EndIf
    Return Game.GetFormFromFile(0x00000800, "CS_Romantasy.esp") as Faction
EndFunction

Function RegisterEvents()
    ; ROMANTASY'S EVENTS ARE NO LONGER HEARD (design 10, phase 3: "Stop
    ; subscribing to passive deeds. Stop listening to Romantasy_OnLevelChanged").
    ; Registrations are saved with the script, so a save from 1.x still holds
    ; them: unregistered explicitly, once per load, which is harmless when
    ; there is nothing to remove.
    UnregisterForModEvent("Romantasy_OnLevelChanged")
    UnregisterForModEvent("Romantasy_OnPreference")
    ; 1.x's re-read and re-author keys were RegisterForKey, saved with the
    ; script the same way; the DLL has the keys from 2.0.
    UnregisterForAllKeys()
    RegisterForModEvent("SNRom_Hotkey", "OnHotkey")
    ; SeverActions' native watcher fires this ~1s after ANY mod or vanilla
    ; dialogue calls SetPlayerTeammate(true) on an untracked actor - which is
    ; the only reliable "became a follower" signal available. Vanilla Skyrim
    ; has no such event and Papyrus cannot enumerate teammates.
    ;
    ; SOFT dependency: without SeverActions this simply never fires and
    ; nobody auto-enrolls. Nothing errors, and BeginSpark still works. See
    ; the note in AutoEnroll about what a standalone fallback would cost.
    RegisterForModEvent("SeverActions_NewTeammateDetected", "OnNewTeammate")
    ; MARAS owns the marriage state machine and ANNOUNCES changes. We read that
    ; state in six places and never listened for it changing, so a marriage that
    ; happened - or became visible - after an actor was seeded reached us never.
    ; The seed stamps SNRom_Seeded and the sweep then skips that actor forever,
    ; so a missed marriage was permanent rather than eventually-consistent.
    ; Signature is the standard SKSE shape, documented in MARAS.psc:585:
    ;   (String eventName, String status, Float statusEnum, Form npc)
    RegisterForModEvent("maras_status_changed", "OnMarasStatusChanged")
    RegisterForModEvent("SNRom_MarriageChanged", "OnMarriageChanged")
    RegisterForModEvent("SNRom_CeremonyEnded", "OnCeremonyEnded")
    RegisterForModEvent("SNRom_CeremonyCue", "OnCeremonyCue")
    RegisterForModEvent("SNRom_CeremonyKiss", "OnCeremonyKiss")
    RegisterForModEvent("SNRom_CeremonyMarried", "OnCeremonyMarried")
    RegisterForModEvent("SNRom_CeremonyRings", "OnCeremonyRings")
    RegisterForModEvent("SNRom_CeremonyYourTurn", "OnCeremonyYourTurn")
    ; A wedding is never carried across a load; neither is its hold.
    ReleaseWeddingHold()
    ; WHO RUNS MARRIAGE: MARAS until its marriages are imported, then ours,
    ; with MARAS silenced while it remains installed.
    ; The natives' version is asked directly: _dashNatives is set later in the
    ; bootstrap (ArmDashboard), so a check on it here never passed, and the
    ; DLL went on believing MARAS ran marriage after the import (wpm35).
    ; Stored here too, not only in ArmDashboard: MarasPresent reads it, and on
    ; the first load after an upgrade it would otherwise still hold the old
    ; DLL's version, and an empty TT_MARAS.esp would pass for MARAS.
    Int nativesNow = SNRom_Native.Version()
    StorageUtil.SetIntValue(None, "SNRom_NativesV", nativesNow)
    ; HELD FROM SEVERACTIONS (2.7, W1): the wedding was let go above, by the
    ; natives' version the save remembered; whoever is still held and is not
    ; on their way to a wedding, or at its reception, is let go now. A hold is
    ; kept in SeverActions' save, so one forgotten would never end.
    If nativesNow >= 44
        If _weddingGoers.Length > 0
            SNRom_Native.WeddingSAHoldSweep(_weddingGoers)
        Else
            Actor[] nobody = new Actor[1]
            SNRom_Native.WeddingSAHoldSweep(nobody)
        EndIf
    EndIf
    If nativesNow >= 28
        SNRom_Native.SetMarasOwns(MarriageStandsAside())
    EndIf
    If MarriageStandsAside()
        StandAsideForMaras()
    ElseIf MarasPresent()
        SilenceMaras()
        ; MARAS registers its actions from its own load handler, after ours
        ; (TTM_PlayerScript.OnPlayerLoadGame; "0 set aside" in wpm35): again
        ; once it has, on a stack of its own.
        RegisterForModEvent("SNRom_SilenceMarasLater", "OnSilenceMarasLater")
        SendModEvent("SNRom_SilenceMarasLater")
    EndIf
    ; MARAS REMOVED BEFORE THE IMPORT (2026-11-02): its plugin's name is here,
    ; as the stub, but MARAS is not, and nothing was brought over. Only MARAS
    ; itself can be imported from, so the way back is to reinstall it for one
    ; load, import, and remove it again. Said once a playthrough.
    If !MarasPresent() && Game.IsPluginInstalled("TT_MARAS.esp") && \
       StorageUtil.GetIntValue(None, "SNRom_MarasImported", 0) != 1 && \
       StorageUtil.GetIntValue(None, "SNRom_MarasGoneSaid", 0) != 1
        StorageUtil.SetIntValue(None, "SNRom_MarasGoneSaid", 1)
        Diag(LOG_WARN(), "TT_MARAS.esp is here but MARAS is not (a stub), and its marriages were never imported. " + \
            "To keep them: reinstall MARAS, import from the dashboard's Playthrough repairs, then remove it again.")
        Say(Tr("maras.goneBeforeImport", "MARAS was removed before Relationships imported from it. If you married there, reinstall MARAS to bring those marriages over."))
    EndIf
    ; Build B (M4w): the planned wedding's day (WeddingPlan.h).
    RegisterForModEvent("SNRom_WeddingDay", "OnWeddingDay")
    RegisterForModEvent("SNRom_WeddingBegin", "OnWeddingBegin")
    RegisterForModEvent("SNRom_WeddingMissed", "OnWeddingMissed")
    RegisterForModEvent("SNRom_WeddingLapsed", "OnWeddingLapsed")
    ; wpm61: each one setting out for their mark, and called back.
    RegisterForModEvent("SNRom_WeddingGo", "OnWeddingGo")
    RegisterForModEvent("SNRom_WeddingRecall", "OnWeddingRecall")
    ; wpm65: each one come to their place when it began.
    RegisterForModEvent("SNRom_WeddingInPlace", "OnWeddingInPlace")
    ; wpm85: the planner heard (PlanJudge.h), judged with the ceremony's variant.
    RegisterForModEvent("SNRom_PlanHeard", "OnPlanHeard")
    If nativesNow >= 37
        SNRom_Native.PlanJudgeStart(VariantName())
    EndIf
    ; SkyrimNetRelationships.dll asks for the roster every time the dashboard
    ; opens (OnDashboardRefresh). Without the DLL it never fires, and this costs
    ; nothing.
    RegisterForModEvent("SNRom_DashboardRefresh", "OnDashboardRefresh")
    ; And sends the page's actions here (OnDashboardAction), the same way.
    RegisterForModEvent("SNRom_DashboardAction", "OnDashboardAction")
    ; The one-time points import runs on its own stack (StartPointsImport).
    RegisterForModEvent("SNRom_ImportPoints", "OnImportPoints")
    ; 2.2: any mod can ask for someone's conversation check now (AssessSoon).
    RegisterForModEvent("SNRom_AssessSoon", "OnAssessSoonEvent")
    ; 2.2: SeverActions says when a bio block is applied or taken off (Bio API
    ; v2). Registering needs nothing from SeverActions.
    RegisterForModEvent("SeverActions_BioBlockChanged", "OnSABioChanged")
    ; A held tier notice the player can now see (AnnounceTier, Notices.h).
    RegisterForModEvent("SNRom_ShowNotice", "OnShowNotice")
    ; 2.8: a child of the player's grew up into another body (GrownUp.h).
    RegisterForModEvent("SNRom_BondMoves", "OnBondMoves")
    ; 2.8: a walk is over by itself (Walk.h).
    RegisterForModEvent("SNRom_WalkOver", "OnWalkOver")
    RegisterForModEvent("SNRom_WalkStandUp", "OnWalkStandUp")
    RegisterForModEvent("SNRom_WalkFreeAgain", "OnWalkFreeAgain")
    ResumeWalk()
EndFunction

; NOTE: there is deliberately no decorator self-test. Mod-added decorators
; only resolve for the current speaker or target, so calling one via
; ParseString from a quest script CANNOT work - it returns null and SkyrimNet
; throws "json.exception.type_error.302 type must be number, but is null".
; A diagnostic that always fails is worse than none. The real check is a
; rendered prompt in openrouter_input.log.
Function RegisterDecorators()
    { RegisterDecorator returns a status int. Ignoring it was how four silent
      registration failures went unnoticed - log every one. }
    ; ONLY WHAT A TEMPLATE READS. romance_is_enrolled and romance_can_begin
    ; were registered for the old RomanceBeginSpark gate, which moved to a
    ; background call and native eligibility rules long ago - nothing has read
    ; either since, yet SkyrimNet evaluated each ~327 times a session. Under
    ; Beta 25 every registered Papyrus decorator is also something the cache
    ; must warm, so dead ones compete with the two that matter. Unregistered
    ; 2026-09-27; IsEnrolled and CanBegin themselves stay, as plain functions.
    ;
    ; NATIVE FIRST (2.4, natives 14). A Papyrus decorator cannot run while the
    ; game is paused, and SkyrimNet builds a dialogue prompt with the dialogue
    ; menu open: an uncached get_romance came back empty and the whole bond
    ; section went with it - in up to a third of conversations with enrolled
    ; people (2026-10-16). The DLL registers both at kDataLoaded and answers
    ; from the read model (native/src/Decorators.h). These are registered only
    ; without a DLL that can; the functions stay for the display check.
    ;
    ; NOT ON DecoratorsNative (2.6). A player's log showed SkyrimNet refusing
    ; both Papyrus registrations because "a native decorator with this name
    ; already exists": the DLL's were in place, yet this fallback ran. Asking
    ; whether the DLL's registration reported success is the wrong question -
    ; SkyrimNet keeps a native decorator whatever it answered, and a Papyrus
    ; one can never replace it. Every SkyrimNet this release supports takes
    ; native decorators, so a DLL of natives 14 or later registers them, and
    ; Papyrus never does. A refusal is logged, not papered over.
    If DashboardDllPresent() && SNRom_Native.Version() >= 14
        If SNRom_Native.DecoratorsNative()
            Diag(LOG_INFO(), "Decorators: get_romance and romance_physical_ok are answered natively, so they " + \
                "work while the game is paused.")
        Else
            Diag(LOG_WARN(), "Decorators: the DLL did not report get_romance and romance_physical_ok as " + \
                "registered. SkyrimNetRelationships.log says why ('Decorators: native get_romance ...'). " + \
                "They are not registered from Papyrus as well: SkyrimNet refuses a second registration of a native name.")
        EndIf
        Return
    EndIf
    Int c = SkyrimNetApi.RegisterDecorator("romance_physical_ok", "SNRom_Decorators", "PhysicalOk")
    Int e = SkyrimNetApi.RegisterDecorator("get_romance",         "SNRom_Decorators", "GetRomance")
    Diag(LOG_INFO(), "RegisterDecorator rc: physical_ok=" + c + " get_romance=" + e)
EndFunction

; ===========================================================================
; Actions (called by SkyrimNet YAML via questEditorId/scriptName/function)
; ===========================================================================

Function BeginSpark(Actor akActor, String asReason)
    { RomanceBeginSpark. Enrollment. }
    If !_ready || akActor == None
        Return
    EndIf
    If IsEnrolled(akActor)
        Diag(LOG_WARN(), "BeginSpark on already-enrolled " + akActor.GetDisplayName())
        Return
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_NoAutoEnroll", 0) == 1
        Diag(LOG_INFO(), "BeginSpark declined for " + akActor.GetDisplayName() + \
            " - the player unenrolled them, so they are enrolled only by hand.")
        Return
    EndIf
    String blockedBy = BlockedFaction(akActor)
    If blockedBy != ""
        Diag(LOG_INFO(), "BeginSpark declined for " + akActor.GetDisplayName() + \
            " - they belong to " + blockedBy + ", a faction never enrolled, so they are enrolled only by hand.")
        Return
    EndIf
    ; Eligibility YAML can only use NATIVE decorators (see the note in
    ; RomanceBeginSpark.yaml), so the real gate lives here. Belt and braces:
    ; the model cannot route past a Papyrus check.
    If SNRom_Decorators.CanBegin(akActor) != "true"
        Diag(LOG_INFO(), "BeginSpark declined for " + akActor.GetDisplayName() +             " - not receptive, orientation mismatch, or already enrolled.")
        Return
    EndIf
    ; TENURE, AS THE BACKGROUND SPARK CHECK HAS IT (2.4, WP-S). Silana was
    ; enrolled and sparked six game minutes after she was recruited, while the
    ; background check waits sparkMinDaysEnrolled. BeginSpark only ever fires
    ; for someone not yet enrolled, so tenure has to come from history: time
    ; known, from every source. Too soon, and the person is enrolled as anyone
    ; else is - platonic, seeded, observed - and the spark check decides once
    ; the time is there. Too soon is NO_RECORD, or SkyrimNet's database proving
    ; everything between them is at most sparkMinDaysEnrolled old (TimeKnown;
    ; only once DB_WINDOWS_TRUSTED). Unproven or long-known history sparks as before.
    String known = TimeKnown(akActor, "a spark begun in conversation")
    Float minDays = SkyrimNetApi.GetConfigFloat(CFG(), "sparkMinDaysEnrolled", 0.25)
    Bool proven = known == "TODAY_OR_YESTERDAY" || known == "DAYS" || known == "WEEKS"
    If known == "NO_RECORD" || (proven && _knownDays <= minDays)
        Diag(LOG_INFO(), "BeginSpark for " + akActor.GetDisplayName() + " held to an ordinary enrollment: " + \
            "known at most " + Days1(_knownDays) + " game days (" + known + "), within the " + minDays + \
            " the spark check waits. It decides once that time has passed.")
        EnrollNow(akActor, "Enrolled (a spark was asked for too soon):")
        Return
    EndIf

    StorageUtil.SetIntValue(akActor, "SNRom_Enrolled", 1)
    ApiTouch(akActor)
    JoinBondFaction(akActor)
    StorageUtil.SetFloatValue(akActor, "SNRom_EnrolledAt", Utility.GetCurrentGameTime())
    NoteJoined(akActor)
    ; BeginSpark IS the spark - this is what puts her on the romantic ladder in
    ; 0330_relationships_bond rather than the platonic one. Once followers
    ; auto-enroll, enrollment alone will stop meaning anything about romance
    ; and this flag becomes the only thing that does.
    StorageUtil.SetIntValue(akActor, "SNRom_Sparked", 1)
    ApiTouch(akActor)
    ; Roster membership is what ResolveFromBase matches against, so an NPC
    ; enrolled through BeginSpark rather than AutoEnroll must be on it too -
    ; otherwise her passive scoring falls back to the fragile name lookup.
    StorageUtil.FormListAdd(None, "SNRom_Roster", akActor, False)

    ; Authored beats land immediately regardless of the load-time constraint,
    ; so the bond is never sitting at a bare zero after a real moment.
    ApplyDepth(akActor, ScaleAward(25), asReason, False, "began")

    SkyrimNetApi.RegisterPersistentEvent( \
        akActor.GetDisplayName() + " and " + Game.GetPlayer().GetDisplayName() + \
        " have reached an understanding neither has named." + InTheirWords(akActor, asReason), akActor, Game.GetPlayer())

    Ledger(akActor, "enroll", "", 25, 1, asReason)

    ; Enrollment is what makes a person's character matter, so enrollment is
    ; what authors it. Async - the callback lands whenever the LLM answers;
    ; nothing here waits on it.
    AuthorDisposition(akActor)
EndFunction

; ===========================================================================
; Auto-enrollment
;
; Enrollment stopped being the romance gate on 2026-07-28. It now means only
; "this person is being observed" - the bond starts accruing from shared
; experience, and whether it is a friendship or a romance is decided later by
; the spark, not here.
;
; So this deliberately does NOT do three things BeginSpark does:
;   - no opening points award
;   - no "an understanding neither has named" persistent event
;   - no SNRom_Sparked flag
; Asserting any of those for a mercenary who just took a contract would be a
; lie the LLM then has to live with.
; ===========================================================================

Function SweepFollowers()
    { Detection CANNOT be purely reactive, and believing otherwise cost a
      whole session.

      SeverActions_NewTeammateDetected only fires for actors SeverActions is
      not ALREADY tracking. A long-standing follower it already knows never
      generates an event at all, so we never hear about her: Hermir traveled
      for an entire session, was talked to at length, and was never enrolled.

      What disguised this is that save reverts also revert SeverActions' own
      tracking data, so after each revert everyone briefly looked new and the
      event fired for the whole party. It appeared to work; it was only
      working because the tracking had been thrown away.

      ScanCellNPCs returns Actor[] directly, so unlike ScanCellObjects there
      is no form-type enum to get silently wrong. Radius bounds the cost.
      Anyone further out is picked up the next time they share a cell, and
      the roster is persistent, so it only has to happen once per follower.

      IgnoreDead is passed FALSE, and the dead check moved into the loop below.
      A VR user crashed inside PapyrusUtil on 2026-08-19 in the cell walk this
      call drives: an access violation reading a byte at rdi+0x40 with rdi =
      0xFFFFFF01, which is a stale entry in the cell's object list rather than
      anything we passed - the only arguments crossing this boundary are the
      player and a float. They reported it "after two in-game hours", which is
      exactly SparkIntervalHours, so it was the first OnUpdateGameTime tick
      that happened to land in a heavily patched interior.

      IgnoreDead TRUE makes PapyrusUtil evaluate each actor's dead state during
      that native walk, so it must dereference every entry it finds. FALSE
      skips that, and a.IsDead() below asks the same question through a
      VM-validated handle, where a stale pointer cannot reach us. Whether that
      is sufficient is UNTESTED - none of this reproduces without a VR install -
      so cellScanEnabled is the off switch for anyone it still crashes. }
    If SkyrimNetApi.GetConfigBool(CFG(), "cellScanEnabled", True) == False
        Return
    EndIf
    Actor player = Game.GetPlayer()
    Actor[] near = MiscUtil.ScanCellNPCs(player, 6000.0, None, False)
    Int scanned = 0
    If near
        scanned = near.Length
    EndIf
    Int followers = 0
    ; By what (2.7): the log says why each counted, so a count that is
    ; not the player's own can be traced to the signal behind it.
    String bySever = ""
    String byTeammate = ""
    String byFaction = ""
    Int i = 0
    While i < scanned
        Actor a = near[i]
        If a != None && a != player && !a.IsDead()
            String by = FollowingBy(a)
            If by != ""
                followers += 1
                If by == "severactions"
                    bySever += " " + a.GetDisplayName() + ";"
                ElseIf by == "teammate"
                    byTeammate += " " + a.GetDisplayName() + ";"
                Else
                    byFaction += " " + a.GetDisplayName() + ";"
                EndIf
                ; RECENCY STAMP, for BuildCircle's ordering. The author swaps party
                ; members regularly, so "who is relevant to compare against" is
                ; not "who enrolled first" - it is whoever has traveled with
                ; him most recently. Someone dismissed an hour ago after a week
                ; on the road matters more than an early enrollee who never
                ; left town.
                ;
                ; Stamped on every sweep rather than only on transitions: a
                ; transition hook cannot see someone who was ALREADY following
                ; when the feature shipped, which is the same trap that made
                ; enrollment need a catch-up sweep in the first place.
                StorageUtil.SetFloatValue(a, "SNRom_LastFollowingAt", Utility.GetCurrentGameTime())
                AutoEnroll(a)  ; handles dead/summon/already-enrolled and the roster add
            ElseIf StorageUtil.GetFloatValue(a, "SNRom_FirstSeenFollowing", 0.0) > 0.0 && \
                   StorageUtil.GetIntValue(a, "SNRom_Enrolled", 0) == 0
                ; They started the waiting period and did not finish it. Clearing
                ; the stamp is what makes the debounce mean "two CONTINUOUS
                ; hours" rather than "two hours, ever". Without this, an
                ; accidental recruit who is dismissed a minute later keeps a
                ; stamp that ages indefinitely, and enrolls INSTANTLY the next
                ; time anything makes them a follower again - which is precisely
                ; the case the debounce exists to catch.
                ;
                ; Guarded on SNRom_Enrolled because an enrolled follower who is
                ; dismissed must keep their stamp: AutoEnroll's already-enrolled
                ; branch returns before reaching the debounce, but a future
                ; reader moving that boundary should not silently reset people
                ; who are long past this gate.
                StorageUtil.UnsetFloatValue(a, "SNRom_FirstSeenFollowing")
                ApiTouch(a)
                StorageUtil.FormListRemove(None, PENDING_LIST(), a, True)
                Diag(LOG_INFO(), a.GetDisplayName() + " is no longer following before enrollment - waiting period reset")
            EndIf
        EndIf
        i += 1
    EndWhile
    PurgeNonPersons()

    ; ALWAYS log the counts. The first version of this function was silent, ran
    ; twice on a load, found nothing, and left no way to tell whether the scan
    ; returned nothing or the follower test rejected everyone. Two completely
    ; different bugs, indistinguishable from outside. Never ship a sweep
    ; without its counts.
    ; Cached for AssessIntervalHours. The sweep already knows this number and it
    ; costs a walk of the roster to recompute, so it is stored rather than asked
    ; for again. Up to one housekeeping period stale, which is harmless for a
    ; pacing decision.
    StorageUtil.SetIntValue(None, "SNRom_FollowerCount", followers)
    Diag(LOG_INFO(), "Follower sweep: " + scanned + " actors in range, " + followers + \
        " following, roster now " + StorageUtil.FormListCount(None, "SNRom_Roster"))
    If followers > 0
        Diag(LOG_INFO(), "Following by SeverActions' roster:" + bySever + " by the teammate flag:" + \
            byTeammate + " by the follower faction:" + byFaction)
    EndIf
EndFunction

String Function PENDING_LIST() Global
    { Everyone serving the enrollment waiting period: noticed following, not
      yet enrolled. }
    Return "SNRom_PendingEnroll"
EndFunction

Function CheckPendingEnrollments()
    { FINISHES THE WAITING PERIOD WHEREVER THEY ARE. The sweep notices a
      follower near the player; this asks each one waiting, directly, whether
      they are still following - IsFollowing reads flags and factions, which an
      unloaded character has too. So a new follower told to wait in a house
      while the player clears a dungeon is enrolled when the period is up, as
      the author asked (2026-10-01), not on the first sweep that finds them
      nearby again. Not following any more resets the period: "two CONTINUOUS
      hours", as the sweep's own reset has always meant.

      A short list, so a handful of reads a tick. Backwards, because entries
      are removed as it goes. }
    Int i = StorageUtil.FormListCount(None, PENDING_LIST()) - 1
    While i >= 0
        Actor a = StorageUtil.FormListGet(None, PENDING_LIST(), i) as Actor
        If a == None || a.IsDead() || IsEnrolled(a)
            StorageUtil.FormListRemoveAt(None, PENDING_LIST(), i)
        ElseIf IsFollowing(a)
            StorageUtil.SetFloatValue(a, "SNRom_LastFollowingAt", Utility.GetCurrentGameTime())
            AutoEnroll(a)
        Else
            StorageUtil.FormListRemoveAt(None, PENDING_LIST(), i)
            If StorageUtil.GetFloatValue(a, "SNRom_FirstSeenFollowing", 0.0) > 0.0
                StorageUtil.UnsetFloatValue(a, "SNRom_FirstSeenFollowing")
                ApiTouch(a)
                Diag(LOG_INFO(), a.GetDisplayName() + " is no longer following before enrollment - waiting period reset")
            EndIf
        EndIf
        i -= 1
    EndWhile
EndFunction

Function PurgeNonPersons()
    { Self-healing cleanup for creatures already on the roster.

      Written instead of dispatching UnenrollActor on the two horses by hand,
      for two reasons: the game was stopped so nothing could be dispatched, and
      a hand-written list would have missed the House Cat - which was noticed
      separately and is exactly the kind of thing a manual fix forgets.

      Runs on the sweep rather than once at load, so anything that slipped in
      under an older build is removed the first time the player is near it, with
      no migration step and nothing for the player to remember to run.

      Walks BACKWARDS. FormListRemove shifts every later index down by one, so a
      forward loop skips the entry immediately after each removal - and with two
      horses adjacent on the roster that would have left one of them behind. }
    Int i = StorageUtil.FormListCount(None, "SNRom_Roster") - 1
    While i >= 0
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && !IsPerson(a)
            Diag(LOG_WARN(), "Removing " + a.GetDisplayName() + " from the roster - not a person. " + \
                "Enrolled by a build that only asked whether they were following.")
            UnenrollActor(a)
        EndIf
        i -= 1
    EndWhile
EndFunction

Bool Function IsPerson(Actor akActor)
    { NOT Global, deliberately - unlike IsFollowing. A Global cannot call Diag,
      and the fail-open branch below is worthless without a log line: a filter
      that silently stops filtering looks exactly like the bug it replaced.
      Nothing outside this script needs it, so instance scope costs nothing.

      People only. Horses, cats and anything else on four legs are not romance
      candidates and were never meant to be.

      TWO HORSES AND A HOUSE CAT reached the roster before this existed - with
      recruit rows, LLM-authored dispositions, and a share of the one-assessment
      -per-tick budget. A Haflinger Horse had opinions about Barters, Locks
      Picked and Items Stolen. AutoEnroll filtered dead / commanded / player and
      then asked IsFollowing, and an owned horse passes IsPlayerTeammate, so
      nothing in the chain ever asked whether the candidate was a PERSON.

      ActorTypeNPC is the game's own answer to that question, which is why this
      uses it rather than a race list or a name test. It is also strictly better
      than the ActorBase.IsUnique() guard rejected on 2026-08-02: that would
      have excluded FMR-spawned children, who ARE people, while still letting a
      unique horse through. This does neither.

      FAILS OPEN, and loudly. If the keyword cannot be resolved the answer is
      "yes, a person" rather than blocking every enrollment in the mod - but it
      logs at ERROR, because a silent fail-open here would look exactly like the
      bug it was written to fix. }
    If akActor == None
        Return False
    EndIf
    Keyword kw = Game.GetFormFromFile(0x00013794, "Skyrim.esm") as Keyword   ; ActorTypeNPC
    If kw == None
        Diag(LOG_ERROR(), "ActorTypeNPC keyword did not resolve from Skyrim.esm - the humans-only " + \
            "filter is INERT this session and creatures can be enrolled again.")
        Return True
    EndIf
    Return akActor.HasKeyword(kw)
EndFunction

Bool Function SeverActionsPresent() Global
    { GLOBAL, and therefore NOT cached in a script variable the way MarasPresent
      is - a Global has no instance state to cache into. IsPluginInstalled is a
      cheap native lookup, so paying it per call is fine and is much better than
      the alternative of making IsFollowing non-Global again.

      Guards SA's native Papyrus surface. Calling a native whose DLL is absent
      does not CTD, but it logs a Papyrus error per call, and IsFollowing runs
      for every actor in every sweep. }
    Return Game.IsPluginInstalled("SeverActions.esp")
EndFunction

Bool Function IsFollowing(Actor akActor) Global
    { GLOBAL so SNRom_Decorators can reach it too - CanBegin was asking the same
      question with the bare vanilla flag, which is the identical bug. Touches no
      instance state, so Global is safe here. (The "never Global" rule applies to
      DECORATOR entry points, which SkyrimNet dispatches as instance methods;
      this is a plain helper.) The answer is FollowingBy's; see there. }
    Return FollowingBy(akActor) != ""
EndFunction

Bool Function SeverLeadsFollowers() Global
    { SEVERACTIONS INSTALLED AND SET TO LEAD FOLLOWERS (its frameworkMode 0,
      "SeverActions"), so its roster is the one answer to who is following.
      Not a dependency: without SeverActions, or with it in Tracking mode
      (another framework, such as NFF, leads), FollowingBy asks what every
      follower framework sets. }
    Return SeverActionsPresent() && SNRom_SABio.FollowerFrameworkMode() == 0
EndFunction

String Function FollowerFrameworkWords() Global
    { Who decides who is following, for the log and the page's developer view. }
    If !SeverActionsPresent()
        If Game.IsPluginInstalled("nwsFollowerFramework.esp")
            Return "NFF (no SeverActions): its teammate flag and the follower faction"
        EndIf
        Return "the teammate flag and the follower faction (no SeverActions)"
    EndIf
    If SNRom_SABio.FollowerFrameworkMode() == 0
        Return "SeverActions' roster (SeverActions leads followers)"
    EndIf
    Return "SeverActions in Tracking mode: its roster, the teammate flag and the follower faction"
EndFunction

String Function FollowingBy(Actor akActor) Global
    { WHY THEY COUNT AS FOLLOWING: "severactions", "teammate", "faction", or ""
      for not following. IsFollowing is this, not empty.

      NEVER THE DEAD (the author, 2026-12-20). Marcia, killed by a bear while
      dismissed and raised by console, still counted as following.

      SEVERACTIONS LEADING FOLLOWERS IS THE ONE ANSWER (the author, 2026-12-20:
      "default to SA if it's installed and is set to control followers"). Its
      roster was one of three tests, OR'd, and the other two let in NPCs it had
      never followed: the author's dashboard showed 13 following where
      SeverActions showed 8. The teammate flag is set by many mods for their
      own reasons (SeverActions' own Enterprises musters and travel escorts
      among them, which is why its follower detection never trusts it alone),
      and NFF dismisses a follower by leaving them in CurrentFollowerFaction at
      rank -1, where IsInFaction is still true (SeverActions_FollowerManager,
      DetectExistingFollowers: "NFF leaves dismissed followers in the faction
      at rank -1"). SeverActions adopts anyone recruited another way - vanilla
      dialogue, NFF, a DLC follower - onto its roster, so trusting it misses no
      one it leads.

      OTHERWISE (no SeverActions, or SeverActions in Tracking mode) any one of
      three still counts, as before: a false negative means an NPC is never
      enrolled and never scored, silently, forever - which is what happened to
      Hermir and then to Svana - while a false positive costs one wasted
      enrollment, which the enrollment debounce absorbs. But the follower
      faction counts only at rank 0 or above, as vanilla and SeverActions read
      it, so a follower NFF dismissed no longer does.

      THE DASHBOARD DRAWS A COPY OF THIS: Display::FollowingBy in
      native/src/Display.cpp, line for line, from facts the DLL reads itself.
      Change one, change both. The gates keep calling IsFollowing. }
    If akActor == None || akActor.IsDead()
        Return ""
    EndIf
    ; SeverActions' NATIVE roster, not StorageUtil. This read used to be
    ; StorageUtil.GetIntValue(akActor, "SeverFollower_IsFollower", 0) - a key
    ; SA no longer writes. It still DECLARES the constant and still UNSETS it on
    ; dismissal (FollowerManager.psc:510, :3100), and its header comment block
    ; still documents the whole SeverFollower_* family as a live API, so the
    ; source reads exactly like a working integration. Nothing writes any of
    ; them: not one of the 38 Papyrus scripts, and the strings do not appear in
    ; either native DLL in any encoding. The give-away is the docstring on the
    ; replacement, SeverActionsNativeExt.psc:658 - "Replaces
    ; StorageUtil(KEY_IS_FOLLOWER)".
    ;
    ; LESSON, and it is the same one as llmVariant: a key that is only ever READ
    ; returns its default forever and looks exactly like a false answer. Before
    ; depending on another mod's data, find the WRITER, not the declaration.
    Bool sever = SeverActionsPresent()
    Bool onRoster = sever && SeverActionsNativeExt.Native_GetIsFollower(akActor)
    If sever && SNRom_SABio.FollowerFrameworkMode() == 0
        If onRoster
            Return "severactions"
        EndIf
        Return ""
    EndIf
    If akActor.IsPlayerTeammate()
        Return "teammate"
    EndIf
    If onRoster
        Return "severactions"
    EndIf
    Faction cff = Game.GetFormFromFile(0x0005C84E, "Skyrim.esm") as Faction
    If cff != None && akActor.GetFactionRank(cff) >= 0
        Return "faction"
    EndIf
    Return ""
EndFunction

Function NoteJoined(Actor akActor)
    { THE JOIN DATE (2.7; the author, 2026-12-20), for the card, the calendar's
      joining anniversary and the read API's dates. Kept by the DLL in the
      co-save, game day and real date and time, and never reset: not
      SNRom_EnrolledAt, which UnsparkActor, EndRomance and the tenure backfill
      re-stamp, so it means "tenure clock started", not "joined". The first
      join is kept, so someone unenrolled and enrolled again keeps theirs. }
    If akActor == None || StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) < 45
        Return
    EndIf
    If SNRom_Native.NoteJoined(akActor)
        Diag(LOG_INFO(), "Join date recorded for " + akActor.GetDisplayName() + ": game day " + \
            Utility.GetCurrentGameTime())
    EndIf
EndFunction

Function NoteJoinDatesAbout()
    { JOIN DATES FOR BONDS FROM BEFORE THEY WERE KEPT (2.7), as estimates: the
      earliest day anything remembers - first seen following (kept after
      enrollment), the tenure clock (only ever re-stamped later), or the
      oldest change in the bond history, which the DLL adds. Every load, and a
      native call per bond that returns at once for anyone who has one, so a
      save loaded from before the update is filled in too. Logged with the
      count, including none. }
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) < 45
        Return
    EndIf
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int noted = 0
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None
            Float seen = StorageUtil.GetFloatValue(a, "SNRom_FirstSeenFollowing", 0.0)
            Float tenure = StorageUtil.GetFloatValue(a, "SNRom_EnrolledAt", 0.0)
            Float earliest = seen
            If earliest <= 0.0 || (tenure > 0.0 && tenure < earliest)
                earliest = tenure
            EndIf
            If SNRom_Native.NoteJoinedAbout(a, earliest)
                noted += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Join dates: " + noted + " of " + n + " bonds given an estimated join date this load " + \
        "(the rest already had one, or nothing remembers a day).")
EndFunction

Float Function OBSERVE_RANGE() Global
    { How near the player an enrolled character must be to be observing them:
      the follower sweep's own scan radius, so "near enough to notice
      following" and "near enough to notice anything" are one distance. }
    Return 6000.0
EndFunction

Actor[] Function Observers()
    { FOLLOWING IS NOT A QUALIFIER (design 3.2): everyone enrolled who can
      observe the player - loaded, alive and within OBSERVE_RANGE - follower
      or not. The talk, spark and drift assessors, the attraction reading and
      the marriage check pick from these. Following decides one thing,
      automatic enrollment (SweepFollowers).

      THE ASSESSORS READ EVERYTHING SINCE THEIR LAST LOOK, so a conversation
      with someone you then walk away from is not lost: it is judged the next
      time a tick finds you near them. A spouse at home lives again when you
      visit; a shopkeeper you courted, when you go back.

      ONE NATIVE CALL with the DLL (natives v6), one frame. Without it, or with
      an older one, a roster walk that pays a frame per question per
      character - correct, and slow. }
    If _dashNatives >= 6
        Return SNRom_Native.ObserversNear(OBSERVE_RANGE())
    EndIf
    Actor player = Game.GetPlayer()
    Actor[] found = PapyrusUtil.ActorArray(0)
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && a.Is3DLoaded() && !a.IsDead() && a.GetDistance(player) <= OBSERVE_RANGE()
            found = PapyrusUtil.PushActor(found, a)
        EndIf
        i += 1
    EndWhile
    Return found
EndFunction

Event OnNewTeammate(String eventName, String strArg, Float numArg, Form sender)
    { Shape copied from SeverActions_FollowerManager.OnNativeTeammateDetected:
      sender is the Actor, with numArg as a FormID fallback. }
    Actor who = sender as Actor
    If who == None
        who = Game.GetFormEx(numArg as Int) as Actor
    EndIf
    AutoEnroll(who)
EndEvent

Function AutoEnroll(Actor akActor)
    If !_ready || akActor == None
        Return
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "enrollmentOrganic", True) == False
        Return
    EndIf
    ; Summons, corpses and the player are not romance candidates. IsCommandedActor
    ; catches conjured creatures, which SetPlayerTeammate also fires for.
    If akActor.IsDead() || akActor.IsCommandedActor() || akActor == Game.GetPlayer()
        Return
    EndIf
    ; People only. See IsPerson - a horse passes IsPlayerTeammate, so without
    ; this the only thing keeping livestock off the roster was luck.
    If !IsPerson(akActor)
        Diag(LOG_DEBUG(), "Not enrolling " + akActor.GetDisplayName() + " - not a person")
        Return
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_NoAutoEnroll", 0) == 1
        Return                                  ; the player unenrolled them: only by hand from now on
    EndIf
    String blockedBy = BlockedFaction(akActor)
    If blockedBy != ""
        Diag(LOG_INFO(), "Not enrolling " + akActor.GetDisplayName() + " - they belong to " + blockedBy + \
            ", a faction never enrolled. Enroll them by hand if they should be.")
        Return
    EndIf

    ; Two enrollment tests, not one. Romantasy cannot see a runtime AddToFaction
    ; until the next load, so GetLevel() stays 0 for the rest of this session
    ; and IsEnrolled alone would let a second event enroll her all over again.
    If IsEnrolled(akActor) || StorageUtil.GetIntValue(akActor, "SNRom_Enrolled", 0) == 1
        ; Already enrolled - but STILL put her on the roster. The roster is our
        ; only way to enumerate followers, and it drifts out of sync with
        ; actual enrollment: it lives in StorageUtil and reverts with a save,
        ; while Romantasy's enrollment lives in faction membership and does
        ; not. Reload an older save and you get NPCs Romantasy is scoring that
        ; we cannot see at all.
        ;
        ; An empty roster silently disables three things at once - the circle
        ; passed to disposition authoring, ResolveFromBase (so passive points
        ; are dropped), and both background assessors. All three just quietly
        ; do nothing.
        ;
        ; SeverActions fires this event for every teammate on load, so adding
        ; here repairs the roster on the next game start without needing to
        ; enumerate anything.
        StorageUtil.FormListAdd(None, "SNRom_Roster", akActor, False)
        Return
    EndIf

    ; NOT A CHILD (2.8). Talking never enrolled one; following did, and gave
    ; them the character authoring writes, which is about love. Below the
    ; already-enrolled branch, so a child with a bond keeps it. When they are
    ; no longer a child, following enrolls them as it does anyone.
    If akActor.IsChild()
        If StorageUtil.GetIntValue(akActor, "SNRom_ChildNoted", 0) == 0
            StorageUtil.SetIntValue(akActor, "SNRom_ChildNoted", 1)
            Diag(LOG_INFO(), "Not enrolling " + akActor.GetDisplayName() + " - a child.")
        EndIf
        StorageUtil.UnsetFloatValue(akActor, "SNRom_FirstSeenFollowing")
        StorageUtil.FormListRemove(None, PENDING_LIST(), akActor, True)
        Return
    EndIf

    ; ---- ENROLLMENT DEBOUNCE -----------------------------------------------
    ; Enrollment is PERMANENT and the only undo is UnenrollActor, which the
    ; player has to know to reach for. So an accidental follower is close to a
    ; permanent passenger.
    ;
    ; And accidents are not rare, because SkyrimNet's LLM can make anyone a
    ; follower mid-scene. Twice in two days: a bandit highwayman recruited
    ; through dialogue, then Sibbi Black-Briar, who auto-joined from his JAIL
    ; CELL while the player was taunting him - apparently reacting to Threki's
    ; recruitment dialogue happening in the same scene. Neither was intended.
    ;
    ; Requiring the follower state to SURVIVE a waiting period filters both: a
    ; mistake is normally dismissed or killed long before it elapses, while a
    ; deliberate companion clears it without noticing. The stamp is a Float, and
    ; floats persist across reloads here where strings do not.
    ;
    ; THIS MUST STAY BELOW THE ALREADY-ENROLLED BRANCH. Above it, the delay also
    ; gated the roster rebuild - and the roster is empty on every load, so a
    ; party of established followers would have spent the first two game hours
    ; of every session invisible to both assessors, which is the exact silent
    ; do-nothing failure the roster comment above warns about.
    ;
    ; NOT ActorBase.IsUnique(). That was the earlier plan and it would have
    ; caught the bandit but NOT Sibbi, who is a unique NPC - and it would also
    ; have excluded FMR-spawned children, which is a behavior change nobody
    ; asked for. Tenure catches both cases without judging who deserves it.
    Float now = Utility.GetCurrentGameTime()
    Float firstSeen = StorageUtil.GetFloatValue(akActor, "SNRom_FirstSeenFollowing", 0.0)
    If firstSeen <= 0.0
        StorageUtil.SetFloatValue(akActor, "SNRom_FirstSeenFollowing", now)
        ApiTouch(akActor)
        StorageUtil.FormListAdd(None, PENDING_LIST(), akActor, False)
        Diag(LOG_INFO(), "Noticed " + akActor.GetDisplayName() + \
            " following - enrollment held until they are still here in " + \
            SkyrimNetApi.GetConfigFloat(CFG(), "enrollmentDelayHours", 2.0) + " game hours")
        Return
    EndIf
    If (now - firstSeen) < (SkyrimNetApi.GetConfigFloat(CFG(), "enrollmentDelayHours", 2.0) / 24.0)
        Return                                  ; still serving the waiting period
    EndIf

    EnrollNow(akActor, "Auto-enrolled")
EndFunction

Function EnrollNow(Actor akActor, String asHow)
    { THE ENROLLMENT ITSELF, for both ways in: AutoEnroll once a follower's
      waiting period is up, and EnrollByHand. asHow opens the log line. }
    StorageUtil.SetIntValue(akActor, "SNRom_Enrolled", 1)
    ApiTouch(akActor)
    JoinBondFaction(akActor)
    ; THE flag that keeps IsSparked honest. Faction membership used to imply a
    ; deliberate act; once anyone who signs on is enrolled it implies nothing,
    ; and this is what tells the platonic/romantic split which is which.
    StorageUtil.SetIntValue(akActor, "SNRom_AutoEnrolled", 1)
    StorageUtil.SetFloatValue(akActor, "SNRom_EnrolledAt", Utility.GetCurrentGameTime())
    NoteJoined(akActor)
    StorageUtil.FormListRemove(None, PENDING_LIST(), akActor, True)

    ; ── STAMP BOTH ASSESSOR WATERMARKS AT ENROLLMENT ────────────────────────
    ; Without this a new enrollee has LastTalkCheck 0.0, which means TWO things
    ; at once and both are wrong:
    ;
    ;   1. Their wait is the entire game clock, so AssessNextTalk's most-overdue
    ;      pick chooses them FIRST, within seconds of joining.
    ;   2. The watermark passed to the prompt is 0, so the window is unbounded.
    ;
    ; For an NPC with history that over-scores. For one with none it is worse:
    ; the window renders empty and the model, asked to judge a conversation that
    ; does not exist, produces one. Bryling was enrolled at gd=130.506 and
    ; assessed at gd=130.507 - the same instant - and came back RUPTURE -350
    ; citing a moment of sexual intimacy that belonged to Sybille, who happened
    ; to be standing next to her. Romantasy rejected the award only because
    ; Bryling was not live yet; nothing in this mod stopped it.
    ;
    ; Stamping NOW means the first assessment sees only what has happened SINCE
    ; they joined - which for someone who just joined is nothing, so the honest
    ; answer NOTHING becomes the easy one instead of an empty page to fill.
    StorageUtil.SetFloatValue(akActor, "SNRom_LastTalkCheck", Utility.GetCurrentGameTime())
    StorageUtil.SetFloatValue(akActor, "SNRom_LastSparkCheck", Utility.GetCurrentGameTime())

    ; Channel is "recruit". It has been through two wrong names already:
    ;
    ;   "autoenroll" - a case-variant of the function name AutoEnroll, folded
    ;                  onto the identifier by the compiler's case-insensitive
    ;                  string interning (the LLMVariant bug again).
    ;   "auto"       - stored correctly as lowercase in the .pex string table,
    ;                  yet written to the ledger as "AUTO". `Auto` is a PAPYRUS
    ;                  KEYWORD; "moment"/"enroll"/"passive" are not and all
    ;                  round-trip fine. Mechanism unconfirmed, but the pattern
    ;                  is clear enough to avoid.
    ;
    ; RULE: a string literal must not be a case-variant of any identifier in
    ; the script, NOR of a Papyrus keyword. Verify by reading the value that
    ; actually lands in the file, never the source.
    ; Roster for the spark assessor. Papyrus cannot enumerate followers, so
    ; the only way to have a candidate list later is to build it at the moment
    ; we already have the actor in hand.
    StorageUtil.FormListAdd(None, "SNRom_Roster", akActor, False)

    Ledger(akActor, "recruit", "", 0, 1, "")
    Diag(LOG_INFO(), asHow + " " + akActor.GetDisplayName() + " at Stranger/0" + \
        " (platonic until sparked)")

    AuthorDisposition(akActor)
EndFunction

String Function EnrollByHand(Actor akActor)
    { WP7: THE PLAYER ENROLLS SOMEONE, following or not - the dashboard's
      crosshair target or the enroll hotkey. The only way a non-follower joins
      the roster: never automatic (design 3.2, the author 2026-09-28). No
      waiting period, because the player asked. "" when enrolled; otherwise
      why not, in words for the player. }
    If !_ready
        Return "Relationships has not started this session."
    EndIf
    If akActor == None
        Return "Point at someone first."
    EndIf
    String who = akActor.GetDisplayName()
    If akActor == Game.GetPlayer()
        Return "That is you."
    EndIf
    If akActor.IsDead()
        Return who + " is dead."
    EndIf
    If akActor.IsCommandedActor() || !IsPerson(akActor)
        Return who + " cannot be enrolled - only people can."
    EndIf
    If akActor.IsChild()
        Return who + " is a child. Only adults can be enrolled."
    EndIf
    If IsEnrolled(akActor)
        Return who + " is already enrolled."
    EndIf
    ; Enrolling by hand is the one thing that lifts the unenroll marker.
    StorageUtil.UnsetIntValue(akActor, "SNRom_NoAutoEnroll")
    EnrollNow(akActor, "Enrolled by hand:")
    Return ""
EndFunction

; ---------------------------------------------------------------------------
; A MAGNITUDE THAT DID NOT SURVIVE COERCION, RECOVERED.
;
; Captured verbatim from openrouter_output on 2026-09-03, a live
; RomanceMarkMoment call - written as a line comment rather than a docstring
; because Papyrus docstrings are brace-delimited and the payload contains
; braces, which closes the docstring early and produces five errors on
; unrelated lines:
;
;   PARAMS: "aiMagnitude": "}35", "asActivity": "", "asReason": "He held me
;   so close in the quiet, making me feel like the only person in the world
;   who mattered."
;
; A stray closing brace glued to the number. SkyrimNet coerces the value to
; the Int the signature asks for, that coercion fails, and the action arrives
; with magnitude 0 - so the moment is discarded along with the reason the NPC
; wrote for it. Three of those in five game days: Fenja, Tormir, Kayla.
;
; Note the value is QUOTED even when well formed, so string-to-int coercion is
; the normal path and this only differs in tolerating debris around the digits.
; ---------------------------------------------------------------------------
Int Function DigitsToInt(String asText) Global
    { Pull a signed integer out of whatever the model actually sent.

      Deliberately strict about what it will invent: digits and one leading
      sign, nothing else. A stray brace before the digits gives the number,
      "-20" gives -20, "+35" gives 35, and "a lot" gives 0 - which the caller
      still treats as a damaged payload, because it is. }
    Int n = StringUtil.GetLength(asText)
    If n == 0
        Return 0
    EndIf
    Int i = 0
    Int val = 0
    Bool neg = False
    Bool seen = False
    While i < n
        String c = StringUtil.GetNthChar(asText, i)
        Int o = StringUtil.AsOrd(c)
        If o >= 48 && o <= 57
            val = (val * 10) + (o - 48)
            seen = True
        ElseIf c == "-" && !seen
            ; Only meaningful BEFORE any digit. A trailing dash is punctuation,
            ; and "35-40" is a range the model should not have sent - taking the
            ; first number is the least surprising reading.
            neg = True
        ElseIf seen
            ; Debris after the number ends it. Prevents "35 of 40" becoming 3540.
            i = n
        EndIf
        i += 1
    EndWhile
    If neg
        Return -val
    EndIf
    Return val
EndFunction

Function MarkMoment(Actor akActor, Int aiMagnitude, String asReason, String asActivity, String asMagnitude = "")
    { RomanceMarkMoment. The workhorse: an authored beat, in either
      direction, awarded flat through the consent gate. }
    If !_ready || akActor == None
        Return
    EndIf
    If !IsEnrolled(akActor)
        Diag(LOG_WARN(), "MarkMoment on unenrolled " + akActor.GetDisplayName())
        Return
    EndIf
    If _dashNatives >= 47
        SNRom_Native.TogetherNote(akActor, "a moment marked")
    EndIf

    ; -- A MAGNITUDE OF ZERO IS A DAMAGED CALL, NOT A NEUTRAL ONE ------------
    ; SkyrimNet converts the model's parameter to an Int before it reaches us,
    ; so anything unparseable arrives here as 0 with no indication it was ever
    ; anything else. The model has no legitimate reason to author a zero: this
    ; action exists to record that something moved, and "nothing moved" is said
    ; by not calling it. Zero therefore always means the payload was damaged.
    ;
    ; Measured 2026-08-29 on Fenja Secret-Fire, two damaged payloads in eleven
    ; minutes. One collapsed to {"aiMagnitude": ", "} and was caught by
    ; SkyrimNet for its missing asReason - loudly, in its own log. The other
    ; arrived as "}35", a stray brace glued to the number, and was NOT caught:
    ; it dispatched, scored zero, and reached the line below that writes the
    ; player-visible journal row. That row would name a moment that mattered and
    ; award nothing for it - the same failure the refusal guard further down
    ; already exists to prevent, arriving by a different route.
    ; RECOVER BEFORE REFUSING. asMagnitude carries the same value as text, so a
    ; number SkyrimNet could not coerce is still readable here - see DigitsToInt
    ; for the captured payload this exists for. Prefer the Int when it survived:
    ; it is the value SkyrimNet already validated.
    Int mag = aiMagnitude
    If mag == 0 && asMagnitude != ""
        mag = DigitsToInt(asMagnitude)
        If mag != 0
            Diag(LOG_WARN(), "Recovered magnitude " + mag + " for " + \
                akActor.GetDisplayName() + " from a damaged parameter ('" + asMagnitude + \
                "'). The moment was kept.")
        EndIf
    EndIf
    ; -- STILL ZERO MEANS GENUINELY DAMAGED ---------------------------------
    ; SHORT ON PURPOSE. This is LOG_ERROR, and logNotifications mirrors every
    ; line to a corner toast - the previous version of this message ran to 307
    ; characters, which Skyrim renders by shrinking the font until it cannot be
    ; read. The reason text belongs in the log, not on screen.
    If mag == 0
        Diag(LOG_ERROR(), "MarkMoment for " + akActor.GetDisplayName() + \
            ": magnitude did not parse. Moment dropped.")
        Diag(LOG_INFO(), "  dropped reason was: " + asReason)
        Return
    EndIf

    ; FLAT, ALWAYS, from 2.0. Routing through Romantasy's likes and dislikes
    ; ended with Romantasy (it fired once in 180 awards, design 4.0); phase 5
    ; routes on our own vocabulary. asActivity is still accepted, and recorded
    ; in the ledger, until the action stops offering it.
    Int cap = SkyrimNetApi.GetConfigInt(CFG(), "awardMaxPoints", 75)
    Int clamped = mag
    If clamped > cap
        clamped = cap
    ElseIf clamped < -cap
        clamped = -cap
    EndIf
    Int magnitude = ClimbRate(akActor, ScaleAward(clamped))
    ; ONE MOMENT COUNTS ONCE (2.8), at the higher value of the two. Fanari,
    ; 2026-12-30: the player spoke, she answered and marked it (45); the
    ; GameMaster narrated, she answered the same words again and marked them
    ; again (65). The action's own text asks the model not to; this is for when
    ; it does. Something else marked a minute later still counts in full.
    Int paid = 0
    If _dashNatives >= 49
        paid = SNRom_Native.SameMoment(akActor, asReason, magnitude)
        If paid != 0
            Int owed = magnitude - paid
            If (paid > 0 && owed <= 0) || (paid < 0 && owed >= 0)
                Diag(LOG_INFO(), "Moment for " + akActor.GetDisplayName() + " not counted again: " + \
                    magnitude + " pts, and " + paid + " were given for the same thing a little while ago - " + asReason)
                Return
            EndIf
            Diag(LOG_INFO(), "Moment for " + akActor.GetDisplayName() + " marked again, at " + magnitude + \
                " pts where " + paid + " were given: the " + owed + " between them are added.")
            magnitude = owed
        EndIf
    EndIf
    ; A LARGE MOMENT IS A REASON TO LOOK NOW (2.2): something big enough for
    ; the character to mark it in the conversation is big enough for the
    ; conversation check to read it before the next turn of the timer.
    If clamped >= 40 || clamped <= -40
        AssessSoon(akActor, "a moment of " + clamped)
    ElseIf COOLDOWN_DIAG() && (clamped >= 25 || clamped <= -25)
        ; WP-C: the near misses - Silana's -35 never brought her forward.
        Diag(LOG_INFO(), "[cooldown] A moment of " + clamped + " for " + akActor.GetDisplayName() + \
            " is under the bar of 40, so their conversation check is not brought forward.")
    EndIf

    ; EARNED: the consent gate inside ApplyDepth may withhold it.
    Int result = ApplyDepth(akActor, magnitude, asReason, True, "moment")
    If result == DEPTH_WITHHELD()
        If paid != 0
            SNRom_Native.JoinMoment(akActor)
        EndIf
        Ledger(akActor, "withheld", asActivity, magnitude, 1, asReason)
        Return
    EndIf

    ; -- A REFUSED AWARD MUST NOT LEAVE A LEDGER ROW -------------------------
    ; The return value used to be discarded and the row written unconditionally,
    ; so when Romantasy declined (it moved points only for someone following),
    ; this function awarded nothing, said nothing, and then wrote the points
    ; into the journal anyway. The player reads that journal. The points are
    ; ours now and land wherever the companion is; the one refusal left is an
    ; actor whose Romantasy points could not be verified mid-copy
    ; (ImportPoints logs why).
    If result <= 0
        Diag(LOG_ERROR(), "Could not write " + magnitude + " pts for " + \
            akActor.GetDisplayName() + " - their points could not be brought over from Romantasy " + \
            "(see the line above). Award LOST, no ledger row written.")
        Return
    EndIf

    ; -- SAY WHAT LANDED --------------------------------------------------
    ; Until now this path logged only its failures, so a working award left no
    ; trace on our side at all and had to be reconstructed from SkyrimNet own
    ; log. That is backwards: the successes are what the tuning is judged on.
    ; Report the whole chain, because each step can change the number and the
    ; quadratic pace bug was invisible precisely while only one end was shown -
    ; what the model asked for, what the cap allowed, what the pace applied.
    String moved = ""
    If clamped != mag
        moved = " (model asked " + mag + ", capped at " + cap + ")"
    EndIf
    If magnitude != clamped && paid == 0
        moved = moved + " -> " + magnitude + " applied (Bond Pace: " + \
            SkyrimNetApi.GetConfigString(CFG(), "bondPace", "Normal") + ")"
    EndIf
    Diag(LOG_INFO(), "Moment for " + akActor.GetDisplayName() + ": " + \
        clamped + " pts" + moved + " - " + asReason)
    If paid != 0
        SNRom_Native.JoinMoment(akActor)
    EndIf

    Ledger(akActor, "moment", asActivity, magnitude, 1, asReason)
EndFunction

Function UnsparkActor(Actor akActor)
    { Return someone to the PLATONIC ladder without touching bond depth.

      Written 2026-08-04 because five NPCs crossed into romance during the
      period when the first-ever spark assessment ran with an UNBOUNDED window
      - watermark 0.0 meant it judged an NPC's entire history at once, diary
      included, and almost always said yes. The tenure gate fixed that going
      forward; it could do nothing about the ones already across, and nothing
      in the mod could undo a spark at all.

      DEPTH IS DELIBERATELY UNTOUCHED. Points and tier are what they earned
      together and none of that is in question - what is being corrected is the
      KIND of bond, not its size. Dropping points here would punish the NPC for
      our scheduling bug and would also be the one direction that is hard to
      justify to the player, who watched those points accumulate.

      THE WATERMARK RESET IS THE POINT, not an extra. Clearing the flag alone
      just lets them re-cross on the very next assessment, judged once more on
      the same accumulated history that crossed them the first time. Stamping
      SNRom_LastSparkCheck to NOW means the next judgment sees only what
      happens from here - which is the question actually worth asking.

      Safe to call on someone who never sparked; it just resets their window. }
    If akActor == None || !_ready
        Return
    EndIf
    String who = akActor.GetDisplayName()
    Bool was = StorageUtil.GetIntValue(akActor, "SNRom_Sparked", 0) == 1
    StorageUtil.UnsetIntValue(akActor, "SNRom_Sparked")
    ApiTouch(akActor)
    StorageUtil.UnsetFloatValue(akActor, "SNRom_SparkedAt")
    ApiTouch(akActor)
    ; Also clear the seeding exemption, or they skip the tenure gate and are
    ; re-judged within one tick instead of after the wait everyone else serves.
    StorageUtil.UnsetIntValue(akActor, "SNRom_SeedRomantic")
    StorageUtil.SetFloatValue(akActor, "SNRom_LastSparkCheck", Utility.GetCurrentGameTime())
    ; Re-arm the tenure gate from now, so they must travel together again before
    ; romance can even be considered. Without this, EnrolledAt is months old and
    ; the gate is already satisfied.
    StorageUtil.SetFloatValue(akActor, "SNRom_EnrolledAt", Utility.GetCurrentGameTime())
    If was
        Diag(LOG_INFO(), "Un-sparked " + who + " - back on the platonic ladder at tier " + \
            TierOf(akActor) + " with points intact. Spark window reset to now; " + \
            "the tenure gate must be served again before romance can be judged.")
    Else
        Diag(LOG_INFO(), "Spark window reset for " + who + " (was not sparked)")
    EndIf
EndFunction

; ---------------------------------------------------------------------------
; The player's stance
;
; ENDING A ROMANCE CAN BE ONE-SIDED; STARTING ONE CANNOT. The author's rule, and it
; exposed a flaw that was already shipping: the spark assessor deliberately
; judges ONE side ("it does not matter whether the player feels anything -
; unrequited is a real answer"), which is correct. But the moment it said YES,
; the bond prompt switched her to the romantic ladder, and by tier 4 that ladder
; says "you love them, and it is not a secret between you - speak to them as a
; lover, with claim". Her one-sided feeling became a mutual relationship and
; nobody ever asked the player.
;
; The lower romantic rungs were always fine - tier 0 is "you have not named it,
; even to yourself; say nothing of it directly", which is exactly right for
; unrequited. It is the top of the ladder that assumed an answer.
;
; So the spark is not the wrong mechanism, it was missing its counterpart. This
; is that counterpart, and it gates tier 4+ the same way romanceOk already does
; for orientation - the difference being WHY the door does not open: not "the
; shape of who you are" but "you asked, and they answered".
; ---------------------------------------------------------------------------
Int Function STANCE_DECLINED() Global
    Return -1
EndFunction
Int Function STANCE_UNANSWERED() Global
    Return 0
EndFunction
Int Function STANCE_ACCEPTED() Global
    Return 1
EndFunction

; ===========================================================================
; Points - ours (design 6.4, 8.4, 9.1; WP4, and the cut in 2.0)
;
; A bond's depth lives in THIS mod's co-save: StorageUtil Int SNRom_Points
; per actor, which rolls back with the save the way players expect. Romantasy
; is read once per actor, by the import, and never written.
;
; THREE RULES, and a grep proves each:
;   - PointsOf is how anything reads depth. Only RomantasyPoints reads
;     Romantasy's number, and only the import and PointsOf's read-through
;     for someone not yet imported call it.
;   - ApplyDepth is how anything CHANGES depth, and the consent gate for
;     earned awards lives inside it (9.1).
;   - StorePoints is the only write to SNRom_Points; ApplyDepth and
;     ImportPoints are its only callers, and each keeps SNRom_Bond's rank in
;     step (SyncBondRank).
; ===========================================================================

Int Function DEPTH_WITHHELD() Global
    { What ApplyDepth returns when the consent gate held an earned award
      short of Lover instead of writing it. Written is 1, refused 0. }
    Return -1
EndFunction

Int Function TierForPoints(Int aiPoints) Global
    { The tier, -3 Enemy to 5 Spouse, from points. 500 points a rung, as
      Romantasy's level was (LevelNumberForPoints in its RomanceManager.cpp).

      BELOW ZERO (2.2, WP-N), MIRRORED. Stranger is the neutral band from
      -499 to 499: Disliked starts at -500, as Acquaintance starts at 500, so
      one slight against someone just met never makes them dislike the
      player. Resentful from -1000, Enemy from -1500 to the floor
      (POINTS_FLOOR, -2000). }
    If aiPoints <= -1500
        Return -3
    ElseIf aiPoints <= -1000
        Return -2
    ElseIf aiPoints <= -500
        Return -1
    ElseIf aiPoints >= 2500
        Return 5
    ElseIf aiPoints >= 2000
        Return 4
    ElseIf aiPoints >= 1500
        Return 3
    ElseIf aiPoints >= 1000
        Return 2
    ElseIf aiPoints >= 500
        Return 1
    EndIf
    Return 0
EndFunction

String Function TierName(Int aiTier) Global
    { The rung's name, as Romantasy's GetLevelName spelled it for the same
      points (LevelNameForPoints). The platonic track's own names are the
      dashboard's; this is the ladder the prompts and the log have always
      used. }
    ; BELOVED, not Spouse (wpm50, the author): the top romantic rung is
    ; depth, not a wedding. "Spouse" told everyone at it they were married to
    ; the player; the commitment says whether they are.
    If aiTier >= 5
        Return "Beloved"
    ElseIf aiTier == 4
        Return "Lover"
    ElseIf aiTier == 3
        Return "Confidant"
    ElseIf aiTier == 2
        Return "Friend"
    ElseIf aiTier == 1
        Return "Acquaintance"
    ElseIf aiTier == -1
        Return "Disliked"
    ElseIf aiTier == -2
        Return "Resentful"
    ElseIf aiTier <= -3
        Return "Enemy"
    EndIf
    Return "Stranger"
EndFunction

Int Function POINTS_FLOOR() Global
    { The lowest a bond goes (2.2, WP-N): the bottom of Enemy, 500 below where
      it starts, as every rung is 500 wide. Further harm is recorded in the
      history but moves nothing. Until 2.2 the floor was 0, as Romantasy
      clamped it, and someone the player had wronged read as a Stranger. }
    Return -2000
EndFunction

Int Function TierOf(Actor akActor) Global
    Return TierForPoints(PointsOf(akActor))
EndFunction

Bool Function RomantasyReadable() Global
    { Whether Romantasy may be called at all this session: StartPointsImport
      asked Game.IsPluginInstalled, which cannot fail the way a call to a
      missing native does. EVERY Romantasy call in this mod is behind it. }
    Return StorageUtil.GetIntValue(None, "SNRom_RomantasyReadable", 0) == 1
EndFunction

Int Function RomantasyPoints(Actor akActor) Global
    { THE ONE READ OF ROMANTASY'S NUMBER, for the import and for PointsOf's
      read-through before it. 0 when Romantasy is not installed, without
      calling it. }
    If !RomantasyReadable()
        Return 0
    EndIf
    Return Romantasy.GetPoints(akActor)
EndFunction

Bool Function PointsImported(Actor akActor) Global
    Return akActor != None && StorageUtil.GetIntValue(akActor, "SNRom_PointsImported", 0) == 1
EndFunction

Int Function PointsOf(Actor akActor) Global
    { A bond's depth. Ours once the actor is imported.

      BEFORE THE IMPORT, ROMANTASY'S NUMBER where it is installed, read
      through and never written here: until then Romantasy holds the only
      copy, and returning 0 would make every gate think a long bond had just
      begun. The one-time import, or the first change (ApplyDepth), brings
      them over. Without Romantasy, 0 - which the import then adopts. }
    If akActor == None
        Return 0
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_PointsImported", 0) == 1
        Return StorageUtil.GetIntValue(akActor, "SNRom_Points", 0)
    EndIf
    Return RomantasyPoints(akActor)
EndFunction

Function StorePoints(Actor akActor, Int aiPoints)
    { THE ONLY WRITE TO SNRom_Points. Callers: ApplyDepth and ImportPoints. }
    StorageUtil.SetIntValue(akActor, "SNRom_Points", aiPoints)
    ApiTouch(akActor)
EndFunction

Function SyncBondRank(Actor akActor)
    { SNRom_Bond's rank IS the tier, for everything that reads bond state
      without Papyrus. Called after every write of the points, never between
      a write and its stamp (SetFactionRank waits a frame). Only for the
      enrolled: membership is enrollment, and SetFactionRank would add them. }
    If _bond != None && IsEnrolled(akActor)
        ; READ AGAIN AFTER WRITING. SetFactionRank waits a frame, so two
        ; changes to one person close together each set the ranks from the
        ; tier they saw, and the slower one can land last with a stale tier
        ; (seen 2026-10-07: tier -1 with SNRom_Enmity at 2, after five changes
        ; ran at once). Whoever writes last checks the tier is still the one it
        ; wrote, and writes again if not.
        Int tier = TierOf(akActor)
        ; The highest tier they ever held (2.2), so 0330 can tell a stranger
        ; from someone who was close once (Estranged) and a grudge from a
        ; broken bond. Starts at whatever they hold the first time this runs.
        If tier > StorageUtil.GetIntValue(akActor, "SNRom_PeakTier", -9)
            StorageUtil.SetIntValue(akActor, "SNRom_PeakTier", tier)
        EndIf
        Int tries = 0
        While tries < 3
            akActor.SetFactionRank(_bond, BondRankFor(tier))
            SyncEnmity(akActor, tier)
            Int now = TierOf(akActor)
            If now == tier
                Return
            EndIf
            tier = now
            tries += 1
        EndWhile
    EndIf
EndFunction

Int Function BondRankFor(Int aiTier) Global
    { SNRom_Bond's rank for a tier: the tier, never below 0 (see _enmity). }
    If aiTier < 0
        Return 0
    EndIf
    Return aiTier
EndFunction

Function SyncEnmity(Actor akActor, Int aiTier)
    { SNRom_Enmity follows the negative tiers: rank 1-3 below Stranger, out of
      the faction otherwise. Asks before it writes, so a bond that never goes
      below zero costs one read. }
    If _enmity == None || akActor == None
        Return
    EndIf
    If aiTier < 0
        If !akActor.IsInFaction(_enmity)
            akActor.AddToFaction(_enmity)
        EndIf
        akActor.SetFactionRank(_enmity, -aiTier)
    ElseIf akActor.IsInFaction(_enmity)
        akActor.RemoveFromFaction(_enmity)
    EndIf
EndFunction

Function AnnounceTier(Actor akActor, Int aiFrom, Int aiTo, String asKind, String asReason)
    { A bond crossed a tier, up or down. The author's rule (2026-10-01,
      design question 4), in two halves:

      ON SCREEN, FOR THE PLAYER, up and down - but never in combat, in an
      OStim or SexLab scene, or while paused. Worded here and handed to the
      DLL, which holds it until the player can see it (native/src/Notices.h)
      and sends it back to OnShowNotice. Without the DLL, shown at once.

      IN THEIR HEAD, FOR THE CHARACTER ALONE: a private thought
      (SkyrimNetApi.GenerateNPCThought), which surfaces in their own later
      prompts. Nobody nearby hears anything - Romantasy's narration trigger
      is gone. ThoughtHint words it, and says nothing for the changes that
      are not a change of heart.

      The tier is named on the track the player is shown (ShownTierName), so
      a feeling nobody has spoken is not announced as one. }
    String name = akActor.GetDisplayName()
    String tierName = ShownTierName(akActor, aiTo)
    ; KEY AND ENGLISH, NOT FINISHED WORDS (2.4, WP-N): the DLL words the notice
    ; when it SHOWS it, so one held while the game is paused follows a change
    ; of language (seen: German after a switch to Arabic).
    String pair = ""
    ; Below Stranger (2.2, WP-N) a bond does not deepen or cool: it sours,
    ; and climbing back is ill feeling easing, not closeness growing.
    If asKind == "seed"
        pair = Tk("notice.seeded", "Your history with {0} reads as {1}")
    ElseIf aiTo > aiFrom && aiFrom < 0 && aiTo <= 0
        ; Only while it stays at or below Stranger: a climb that carries past
        ; it deepened (Iddra, Disliked to Lover in one step, read "eased:
        ; Ally" in testing, 2026-10-07).
        pair = Tk("notice.eased", "{0}'s ill feeling toward you eased: {1}")
    ElseIf aiTo > aiFrom
        pair = Tk("notice.deepened", "Your bond with {0} deepened: {1}")
    ElseIf aiTo < 0
        pair = Tk("notice.soured", "Your bond with {0} soured: {1}")
    Else
        pair = Tk("notice.cooled", "Your bond with {0} cooled: {1}")
    EndIf
    String noticeKey = StringUtil.Substring(pair, 0, StringUtil.Find(pair, "|"))
    String english = StringUtil.Substring(pair, StringUtil.Find(pair, "|") + 1)
    If _dashNatives >= 12
        SNRom_Native.AnnounceKey(noticeKey, english, name, TierKey(tierName), tierName)
    ElseIf _dashNatives >= 5
        SNRom_Native.Announce(Tr(noticeKey, english, name, TierWord(tierName)))
    Else
        Debug.Notification(Tr(noticeKey, english, name, TierWord(tierName)))
    EndIf
    String hint = ThoughtHint(asKind, aiTo > aiFrom, asReason)
    If hint != ""
        Int rc = SkyrimNetApi.GenerateNPCThought(akActor, hint)
        If rc != 0
            Diag(LOG_WARN(), "Tier thought for " + name + " was not generated (rc=" + rc + \
                "); the change stands, only the private thought is missing.", True)
        EndIf
    EndIf
    ; QUIET: with logNotifications on, a loud line would put the notice on
    ; screen at once, through the mirror, and the hold would be for nothing.
    Diag(LOG_INFO(), "Tier " + aiFrom + " -> " + aiTo + " for " + name + " (" + asKind + "): " + noticeKey + " " + tierName, True)
EndFunction

String Function Tr(String asKey, String asEnglish, String a0 = "", String a1 = "") Global
    { THE PLAYER'S WORDS IN THE PLAYER'S LANGUAGE (2.3, WP-L). The text for a
      key from the DLL's table for the Language setting (native/src/L10n.h),
      or asEnglish when there is none; the placeholders 0 and 1, in braces,
      filled from a0 and a1.
      Only for what the player READS - notices, answers to a keypress, the
      question box. What the model reads (thoughts, memory events, prompt
      context) stays English, as SkyrimNet's own records do.

      tools/gen-l10n.ps1 finds every Tr call's key and English and writes them to
      l10n/en.json, the translators' template, so keep both literals on the
      same line as the call. An older DLL (before natives v11) has no table:
      the English is filled here instead. }
    ; SNRom_Native.Version waits a frame (it is not callable from a tasklet):
    ; the bootstrap keeps its answer in SNRom_NativesV instead, so a library
    ; of 162 block texts does not cost 162 frames.
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) >= 11
        Return SNRom_Native.Text(asKey, asEnglish, a0, a1)
    EndIf
    String s = SNRom_Decorators.ReplaceAll(asEnglish, "{0}", a0)
    Return SNRom_Decorators.ReplaceAll(s, "{1}", a1)
EndFunction

String Function Tk(String asKey, String asEnglish) Global
    { A key and its English as one "key|English" string, for text worded
      later (AnnounceKey). Named so tools/gen-l10n.ps1 collects it as it
      collects Tr. }
    Return asKey + "|" + asEnglish
EndFunction

String Function TierKey(String asName) Global
    { A tier's l10n key, for a notice worded when shown (2.4, WP-N). }
    If asName == "Beloved"
        Return "tier.beloved"
    ElseIf asName == "Lover"
        Return "tier.lover"
    ElseIf asName == "Confidant"
        Return "tier.confidant"
    ElseIf asName == "Friend"
        Return "tier.friend"
    ElseIf asName == "Acquaintance"
        Return "tier.acquaintance"
    ElseIf asName == "Best Friend"
        Return "tier.bestFriend"
    ElseIf asName == "Ally"
        Return "tier.ally"
    ElseIf asName == "Disliked"
        Return "tier.disliked"
    ElseIf asName == "Resentful"
        Return "tier.resentful"
    ElseIf asName == "Enemy"
        Return "tier.enemy"
    EndIf
    Return "tier.stranger"
EndFunction

String Function TierWord(String asName) Global
    { A tier's name as the player reads it (Tr). The English name stays the
      log's and the prompts'. }
    If asName == "Beloved"
        Return Tr("tier.beloved", "Beloved")
    ElseIf asName == "Lover"
        Return Tr("tier.lover", "Lover")
    ElseIf asName == "Confidant"
        Return Tr("tier.confidant", "Confidant")
    ElseIf asName == "Friend"
        Return Tr("tier.friend", "Friend")
    ElseIf asName == "Acquaintance"
        Return Tr("tier.acquaintance", "Acquaintance")
    ElseIf asName == "Best Friend"
        Return Tr("tier.bestFriend", "Best Friend")
    ElseIf asName == "Ally"
        Return Tr("tier.ally", "Ally")
    ElseIf asName == "Disliked"
        Return Tr("tier.disliked", "Disliked")
    ElseIf asName == "Resentful"
        Return Tr("tier.resentful", "Resentful")
    ElseIf asName == "Enemy"
        Return Tr("tier.enemy", "Enemy")
    EndIf
    Return Tr("tier.stranger", "Stranger")
EndFunction

String Function ShownTierName(Actor akActor, Int aiTier)
    { The tier's name on the track the PLAYER is shown, by the dashboard's
      rule (native/src/Model.cpp, Track): the romantic ladder only for a
      mutual romance or a recorded engagement or marriage; the friendship
      ladder otherwise - including for a feeling nobody has spoken. Reads
      MARAS and the applicability, which wait for frames: only on a tier
      change. }
    Bool romantic = False
    If SNRom_Decorators.RomanceApplicability(akActor) == 0
        romantic = (SNRom_Decorators.IsSparked(akActor) && \
            StorageUtil.GetIntValue(akActor, "SNRom_PlayerStance", 0) == STANCE_ACCEPTED()) || \
            CommitmentState(akActor) >= 2
    EndIf
    If romantic
        Return TierName(aiTier)
    EndIf
    If aiTier >= 5
        Return "Best Friend"
    ElseIf aiTier == 4
        Return "Ally"
    EndIf
    Return TierName(aiTier)
EndFunction

String Function ThoughtHint(String asKind, Bool abUp, String asReason)
    { What the character privately notices when their bond crosses a tier, or
      "" for no thought: a seed or an import is a reading, not a change of
      heart; a spark has its own thought (ApplySpark); a marriage is its own
      event. No tier names - those are the player's bookkeeping, not how
      anyone thinks of someone. }
    ; A DEVELOPER TOOL'S CHANGE IS NOT AN EVENT IN THEIR LIFE (2.2). The
    ; thought would be kept in their memories - "what did it: Developer tool:
    ; shifted by -900" - long after the test is over.
    If asKind == "seed" || asKind == "import" || asKind == "spark" || asKind == "married" || \
       asKind == "ceiling" || asKind == "dev"
        Return ""
    EndIf
    String player = Game.GetPlayer().GetDisplayName()
    If asKind == "accepted"
        Return player + " has said yes to what is between you. Let it settle in: you are not only hoping now."
    ElseIf asKind == "declined"
        Return player + " has turned you down. It stings, and you hold yourself a little further off than you did."
    ElseIf asKind == "ended"
        Return "It is over between you and " + player + ". " + asReason
    ElseIf asKind == "released"
        If abUp
            Return "You realise " + player + " has come to matter more to you than before."
        EndIf
        Return ""
    EndIf
    If abUp
        Return "You realise " + player + " has come to matter more to you than before. What brought it home: " + asReason
    EndIf
    Return "Something has cooled between you and " + player + "; you hold them a little further off than you did. " + \
        "What did it: " + asReason
EndFunction

Event OnShowNotice(String asEventName, String asText, Float afNumArg, Form akSender)
    { The DLL's go-ahead for a held tier notice (AnnounceTier): the player is
      out of combat, out of a scene and not paused. }
    If asText != ""
        Debug.Notification(asText)
    EndIf
EndEvent

Function RecordHistory(Actor akActor, String asKind, Int aiDelta, Int aiTotal, String asReason)
    { One change to a bond, for the dashboard's history: kept by the DLL in
      the co-save, so it rolls back with the save (native/src/History.h).
      Called by ApplyDepth and ImportPoints only. One native, callable from
      tasklets, so it does not wait a frame. Without the DLL nothing is kept,
      and nothing else depends on it. }
    If _dashNatives >= 5 && akActor != None
        SNRom_Native.RecordChange(akActor, asKind, aiDelta, aiTotal, asReason)
    EndIf
EndFunction

String Function UndoChange(Actor akActor, Int aiIndex, Int aiDelta, Int aiTotal)
    { Dashboard: one change taken back, as if it never happened (the author,
      2026-10-25). Illdi was hurt by a shout the player let slip; the player
      deleted SkyrimNet's events of it rather than load a save, and the bond
      still held what it cost: "I was terrified and physically hurt...".

      The change leaves the history (SNRom_Native.RemoveChange, which checks
      it is still the one shown) and its points are taken back. Whatever the
      tier does follows, quietly: no announcement, as nothing happened.
      Rising lifts an earlier no to a proposal, as any rise does; falling
      below Stranger ends a romance, as any fall does. Nothing else the change
      set off is undone: SkyrimNet's events and memories of it are the
      player's to delete there, and the ledger keeps both rows, the change and
      its undoing. The consent gate is not consulted: undoing a fall returns
      the bond to where it stood. }
    If akActor == None
        Return "Nobody to undo a change for."
    EndIf
    String who = akActor.GetDisplayName()
    If _dashNatives < 27
        Return Tr("act.undo.needsDll", "Undoing a change needs the Relationships DLL from the same release.")
    EndIf
    If !SNRom_Native.RemoveChange(akActor, aiIndex, aiDelta, aiTotal)
        Return Tr("act.undo.gone", "That change is no longer in {0}'s history as it was shown. Open the dashboard again and try once more.", who)
    EndIf
    Int was = StorageUtil.GetIntValue(akActor, "SNRom_Points", 0)
    Int now = was - aiDelta
    If now < POINTS_FLOOR()
        now = POINTS_FLOOR()
    EndIf
    StorePoints(akActor, now)
    SyncBondRank(akActor)
    Int fromTier = TierForPoints(was)
    Int toTier = TierForPoints(now)
    If toTier > fromTier && _dashNatives >= 24
        SNRom_Native.ClearProposalDeclined(akActor)
    EndIf
    If toTier < 0 && fromTier >= 0 && SNRom_Decorators.IsSparked(akActor)
        EndRomance(akActor, "It fell below Stranger when a change was undone")
    EndIf
    LedgerRow(akActor, "undo", "", now - was, 1, "Undone by the player from the dashboard")
    Diag(LOG_INFO(), "Undo: " + who + "'s change of " + aiDelta + " taken back by the player: " + was + " -> " + \
        now + " pts.")
    Return Tr("act.undo.done", "Undone. {0} is at {1} points, as if it never happened.", who, now)
EndFunction

Function JoinBondFaction(Actor akActor)
    { Enrollment's mark on the actor itself: into SNRom_Bond, at their tier.
      The caller sets SNRom_Enrolled, which is what the mod reads. }
    If _bond == None || akActor == None
        Return
    EndIf
    akActor.AddToFaction(_bond)
    Int tier = TierOf(akActor)
    akActor.SetFactionRank(_bond, BondRankFor(tier))
    SyncEnmity(akActor, tier)
EndFunction

Bool Function ImportPoints(Actor akActor, String asWhen)
    { Make one actor's points ours, and stamp them (design 8.4).

      WITH ROMANTASY: copied exactly. Verified before the stamp: ours read
      back, and Romantasy read again, must both equal what was copied. A
      mismatch is an ERROR and leaves them unstamped, still reading
      Romantasy's number, to be tried again.

      WITHOUT IT: adopted at 0, and unseeded, so the next seed reads them
      from their history instead (8.3: "the playthrough is simply un-migrated
      and everyone is seeded from the record"). For someone enrolled in 2.0,
      who never had Romantasy points, that is simply where a bond starts.

      Returns True when they are ours, including already. }
    If akActor == None
        Return False
    EndIf
    If PointsImported(akActor)
        Return True
    EndIf
    If !RomantasyReadable()
        StorePoints(akActor, 0)
        StorageUtil.SetIntValue(akActor, "SNRom_PointsImported", 1)
        StorageUtil.UnsetIntValue(akActor, "SNRom_Seeded")
        SyncBondRank(akActor)
        ; Lines only for someone the one-time import started over, whose
        ; history this explains. Anyone enrolled in 2.0 simply starts at 0, and
        ; an "import" row naming Romantasy would be wrong for every one of them.
        If asWhen == "in the one-time import"
            RecordHistory(akActor, "import", 0, 0, "Started over: Romantasy was not installed")
            Diag(LOG_INFO(), akActor.GetDisplayName() + "'s points start from 0 " + asWhen + \
                " (no Romantasy to bring them from); the next seed reads them from their history.", True)
            LedgerRow(akActor, "import", "", 0, 1, "Started from 0 without Romantasy")
        Else
            Diag(LOG_INFO(), akActor.GetDisplayName() + "'s bond starts at 0 pts.", True)
        EndIf
        Return True
    EndIf
    ; READ TWICE, THEN WRITE AND STAMP WITH NOTHING BETWEEN. Romantasy's read
    ; waits a frame, and while it waits another stack can run - an award whose
    ; ApplyDepth imports this same actor and writes. So the stamp is checked
    ; again after each read: if someone else brought them over, their write
    ; stands and this one does nothing. The write, the stamp and the
    ; read-back are StorageUtil calls, which do not wait, so no other stack can
    ; land between them.
    Int theirs = RomantasyPoints(akActor)
    Int again = RomantasyPoints(akActor)
    If PointsImported(akActor)
        Return True
    EndIf
    If again != theirs
        Diag(LOG_ERROR(), "Import of " + akActor.GetDisplayName() + " did not verify: Romantasy read " + \
            theirs + " then " + again + " while it was being copied. Left unstamped; tried again next time.")
        Return False
    EndIf
    StorePoints(akActor, theirs)
    StorageUtil.SetIntValue(akActor, "SNRom_PointsImported", 1)
    Int ours = StorageUtil.GetIntValue(akActor, "SNRom_Points", -1)
    If ours != theirs
        StorageUtil.UnsetIntValue(akActor, "SNRom_PointsImported")
        Diag(LOG_ERROR(), "Import of " + akActor.GetDisplayName() + " did not verify: wrote " + theirs + \
            ", read back " + ours + ". Left unstamped; tried again next time.")
        Return False
    EndIf
    SyncBondRank(akActor)
    ; Only when there was something to bring: Romantasy answers 0 for a new
    ; companion it never tracked, which is just where their bond starts.
    If theirs > 0
        RecordHistory(akActor, "import", theirs, theirs, "Brought over from Romantasy")
    EndIf
    ; Quiet: the one-time import writes this for every character, and the
    ; notification mirror would queue one toast each (reported on the first
    ; WP4 test). The pass's summary and its Say are what the player sees.
    Diag(LOG_INFO(), "Brought " + akActor.GetDisplayName() + " over " + asWhen + ": Romantasy " + \
        theirs + " -> ours " + ours + " pts.", True)
    LedgerRow(akActor, "import", "", theirs, 1, "Brought over from Romantasy")
    Return True
EndFunction

Int Function ApplyDepth(Actor akActor, Int aiDelta, String asReason, Bool abShowLevelUp, String asKind)
    { THE ONE PLACE A BOND'S DEPTH CHANGES (design 9.1). Every award, seed,
      release, setback and clamp comes through here, and nothing else
      writes SNRom_Points.

      THE CONSENT GATE LIVES HERE, FOR EVERY INCREASE (2.0, design 9.2):
      HoldShortOfLover withholds and banks anything that would carry an
      unanswered romance into Lover, and this returns DEPTH_WITHHELD instead
      of writing. In 1.x it guarded earned awards only, with a reactive
      ceiling behind it for the rest - Romantasy's own scoring among them -
      and that ceiling's clawbacks were the splashes and refusals 2.0 set out
      to end. With every write here, one preventive check covers them all.
      The single exception is a marriage ("married"): the proposal and its
      acceptance ARE the answer.

      abShowLevelUp: whether a tier this change crosses is announced - on
      screen when the player can see it, and to the character alone as a
      private thought (AnnounceTier).

      asKind: what happened, in one word ("moment", "talk", "seed"...), for
      the bond's history (RecordHistory): every change that lands, and every
      earned award the gate withholds, is recorded here, so the history can
      never miss one the way the ledger missed seeds and marriages.

      NEVER REFUSED FOR WHERE SOMEONE IS. The one refusal is an actor whose
      Romantasy points could not be verified mid-copy (ImportPoints), because
      writing 0 plus the change would lose what Romantasy holds.

      Returns 1 written, DEPTH_WITHHELD, or 0 refused. }
    If akActor == None
        Return 0
    EndIf
    If !PointsImported(akActor) && !ImportPoints(akActor, "at its first change")
        Return 0
    EndIf
    If asKind != "married" && HoldShortOfLover(akActor, aiDelta)
        RecordHistory(akActor, "withheld", aiDelta, StorageUtil.GetIntValue(akActor, "SNRom_Points", 0), asReason)
        Return DEPTH_WITHHELD()
    EndIf
    If aiDelta == 0
        Return 1
    EndIf
    ; Never below the floor (2.2, WP-N). Until 2.2 the floor was 0, as
    ; Romantasy clamped (max(0, points + delta)).
    Int was = StorageUtil.GetIntValue(akActor, "SNRom_Points", 0)
    Int now = was + aiDelta
    If now < POINTS_FLOOR()
        now = POINTS_FLOOR()
    EndIf
    StorePoints(akActor, now)
    SyncBondRank(akActor)
    If now != was
        RecordHistory(akActor, asKind, now - was, now, asReason)
        Int fromTier = TierForPoints(was)
        Int toTier = TierForPoints(now)
        ; A DEEPER BOND LIFTS A NO (Marriage::ClearDeclined): a proposal turned
        ; down before may be asked for again once the tier has risen.
        If toTier > fromTier && _dashNatives >= 24
            SNRom_Native.ClearProposalDeclined(akActor)
        EndIf
        If abShowLevelUp && fromTier != toTier
            AnnounceTier(akActor, fromTier, toTier, asKind, asReason)
        EndIf
        ; A ROMANCE DOES NOT SURVIVE DISLIKE (2.2, WP-N). Crossing below
        ; Stranger ends it, by the same path as RomanceEndIt. EndRomance's own
        ; cap only ever lowers, so from here it writes nothing back, and this
        ; cannot recurse. A marriage MARAS recorded stays a fact; only the
        ; romance on our ladder ends.
        If toTier < 0 && fromTier >= 0 && SNRom_Decorators.IsSparked(akActor)
            EndRomance(akActor, "It fell below Stranger: " + asReason)
        EndIf
    EndIf
    Return 1
EndFunction

Function StartPointsImport()
    { Bootstrap. The two one-time passes a save needs on its way to 2.0, on
      their own stack via a ModEvent, so a large roster never holds up the
      rest of the bootstrap (OnImportPoints). Also records whether Romantasy
      can be read at all this session (RomantasyReadable).

      POINTS ONLY. Romantasy's likes and dislikes are not brought over: they
      name game statistics ("Dungeons Cleared"), routing on them fired once in
      180 awards (design 4.0), and phase 5 re-authors everyone's preferences
      against our own vocabulary. The author decided 2026-09-30 that nothing
      of Romantasy's preferences carries into Relationships. }
    ; The faction FIRST: && short-circuits, so GetApiVersion is never called
    ; when Romantasy is absent - nor when a header-only stub of its plugin
    ; stands in so a save that needed it still loads. The stub has no records,
    ; and Romantasy's scripts are gone with the rest of it.
    Bool readable = RomantasyFaction() != None && Romantasy.GetApiVersion() > 0
    StorageUtil.SetIntValue(None, "SNRom_RomantasyReadable", readable as Int)
    If StorageUtil.GetIntValue(None, "SNRom_Migrated", 0) == 1 && \
       StorageUtil.GetIntValue(None, "SNRom_BondFactionPass", 0) == 1 && \
       StorageUtil.GetIntValue(None, "SNRom_AuthoredFlagPass", 0) == 1 && \
       StorageUtil.GetIntValue(None, "SNRom_LoverLinePass", 0) == 1
        Return
    EndIf
    SendModEvent("SNRom_ImportPoints")
EndFunction

Event OnImportPoints(String asEventName, String asStrArg, Float afNumArg, Form akSender)
    { The one-time passes, in order: the points import (ImportEveryone), the
      move into SNRom_Bond (MoveToBondFaction), and the repair of the
      authored flag (RepairAuthoredFlags). Each is stamped only when it
      finished, so an interrupted one resumes on the next load. }
    If _importing
        Return
    EndIf
    _importing = True
    If StorageUtil.GetIntValue(None, "SNRom_Migrated", 0) != 1
        ImportEveryone()
    EndIf
    If StorageUtil.GetIntValue(None, "SNRom_BondFactionPass", 0) != 1
        MoveToBondFaction()
    EndIf
    If StorageUtil.GetIntValue(None, "SNRom_AuthoredFlagPass", 0) != 1
        RepairAuthoredFlags()
    EndIf
    ; After the import, so the points it reads are ours.
    If StorageUtil.GetIntValue(None, "SNRom_LoverLinePass", 0) != 1 && \
       StorageUtil.GetIntValue(None, "SNRom_Migrated", 0) == 1
        RestoreLoverLine()
    EndIf
    _importing = False
EndEvent

Function ImportEveryone()
    { The one-time import itself (design 8.4). Resumable, never repeated:
      whoever is already stamped is skipped, and SNRom_Migrated - written
      only once every roster member is stamped and verified - stops
      it running on any save made afterwards.

      A save made BEFORE the import has no stamp and genuinely has not been
      brought over, so it is, once, from its own numbers. The playthrough's
      store remembers an import happened, which is how its notification says
      "an older save" rather than looking like a repeat.

      WITHOUT ROMANTASY everyone is adopted at 0 and re-read from their
      history as the seed reaches them (ImportPoints). Loud, because the only
      way back is a save from before it, loaded with Romantasy installed. }
    Bool readable = RomantasyReadable()
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int brought = 0
    Int already = 0
    Int failed = 0
    Int skipped = 0
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        ; THE DEAD ARE BROUGHT OVER TOO. Their points are the history the
        ; dashboard shows, and after the cut Romantasy's copy is gone. The
        ; first WP4 test build skipped them.
        If a == None
            skipped += 1
        ElseIf PointsImported(a)
            already += 1
        ElseIf ImportPoints(a, "in the one-time import")
            brought += 1
        Else
            failed += 1
        EndIf
        i += 1
    EndWhile
    If failed > 0
        Diag(LOG_ERROR(), "Import incomplete: " + failed + " did not verify and keep reading " + \
            "Romantasy's number until the next load tries again. " + brought + " brought over.")
        Return
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_Migrated", 1)
    String store = StoreFile()
    Bool before = JsonUtil.GetIntValue(store, "SNRom_PointsImportedOnce", 0) == 1
    JsonUtil.SetIntValue(store, "SNRom_PointsImportedOnce", 1)
    JsonUtil.Save(store)
    Int total = brought + already
    If !readable
        Diag(LOG_WARN(), "Import done WITHOUT Romantasy: " + brought + " start from 0 and are re-read " + \
            "from their history as the seed reaches them; " + already + " were already ours, " + skipped + \
            " skipped (no longer in the game). To bring Romantasy's points over instead, load a save " + \
            "from before this one with Romantasy installed.")
        If brought > 0
            Say(Tr("say.importNoRomantasy", "Romantasy isn't installed, so {0} companions start over and are re-read from their history.", brought as String))
        EndIf
        Return
    EndIf
    Diag(LOG_INFO(), "Import done: " + brought + " brought over, " + already + " already ours, " + \
        skipped + " skipped (no longer in the game). Nobody brought over is read from Romantasy again; " + \
        "anyone enrolled later is brought over at their first change.")
    If brought > 0
        If before
            Say(Tr("say.importOlder", "An older save: brought {0} companions over from Romantasy, from this save's own points.", total as String))
        Else
            Say(Tr("say.imported", "Brought {0} companions over from Romantasy.", total as String))
        EndIf
    EndIf
EndFunction

Function RestoreLoverLine()
    { ONE-TIME (SNRom_LoverLinePass), for a save from 1.x: puts any
      unanswered romance standing above the Lover line back on it, holding
      the difference for the answer exactly as the gate does.

      1.x pulled such a bond back with a reactive ceiling after Romantasy's own
      scoring carried it over - and Romantasy refused the pull-back for anyone
      not following, hundreds of times for Iddra and Irgnir. So a 1.x save can
      arrive with an unanswered romance at Lover, the one crossing the
      question exists to govern. From 2.0 nothing can carry one over
      (ApplyDepth withholds), so once is enough.

      A declined companion past the line is reopened first, as the gate does,
      so the question comes back to them as it would have. }
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int restored = 0
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && PointsOf(a) > UNANSWERED_MAX()
            ReopenIfClimbedBack(a, 0)
            Bool sparked = SNRom_Decorators.IsSparked(a)
            If StorageUtil.GetIntValue(a, "SNRom_PlayerStance", 0) == STANCE_UNANSWERED() && \
               (sparked || !SparkDecided(a))
                Int over = PointsOf(a) - UNANSWERED_MAX()
                ; A decrease, so the gate never holds it; recorded like any
                ; change, for the developer view (labels.js CHANGE.ceiling).
                If ApplyDepth(a, -over, "Held at the Lover line until you answer", False, "ceiling") > 0
                    StorageUtil.SetIntValue(a, "SNRom_BankedPoints", \
                        StorageUtil.GetIntValue(a, "SNRom_BankedPoints", 0) + over)
                    If sparked
                        StorageUtil.SetIntValue(a, "SNRom_AskPending", 1)
                    EndIf
                    restored += 1
                    Diag(LOG_INFO(), a.GetDisplayName() + " stood " + over + " pts past the Lover line " + \
                        "unanswered; put back at " + UNANSWERED_MAX() + " and the " + over + " held for the answer.", True)
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    StorageUtil.SetIntValue(None, "SNRom_LoverLinePass", 1)
    If restored > 0
        Diag(LOG_INFO(), restored + " unanswered romances were past the Lover line from 1.x and are back " + \
            "on it, their difference held for the answer.")
    EndIf
EndFunction

Function RepairAuthoredFlags()
    { ONE-TIME (SNRom_AuthoredFlagPass): marks as authored every companion
      whose character was written but whose SNRom_DispositionAuthored says
      otherwise. Found on the 2.0 dashboard, which drew 12 of 122 as
      "not authored yet" while their characters were plainly there.

      Two 1.x paths left it wrong:
      - the character-only re-author never set the flag, so a companion
        wiped with ClearDisposition during development (flag 0) and then
        re-authored that way kept 0 - ten of the twelve;
      - a failed re-author marked an intact character 2, "archetype" -
        fixed at the source in ApplyArchetype.

      THE FLAG IS NOT COSMETIC: the dashboard, BuildCircle and drift all read
      it, so those companions showed as defaults, were left out of the circle
      a new character is made distinct from, and never drifted.

      Evidence of a written character: any character field stored -
      ClearDisposition unsets every one of them, so one present means a
      character was written after it - or a WHY in the store, the evidence
      AuthorDisposition already trusts. StorageUtil and JsonUtil reads only,
      so the walk does not wait on frames. }
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int repaired = 0
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && StorageUtil.GetIntValue(a, "SNRom_DispositionAuthored", 0) != 1
            Bool written = StorageUtil.HasIntValue(a, "SNRom_PhysMinTier") || \
                StorageUtil.HasIntValue(a, "SNRom_Ardor") || \
                StorageUtil.HasIntValue(a, "SNRom_Exclusivity") || \
                StorageUtil.HasIntValue(a, "SNRom_Orientation")
            If written || StoreGetText(a, "Why") != ""
                Int was = StorageUtil.GetIntValue(a, "SNRom_DispositionAuthored", 0)
                StorageUtil.SetIntValue(a, "SNRom_DispositionAuthored", 1)
                repaired += 1
                Diag(LOG_INFO(), a.GetDisplayName() + "'s character was written but marked " + was + \
                    "; marked authored.", True)
            EndIf
        EndIf
        i += 1
    EndWhile
    StorageUtil.SetIntValue(None, "SNRom_AuthoredFlagPass", 1)
    Diag(LOG_INFO(), "Authored flag repaired for " + repaired + " companions whose characters were " + \
        "written but not marked: the dashboard shows them as authored, and they can drift and be " + \
        "compared against again.")
EndFunction

Function MoveToBondFaction()
    { THE CUT'S LAST ACT FOR EACH COMPANION (design 8.1): into SNRom_Bond at
      their tier, and out of ROM_RomanceLevel, the faction 1.x put them in.
      Otherwise a Romantasy left installed keeps scoring them from its own
      economy and splashing its own tier names over a bond it no longer
      holds. That undoes our own enrollment; it writes nothing of Romantasy's.

      ONLY ONCE THEIR POINTS ARE OURS. Romantasy tracks by that faction, and
      nothing says what it does with a record it stops tracking, so anyone
      whose import has not verified keeps it, and the pass is not stamped
      until the next load finishes them.

      Also sets SNRom_Enrolled for the whole roster: that flag is what the
      mod reads for enrollment from 2.0 (IsEnrolled), and companions enrolled
      before it existed never had it. The roster is exactly the enrolled -
      UnenrollActor takes them off it. }
    Faction rom = RomantasyFaction()
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int moved = 0
    Int released = 0
    Int waiting = 0
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None
            StorageUtil.SetIntValue(a, "SNRom_Enrolled", 1)
            ApiTouch(a)
            JoinBondFaction(a)
            moved += 1
            If rom != None && a.IsInFaction(rom)
                If PointsImported(a)
                    a.RemoveFromFaction(rom)
                    released += 1
                Else
                    waiting += 1
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    If waiting > 0
        Diag(LOG_WARN(), "Moved " + moved + " into SNRom_Bond; " + waiting + " stay in Romantasy's faction " + \
            "until their points are ours, and the pass runs again on the next load.")
        Return
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_BondFactionPass", 1)
    Diag(LOG_INFO(), "Moved " + moved + " companions into SNRom_Bond at their tiers; " + released + \
        " released from Romantasy's faction, which no longer tracks them.")
EndFunction

Int Function UNANSWERED_MAX() Global
    { The most an UNANSWERED romance may hold: one point below Lover.

      CORRECTED 2026-09-01. This returned 2499 - one below SPOUSE - on the
      reasoning that the gate should bite where marriage becomes eligible. That
      was the wrong rung, and the author, who designed the ladder, restated it:

        1. Stranger to Confidant: natural progression, no gate.
        2. Crossing into LOVER pops the consent question. Yes -> Lover. No ->
           mid-Friend. Undecided -> held below Lover, asked again later.
        3. Lover to Spouse: natural progression, NO GATE. Crossing into Spouse
           is what makes a formal marriage proposal eligible.

      At 2499 an unanswered romance could occupy the whole of Lover, which is the
      one rung the answer is supposed to govern. The question fired at 2000 and
      then nothing stopped her sitting at 2400 unanswered - a realized romance in
      everything except the record of consent.

      AND THERE IS NO CONSENT GATE AT SPOUSE. A formal proposal and its
      acceptance ARE the consent to marry, and that proposal only becomes
      possible at Spouse. Gating Spouse as well asked the same question twice and
      made the second asking ours rather than the marriage system.

      NOTHING CROSSES IT UNANSWERED from 2.0: ApplyDepth withholds any
      increase that would (HoldShortOfLover), and CheckRomanceQuestion reads
      points PLUS the bank, so the question is owed the moment a withheld
      amount would have carried them over. }
    Return LOVER_MIN() - 1
EndFunction
Bool Function HoldShortOfLover(Actor akActor, Int aiDelta)
    { Should this increase be WITHHELD instead of written? Returns True when
      writing it would carry an unanswered romance from Confidant into Lover.

      FROM 2.0 IT GUARDS EVERY INCREASE, not only earned awards: ApplyDepth
      asks it for each one but a marriage. The 1.x rule below was the
      author's answer to Romantasy scoring on its own, and its reactive
      backstop is gone with Romantasy.

      WITHHELD, NOT WRITTEN-THEN-CORRECTED, and that is the whole point of this
      function. EnforceLoverCeiling has always clawed back after the fact, which
      was invisible while the ceiling sat at 2499 - nothing reached it. Moving the
      ceiling to just under Lover made the correction fire at the crossing for the
      first time and exposed what it costs: Romantasy received 2009, announced
      LOVER, then received -10 and announced Confidant again. The player watched a
      promotion appear and be revoked, and anything reacting to Romantasy's
      tier-change event saw the same false crossing.

      THE AUTHOR'S RULE, and it is deliberately narrow: there is exactly ONE
      moment in normal play where points should not reach Romantasy, and it is
      this one. Everything else - seeding, transfers, ruptures, the Spouse rung -
      writes normally. So this is a targeted check at the earning paths rather
      than a wrapper around every point change, and EnforceLoverCeiling stays
      behind it as a backstop for anything that slips past.

      WHAT HAPPENS TO THE WITHHELD AWARD depends on the answer, and two of the
      three throw it away:
        accepted - granted in full, so the wait costs nothing
        declined  - discarded, because they are dropping to mid-Friend anyway
        deferred  - discarded, and they stay exactly where they are

      Only bites while SPARKED and UNANSWERED, same as the ceiling: a platonic
      bond has no question to answer and must be free to reach Spouse-tier depth. }
    If akActor == None || !_ready || aiDelta <= 0
        Return False
    EndIf
    ; Before the stance test: a declined companion whose award would carry
    ; them back over the line becomes unanswered HERE, so this award is held
    ; and banked like the first time's rather than written and clawed back.
    ReopenIfClimbedBack(akActor, aiDelta)
    If StorageUtil.GetIntValue(akActor, "SNRom_PlayerStance", 0) != STANCE_UNANSWERED()
        Return False
    EndIf
    ; THREE STATES, NOT TWO, and this is the fix for Jarl Laila Law-Giver
    ; crossing into Lover unasked on 2026-09-05.
    ;
    ;   sparked + unanswered  -> hold, and ask the player
    ;   judged platonic       -> let it climb; a friendship owes no answer and
    ;                            must be free to reach Spouse-tier depth
    ;   NOT YET JUDGED        -> hold, and ask the ASSESSOR
    ;
    ; The third state used to fall through to "not sparked, so no question to
    ; answer" and wrote the points. That is right for a bond somebody looked at
    ; and called platonic, and wrong for one nobody has looked at yet. Laila was
    ; enrolled, seeded to 1999 from a diary describing physical intimacy, and
    ; given a 10-point talk award 0.2 game days later - all before the tenure
    ; gate would let the spark assessor near her. She arrived at Lover with the
    ; consent question never raised, which is the one crossing this mod exists
    ; to put a question in front of.
    Bool sparked = SNRom_Decorators.IsSparked(akActor)
    If !sparked && SparkDecided(akActor)
        Return False                            ; judged platonic; depth is free
    EndIf
    Int held = PointsOf(akActor)
    If held + aiDelta <= UNANSWERED_MAX()
        Return False                            ; does not reach the crossing
    EndIf
    ; Hold the withheld amount so acceptance can grant it. Accumulates across
    ; awards only if the player never answers, and both non-acceptance answers
    ; clear it.
    StorageUtil.SetIntValue(akActor, "SNRom_BankedPoints", \
        StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0) + aiDelta)
    If sparked
        ; Level-triggered, so it cannot be lost - but the crossing has not
        ; happened, so ask on the strength of what WOULD have landed rather than
        ; on the total.
        StorageUtil.SetIntValue(akActor, "SNRom_AskPending", 1)
        Diag(LOG_INFO(), "Held " + aiDelta + " pts short of Lover for " + \
            akActor.GetDisplayName() + " - " + held + " + " + aiDelta + " would cross " + \
            UNANSWERED_MAX() + " with the question unanswered. Held, so no tier change - " + \
            "granted in full on yes, discarded otherwise.")
    Else
        ; NO ASK PENDING HERE. The consent question presupposes a spark - asking
        ; "do you want this to become romantic" of a bond nobody has judged puts
        ; the second question first. Ask the assessor instead; whichever way it
        ; answers, ApplySpark or the NO branch settles what happens to the bank.
        Diag(LOG_INFO(), "Held " + aiDelta + " pts short of Lover for " + \
            akActor.GetDisplayName() + " - " + held + " + " + aiDelta + " would cross " + \
            UNANSWERED_MAX() + " and the spark has not been judged yet. Asking the " + \
            "assessor first; held, so no tier change.")
        RequestSparkNow(akActor)
    EndIf
    Return True
EndFunction



Function AcceptRomance(Actor akActor)
    { The player says yes. Only this opens tier 4+ as a realized romance. }
    SetStance(akActor, STANCE_ACCEPTED(), "accepted")
    If akActor == None || !_ready
        Return
    EndIf
    ; Release whatever the gate held back. Doing this AFTER the stance write
    ; matters: HoldShortOfLover reads the stance, and ApplyDepth asks it for
    ; every increase, so releasing first would be held straight back again.
    Int banked = StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0)
    If banked <= 0
        Return
    EndIf
    ; NOT ScaleAward: the other half of the ceiling round trip. The player watched
    ; these accrue and was promised them back, whole.
    ;
    ; THE BANK IS CLEARED ONLY ONCE THE RELEASE HAS LANDED. It used to be
    ; cleared first, so when Romantasy refused - anyone not following at the
    ; moment of the yes - the banked points were simply gone. Ours does not
    ; refuse for that; if the write fails at all, the bank stays for the next
    ; acceptance path to try.
    If ApplyDepth(akActor, banked, "What was held while the question waited", True, "accepted") > 0
        StorageUtil.UnsetIntValue(akActor, "SNRom_BankedPoints")
        ApiTouch(akActor)
        Ledger(akActor, "unbank", "", banked, 1, "Released on acceptance")
        Diag(LOG_INFO(), "Released " + banked + " banked pts to " + akActor.GetDisplayName() + \
            " on acceptance -> " + PointsOf(akActor) + " pts, tier " + \
            TierOf(akActor) + ". The waiting cost her nothing.")
    Else
        Diag(LOG_ERROR(), "Could not release " + banked + " banked pts to " + akActor.GetDisplayName() + \
            " - their points are not ours yet. The bank is kept.")
    EndIf
EndFunction

Int Function FRIEND_MID() Global
    { Middle of tier 2, "Friend", which spans 1000-1499.

      Where a declined romance lands. From the 2000 crossing that is a 750
      point setback - about nineteen talk awards at the REAL 40 these have been
      scoring - so working back to the question takes real shared road rather
      than an evening. The author's call, and deliberately harsher than the
      Confidant cap an ENDED romance gets: being turned down when you asked is
      not the same as a relationship running its course. }
    Return 1250
EndFunction

Function DeclineRomance(Actor akActor)
    { The player says no, kindly or otherwise.

      DOES NOT CLEAR HER FEELINGS. The spark stays, the disposition stays, and
      the question comes back by itself: ReopenIfClimbedBack makes it live
      again when she climbs back to Lover, exactly as the first time (1.8.1).
      A no is an answer for now, not forever - people reconsider.

      IT DOES LOWER THE BOND, and that is a deliberate reversal of the original
      design (2026-08-08). The first version left depth untouched on the
      reasoning that "she still feels what she feels and they are still as
      close as they were". True of the feeling, false of the relationship: a
      follower who is turned down and stays one award short of asking again
      makes the refusal weightless, and the player would be asked again almost
      immediately. Dropping to the middle of Friend puts real distance back and
      gives the climb somewhere to go.

      Rejection is the one place lowering depth is justifiable to the player,
      because they caused it and they watched it happen. Contrast EndRomance,
      which only CAPS at Confidant - that path can fire from an assessment the
      player did not choose. }
    SetStance(akActor, STANCE_DECLINED(), "declined")
    If !_ready || akActor == None
        Return
    EndIf
    ; The bank dies with the refusal. It represents closeness that was heading
    ; somewhere, and it is not heading there now - releasing it would undo most
    ; of the setback below and put her back at the question within an evening,
    ; which is the opposite of what a refusal should cost.
    StorageUtil.UnsetIntValue(akActor, "SNRom_BankedPoints")
    ApiTouch(akActor)
    String who = akActor.GetDisplayName()
    Int had = PointsOf(akActor)
    Int drop = FRIEND_MID() - had
    If drop >= 0
        Diag(LOG_INFO(), who + " was turned down at " + had + " pts - already at or below " + \
            FRIEND_MID() + ", so depth is unchanged.")
        Return
    EndIf
    ; A REFUSAL LANDS, IT IS NOT A SIZE (2.4, the author's call): never scaled
    ; by pace, like a betrayal. Scaled, Fast doubled the fall (2400 landed at
    ; 100, not 1250) and Very Fast could land a "no" at Enemy.
    If ApplyDepth(akActor, drop, "Turned down", True, "declined") > 0
        Ledger(akActor, "declined", "", drop, 1, "Turned down")
        Diag(LOG_INFO(), "Turned down " + who + ": " + had + " -> " + PointsOf(akActor) + \
            " pts, tier " + TierOf(akActor) + ". She keeps the spark and everything " + \
            "she believes; what she loses is the closeness that got her to the question.")
    Else
        Diag(LOG_ERROR(), "Could not apply the decline setback for " + who + " - stance is set but depth is unchanged")
    EndIf
EndFunction

Function ReopenRomance(Actor akActor)
    { Back to unanswered, so the question is live again. For the case the author
      described: turning someone down early and coming to feel differently
      after enough shared road. }
    SetStance(akActor, STANCE_UNANSWERED(), "reopened")
    ; Re-arm at once rather than waiting for the next point change to notice.
    ; Someone who is already deep and already sparked should have the question
    ; live again the moment it is reopened, not after the next award lands.
    CheckRomanceQuestion(akActor)
EndFunction

Bool Function ReopenIfClimbedBack(Actor akActor, Int aiIncoming)
    { A declined companion who climbs back to Lover is asked again, exactly as
      the first time. Returns True if it reopened them.

      THE AUTHOR'S RULE, 2026-09-28: "After decline, the question should simply
      be raised again once they progress back to the threshold of Lover. No
      reason for it to be different than the first time." Until 1.8.1 nothing
      did: CheckRomanceQuestion arms only an UNANSWERED stance, ReopenRomance
      had no caller anywhere, and HoldShortOfLover and EnforceLoverCeiling both
      stand down for DECLINED - so a declined companion climbed through Lover
      and Spouse depth unasked while 0330 told them never to raise it.

      SO THE STANCE GOES BACK TO UNANSWERED AT THE LINE, and every existing
      mechanism then does what it does the first time: the hold withholds and
      banks, the question is owed, the sweep raises it in their own words, and
      a second no drops them to mid-Friend again. No second code path, and
      nothing that can disagree with the first one.

      THE LINE IS THE SAME ONE both gates already use. HoldShortOfLover fires
      when held + incoming passes UNANSWERED_MAX; CheckRomanceQuestion when
      earned reaches LOVER_MIN, one point higher. Banked is zero for a declined
      companion (DeclineRomance discards it) and counted anyway, so this cannot
      drift from CheckRomanceQuestion if that ever changes.

      An old save already carrying a declined companion ABOVE Lover is reopened
      on its next point change or sweep, clamped like any unanswered romance,
      and asked. That is the first time's behaviour too, applied late. }
    If akActor == None || !_ready
        Return False
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_PlayerStance", 0) != STANCE_DECLINED()
        Return False
    EndIf
    If !SNRom_Decorators.IsSparked(akActor)
        Return False
    EndIf
    Int earned = PointsOf(akActor) + StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0)
    If earned + aiIncoming <= UNANSWERED_MAX()
        Return False
    EndIf
    Diag(LOG_INFO(), akActor.GetDisplayName() + " climbed back to Lover after being turned down (" + \
        earned + " + " + aiIncoming + " pts) - the question is live again, as the first time.")
    SetStance(akActor, STANCE_UNANSWERED(), "reopened on climbing back")
    Return True
EndFunction

Function SetStance(Actor akActor, Int aiStance, String asWord)
    If akActor == None || !_ready
        Return
    EndIf
    StorageUtil.SetIntValue(akActor, "SNRom_PlayerStance", aiStance)
    ApiTouch(akActor)
    ; Any stance write settles the outstanding question, including a reopen -
    ; ReopenRomance re-arms it immediately afterwards via CheckRomanceQuestion,
    ; which is the same path a fresh crossing takes. Leaving it set here would
    ; have the sweep keep asking someone who has already answered.
    StorageUtil.UnsetIntValue(akActor, "SNRom_AskPending")
    Diag(LOG_INFO(), "Player stance toward " + akActor.GetDisplayName() + ": " + asWord + \
        " (tier " + TierOf(akActor) + ", sparked=" + \
        SNRom_Decorators.IsSparked(akActor) + "). Bond depth unchanged.")
EndFunction

Function AskTheQuestion(Actor akActor)
    { Puts the decision in front of the player and applies their answer.

      STEP 1 OF THE CONSENT LOOP, and deliberately the only part built so far.
      Dispatch it by hand via execute-quest-script-function with questEditorId
      SNRom_Quest, scriptName SNRom_Bridge, functionName AskTheQuestion and one
      hex FormID argument. (The JSON body is not written out here: a literal
      brace inside a Papyrus docstring CLOSES it, and the rest of the comment
      is then parsed as code. That is what "no viable alternative at character
      ':'" means, and it cost a build.)

      What it proves before anything is built on top: that the question reaches
      the screen as our card (SNRom_Choice, our own UI since 2026-11-03), and
      that the chosen index comes back and moves the stance. Everything else in the loop - crossing
      detection, the trigger that has her raise it in her own voice, the retry
      timer, the decline penalty - hangs off this working.

      BLOCKING here, non-blocking later. AskNow parks this dispatched thread
      until the player answers or 60s passes, which is fine for a hand-fired
      test and wrong for the sweep. When this moves onto the follower sweep it
      switches to Open()/IsAnswered()/Take() so a menu left open cannot hold a
      script thread.

      BODY TEXT IS DIEGETIC ON PURPOSE. SkyrimNet captures message boxes as
      events - iActions' "<name> is asking for a drink..." box is in
      openrouter_input.log with its full button list and has_callback:true, and
      those events are read back by every NPC in scene. So this reads as
      something that happened between two people, not as UI addressed to a
      player. Nothing here mentions tiers, points, or stances. }
    If akActor == None || !_ready
        Return
    EndIf
    String who = akActor.GetDisplayName()
    ; ONE PARAGRAPH, NO FORCED BREAKS. The two newlines here used to split this
    ; into two blocks, and Skyrim's message box wrapped each of them on its own
    ; while most of the box width sat unused - it read as cramped text in a wide
    ; frame. The engine wraps well enough on its own; let it.
    String body = Tr("ask.body", "{0} has asked where the two of you stand. Whatever you answer, you will have answered it plainly.", who)

    Int answer = SNRom_Choice.AskNow(body, \
        Tr("ask.accept", "Tell them you feel the same"), \
        Tr("ask.decline", "Tell them you do not feel that way"), \
        Tr("ask.defer", "Say nothing of it for now"), 60.0, SNRom_Choice.ANSWER_DEFER(), 30.0)

    If answer == SNRom_Choice.ANSWER_ACCEPT()
        AcceptRomance(akActor)
    ElseIf answer == SNRom_Choice.ANSWER_DECLINE()
        DeclineRomance(akActor)
    ElseIf answer == SNRom_Choice.ANSWER_DEFER()
        ; Left UNANSWERED on purpose - the question stays live and the retry
        ; timer will raise it again. Logged so a deferral is distinguishable
        ; from a box that never opened, which look identical from outside.
        ; DISCARD THE WITHHELD AWARD. The author's rule: on "unsure" the points
        ; that would have been awarded are dropped and the follower stays exactly
        ; where they are until the next opportunity. Only acceptance grants them.
        ; Without this the held amount accumulates across deferrals and a late yes
        ; pays out for every conversation the player declined to answer about.
        StorageUtil.UnsetIntValue(akActor, "SNRom_BankedPoints")
        ApiTouch(akActor)
        Diag(LOG_INFO(), "Question deferred for " + who + " - stance left unanswered, still open.")
    Else
        ; ANSWER_NONE covers BOTH "timed out" and "could not be asked, as no UI
        ; framework is installed". Those need telling apart, so say so rather
        ; than logging a bare failure.
        Diag(LOG_WARN(), "No answer captured for " + who + \
            " - the question timed out, or no Meridian UI, Magelight UI or Prisma UI is installed to ask it in.")
    EndIf
EndFunction

Int Function ENDED_CAP() Global
    { Confidant. Romantasy's own tier NAMES are what the player sees in its UI,
      and tier 3 is the deepest one that is not called "Lover". }
    Return 1500
EndFunction

Function EndRomance(Actor akActor, String asReason)
    { Ending a romance, for real this time.

      THE OLD VERSION DID NOT END A ROMANCE. It cleared SNRom_Enrolled and
      subtracted 250, and that was all. Three things wrong with it:

        - It never touched SNRom_Sparked, so the bond prompt kept selecting the
          ROMANTIC ladder and she carried on speaking as a lover. The one thing
          the function is named for did not happen.
        - -250 from Spouse (2500) or Lover (2000) leaves them still Spouse or
          still Lover. Romantasy's own UI would go on calling them that.
        - Clearing SNRom_Enrolled is actively harmful: AutoEnroll treats them as
          new on the next sweep and re-enrols them, writing a duplicate recruit
          row. Enrollment means "we are tracking this bond", which is still true
          after a breakup. It is the ROMANCE that ended, not the relationship.

      CAP, DO NOT ERASE. A divorced couple who traveled together for a year are
      not strangers. Depth is what they earned and it happened; the romantic
      designation is what is being withdrawn. Anyone already below the cap keeps
      exactly what they have - this can only ever lower, never raise.

      RE-STARTABLE BY DESIGN (the author's call). Stance returns to UNANSWERED rather
      than DECLINED, and the spark flag is cleared rather than blocked, so the
      assessor may cross them again after the tenure gate. People reconcile. }
    If !_ready || akActor == None
        Return
    EndIf
    String who = akActor.GetDisplayName()

    ; Back to the platonic ladder. This is the part the old version omitted and
    ; it is the part that actually changes how she speaks.
    StorageUtil.UnsetIntValue(akActor, "SNRom_Sparked")
    ApiTouch(akActor)
    StorageUtil.UnsetFloatValue(akActor, "SNRom_SparkedAt")
    ApiTouch(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_SeedRomantic")
    StorageUtil.SetIntValue(akActor, "SNRom_PlayerStance", STANCE_UNANSWERED())
    ApiTouch(akActor)
    ; Direct write, so it bypasses SetStance and its pending-flag clear. Clear it
    ; here too: an ended romance must not leave a question hanging that the sweep
    ; would keep raising. The spark flag above is already gone, so nothing will
    ; re-arm it until the assessor crosses them again.
    StorageUtil.UnsetIntValue(akActor, "SNRom_AskPending")
    StorageUtil.SetFloatValue(akActor, "SNRom_EndedAt", Utility.GetCurrentGameTime())
    ApiTouch(akActor)
    ; Re-arm both gates from now, exactly as UnsparkActor does - otherwise the
    ; next tick re-judges them on the history that just ended.
    StorageUtil.SetFloatValue(akActor, "SNRom_LastSparkCheck", Utility.GetCurrentGameTime())
    StorageUtil.SetFloatValue(akActor, "SNRom_EnrolledAt", Utility.GetCurrentGameTime())

    Int had = PointsOf(akActor)
    ; WHAT IT WAS BEFORE THE BREAKUP, for a betrayal judged on the same
    ; encounter (2.2, the author, 2026-10-09). Silana ended it in the
    ; conversation, which capped her at Confidant, and the betrayal the
    ; assessor found in that same conversation then landed from 1500, not
    ; 3390: Resentful instead of Enemy, because she reacted first.
    ; BetrayalLanding's caller reads this once.
    If had > 0
        StorageUtil.SetIntValue(akActor, "SNRom_EndedFromPoints", had)
    EndIf
    ; AND THE CHECK COMES NOW, not at the next turn of the talk timer: the
    ; author wants a betrayal's full consequence when the encounter ends. A
    ; talk award that ends a romance clears this itself (ApplyTalkAward).
    AssessSoon(akActor, "the romance ended")
    Int drop = ENDED_CAP() - had
    If drop < 0
        ; A BREAKUP LANDS AT ENDED_CAP at every pace (2.4), as a refusal does.
        If ApplyDepth(akActor, drop, asReason, True, "ended") > 0
            Ledger(akActor, "end", "", drop, 1, asReason)
            Diag(LOG_INFO(), "Romance ended for " + who + ": " + had + " -> " + \
                PointsOf(akActor) + " pts, tier " + TierOf(akActor) + \
                " (" + TierName(TierOf(akActor)) + "). Back on the platonic ladder; " + \
                "romance can be judged again after the tenure gate. " + asReason)
        Else
            Diag(LOG_ERROR(), "Romance ended for " + who + " but the " + drop + \
                " pt cap could not be written - the ladder reverted, the tier did not.")
        EndIf
    Else
        Diag(LOG_INFO(), "Romance ended for " + who + " at " + had + " pts - already at or below " + \
            ENDED_CAP() + ", so depth is unchanged. Back on the platonic ladder. " + asReason)
    EndIf
EndFunction

; ===========================================================================
; Decorators (JSON out, consumed by prompts and eligibility rules)
; ===========================================================================


; ===========================================================================
; Helpers
; ===========================================================================

Bool Function IsEnrolled(Actor akActor) Global
    { ENROLLMENT, NOT DEPTH: SNRom_Enrolled, set by both ways in (BeginSpark,
      AutoEnroll) and cleared by UnenrollActor, which also takes them off the
      roster. From 2.0 it replaces "Romantasy has a level for them". Their
      depth is PointsOf.

      OR ON THE ROSTER, because the roster is exactly the enrolled and some
      companions were enrolled before the flag existed. MoveToBondFaction sets
      it for them, but on its own stack, while Bootstrap's SweepFollowers runs
      at once - and a flag-only test there would re-enroll an old companion as
      new, restarting their enrollment clock and assessor watermarks.

      StorageUtil reads only, so it answers for someone unloaded and never
      waits a frame; the roster search runs only when the flag is missing. }
    If akActor == None
        Return False
    EndIf
    Return StorageUtil.GetIntValue(akActor, "SNRom_Enrolled", 0) == 1 || \
        StorageUtil.FormListFind(None, "SNRom_Roster", akActor) >= 0
EndFunction

Actor Function ResolveFromBase(ActorBase akBase)
    { The roster member built from this ActorBase. The obvious resolution -
      FindActorByName(base.GetName()) - is WRONG for anyone whose display name
      differs from their base name.

      Nicollette is the case that exposed it (1.x, when Romantasy's events
      carried only the base). Born through Fertility Mode Reloaded, her
      ActorBase is still named "Player's Nord Mage Daughter" while the
      reference displays as "Nicollette". The name lookup found nothing, and
      every passive point she earned was discarded.

      Matching the roster by ActorBase is name-independent and exact, so it
      survives renames, titles, and any mod that builds an actor from a
      generic base. The name lookup stays as a fallback. }
    If akBase == None
        Return None
    EndIf
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && a.GetActorBase() == akBase
            Return a
        EndIf
        i += 1
    EndWhile
    Return SkyrimNetApi.FindActorByName(akBase.GetName())
EndFunction


Bool Function OrientationExcludesPlayer(Int aiOrient) Global
    { Would this orientation rule the player out as a partner?

      Codes are SNRom_Decorators.OrientationToInt's: 0 none, 1 men, 2 women,
      3 any. GetSex is 0 male, 1 female. Deliberately the SAME test RomanceOk
      applies on read, kept as one function so the two can never drift - a
      write-time guard that disagreed with the read-time gate would be worse
      than neither.

      NONE counts as excluding. A married NPC authored "not drawn to anyone
      that way" contradicts the marriage just as squarely as a wrong gender. }
    If aiOrient == 0
        Return True
    EndIf
    Int playerSex = Game.GetPlayer().GetActorBase().GetSex()
    If aiOrient == 1 && playerSex != 0
        Return True
    ElseIf aiOrient == 2 && playerSex != 1
        Return True
    EndIf
    Return False
EndFunction

Int Function CONFIDANT_MIN() Global
    { Points at which Romantasy calls someone "Confidant" - tier 3, the rung
      below Lover. 500 per tier, same arithmetic as LOVER_MIN.

      Used as the "deep enough that the spark question is now urgent" line: a
      seed landing here puts someone within one ordinary award of the Lover
      floor, so the assessor is asked immediately rather than in two game days.
      See the seed hook in OnSeedAssessed. }
    Return 1500
EndFunction

Int Function LOVER_MIN() Global
    { Points at which Romantasy calls someone "Lover".

      500 per tier, so tier = points / 500 and Lover is tier 4. Read off the
      artifact rather than the documentation: ledger.jsonl has Jordis at
      "tot":2011 with "ta":4, and Sybille at 1689 with "ta":3. }
    Return 2000
EndFunction

Function CheckRomanceQuestion(Actor akActor)
    { Flag that the player owes this person an answer.

      LEVEL-TRIGGERED, NOT EDGE-TRIGGERED, and that is the whole design. It
      tests current state instead of watching for the instant of crossing,
      because an edge here is unreliable in three separate ways: an award can
      land while the NPC is unloaded, seeding can drop someone above the line in
      a single step, and the obvious hook was dead: 1.x's Romantasy event
      handler returned on its self-award flag BEFORE its tier-change branch,
      so "crossed a tier" appeared zero times in a log where Jordis sat at
      2011 points. Anything built on an edge would silently never fire.

      Idempotent. The pending flag is what stops it re-asking, so clearing that
      flag is also what makes the question live again after a deferral.

      DOES NOT ask anything by itself. It only records that the question is
      owed; raising it is the sweep's job, so this stays cheap enough to run on
      every point change.

      RomanceOk is checked because asking is worse than staying silent when her
      orientation already rules it out - the bond prompt has prose for that case
      and it is not a question anyone should be posed. }
    If akActor == None || !_ready
        Return
    EndIf
    ; Before the stance test below, which is what used to make a refusal
    ; permanent. Reopening clears SNRom_AskPending (SetStance), so the check
    ; that follows it cannot short-circuit a question that has just come back.
    ReopenIfClimbedBack(akActor, 0)
    If StorageUtil.GetIntValue(akActor, "SNRom_AskPending", 0) == 1
        Return
    EndIf
    If !IsEnrolled(akActor) || !SNRom_Decorators.IsSparked(akActor)
        Return
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_PlayerStance", 0) != STANCE_UNANSWERED()
        Return
    EndIf
    If !SNRom_Decorators.RomanceOk(akActor)
        Return
    EndIf
    ; EARNED, NOT STORED - points plus whatever the gate is holding back. (The
    ; history below names 1.x's reactive ceiling; the gate in ApplyDepth holds
    ; the same bank today, and the reasoning is unchanged.)
    ;
    ; THIS WAS A DEADLOCK, and it defeated the mod's central feature. The
    ; sequence: a sparked, unanswered romance reaches Lover, EnforceLoverCeiling
    ; claws the overflow into SNRom_BankedPoints to stop an unasked promotion,
    ; and then this test - reading the STORED points it just reduced - never sees
    ; tier 4 and never marks the question owed. Points are withheld because the
    ; question is unanswered; the question is never asked because the points were
    ; withheld. Nothing breaks the loop.
    ;
    ; It was survivable by accident until 1.6.0. The rest point was 1999, one
    ; under Lover, so any award at all from ROMANTASY'S own economy - the path
    ; this mod cannot intercept - pushed the stored value over 2000 for the
    ; instant before the clawback, and this test happened to run first. Every
    ; "Question owed" line in the log reads 2003-2084 for exactly that reason:
    ; not one of them was triggered by an award we wrote. Adding the 250-point
    ; buffer raised the escape to a single 251+ award and shut the door.
    ;
    ; Sybille Stentor, 2026-09-15. Sparked since gd 133, made a companion
    ; deliberately so she would cross and be asked, re-authored, re-seeded to
    ; DEVOTED. Held at 1749 with 483 banked - 2232 earned, comfortably past Lover
    ; - and the question was never once owed to her. Awards of 30, 25 and 35
    ; could not clear a 251-point gap.
    ;
    ; SAME BUG SHAPE AS PhysicalOk, FIXED 2026-09-07 AND NOT GENERALISED: compare
    ; what she has EARNED, never the value the ceiling suppressed. Both gates
    ; read a number that another subsystem deliberately holds down. Any future
    ; test against a points threshold belongs on this side of that line too.
    If (PointsOf(akActor) + StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0)) < LOVER_MIN()
        Return
    EndIf

    StorageUtil.SetIntValue(akActor, "SNRom_AskPending", 1)
    ; Zero rather than now, so the sweep raises it at the first opportunity
    ; instead of serving a retry interval before anyone has been asked once.
    StorageUtil.SetFloatValue(akActor, "SNRom_LastAskAttempt", 0.0)
    ; REPORTS BOTH NUMBERS. The stored value is what the player sees on
    ; Romantasy's panel and the earned one is why the question is being asked;
    ; a line carrying only one of them reads as a contradiction of the other.
    Diag(LOG_INFO(), "Question owed to " + akActor.GetDisplayName() + " at " + \
        (PointsOf(akActor) + StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0)) + \
        " pts earned (" + PointsOf(akActor) + " held + " + \
        StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0) + " banked, tier " + \
        TierOf(akActor) + \
        ") - sparked, orientation permits, and the player has never answered.")

    ; RAISE IT NOW, not on the next tick. Waiting for the game-time sweep put up
    ; to two game hours between crossing into Lover and her asking about it -
    ; Vivienne Onis crossed on the back of a MAJOR intimacy award and the
    ; question arrived long after the moment that earned it, which reads as the
    ; game noticing late rather than as her deciding to speak.
    ;
    ; PumpAskQueue rather than OpenAsk directly, so this goes through exactly
    ; the same gates as the sweep - not in combat, she is present and within
    ; range, no other box already up. If any of them fail, nothing happens here
    ; and the sweep raises it later exactly as before; this only removes the
    ; wait when the conditions are ALREADY right, which at the moment of
    ; crossing they usually are.
    ;
    ; Cost is bounded: the debt transitions to pending once per NPC ever, so
    ; this roster walk happens once per person and never on a busy path.
    PumpAskQueue()
EndFunction

Function Ledger(Actor akActor, String asChannel, String asActivity, Int aiDelta, Int aiCount, String asReason)
    { One JSON object per point change. Buffered - OnPreference fires on every
      matching statistic increment for every enrolled follower, so a native
      write per event is not acceptable in a busy fight. }
    ; BEFORE the logLedgerEnabled gate, deliberately. Ledger is the only place
    ; every point change passes through - enroll, recruit, moment, end, passive,
    ; seed, talk and spark all call it - which makes it the one hook that cannot
    ; be missed when a ninth award path is added later. But it is also a LOGGING
    ; function with a config switch, and a player turning the ledger off must
    ; not silently disable romance questions. Running first is what keeps a
    ; logging preference from becoming a gameplay one.
    CheckRomanceQuestion(akActor)
    ; And the marriage gate, in the same place and for the same reason: this is
    ; the one hook every point change passes through, so it is the only place a
    ; crossing into Spouse cannot be missed. One HasKeyword read in the steady
    ; state, and it writes only when the answer actually changes.
    MaintainProposalGate(akActor)

    ; And for the third time, same reason: this is the one place every point
    ; change passes through, so it is the only honest place to count how much
    ; has actually HAPPENED to someone. Disposition drift refuses to look at an
    ; NPC until this counter is high enough, which is what turns "a new pattern
    ; of behavior has been established" into something Papyrus can enforce
    ; rather than something a prompt is asked to feel. Above the ledger gate,
    ; because turning off logging must not freeze everyone's personality.
    StorageUtil.SetIntValue(akActor, "SNRom_EventsSinceDrift", \
        StorageUtil.GetIntValue(akActor, "SNRom_EventsSinceDrift", 0) + 1)
    ; ---- AND WHEN those events happened, not just how many -----------------
    ; Six events in one evening is one occasion, and a review asked about it
    ; cannot be answered honestly - there is no pattern to find, only a moment.
    ; Five forced reviews on exactly that material produced five manufactured
    ; YES verdicts, escalating from undated phrasings to invented timestamps as
    ; each guard closed. The lesson is the spark tenure gate's: do not ask a
    ; question the material cannot answer.
    ;
    ; Only the FIRST and LAST day are kept. Distinct-day counting would be
    ; better and needs a set Papyrus does not have; first-to-last span is one
    ; subtraction and answers the question that matters - has anything happened
    ; on a different day from the first thing.
    Float today = Utility.GetCurrentGameTime()
    If StorageUtil.GetFloatValue(akActor, "SNRom_DriftFirstDay", -1.0) < 0.0
        StorageUtil.SetFloatValue(akActor, "SNRom_DriftFirstDay", today)
    EndIf
    StorageUtil.SetFloatValue(akActor, "SNRom_DriftLastDay", today)

    LedgerRow(akActor, asChannel, asActivity, aiDelta, aiCount, asReason)
EndFunction

String Function LedgerChannelJson(String asChannel) Global
    { The row's channel field, from literals no other string in the game can
      share. Papyrus keeps one copy of each string whatever its case, so a
      bare "talk" was written as "Talk" in play (2026-10-01). Comparison
      ignores case, so each known channel is matched and written whole. }
    If asChannel == "talk"
        Return ",\"ch\":\"talk\""
    ElseIf asChannel == "moment"
        Return ",\"ch\":\"moment\""
    ElseIf asChannel == "seed"
        Return ",\"ch\":\"seed\""
    ElseIf asChannel == "spark"
        Return ",\"ch\":\"spark\""
    ElseIf asChannel == "import"
        Return ",\"ch\":\"import\""
    ElseIf asChannel == "recruit"
        Return ",\"ch\":\"recruit\""
    ElseIf asChannel == "enroll"
        Return ",\"ch\":\"enroll\""
    ElseIf asChannel == "declined"
        Return ",\"ch\":\"declined\""
    ElseIf asChannel == "end"
        Return ",\"ch\":\"end\""
    ElseIf asChannel == "unbank"
        Return ",\"ch\":\"unbank\""
    ElseIf asChannel == "withheld"
        Return ",\"ch\":\"withheld\""
    EndIf
    Return ",\"ch\":\"" + asChannel + "\""
EndFunction

Function LedgerRow(Actor akActor, String asChannel, String asActivity, Int aiDelta, Int aiCount, String asReason)
    { The row alone, without Ledger's reactions (the question, the ceiling,
      the proposal gate, drift's counters). For the one-time import, which
      records where a bond already stood rather than a change to it. }
    If SkyrimNetApi.GetConfigBool(CFG(), "logLedgerEnabled", True) == False
        Return
    EndIf
    Int pts = PointsOf(akActor)
    String row = "{\"gd\":" + Utility.GetCurrentGameTime() + \
        ",\"npc\":\"" + Escape(akActor.GetDisplayName()) + "\"" + \
        LedgerChannelJson(asChannel) + \
        ",\"act\":\"" + asActivity + "\"" + \
        ",\"d\":" + aiDelta + ",\"n\":" + aiCount + \
        ",\"tot\":" + pts + \
        ",\"ta\":" + TierForPoints(pts) + \
        ",\"why\":\"" + Escape(asReason) + "\"}"

    If _ledgerCount >= _ledgerBuf.Length
        FlushLedger()
    EndIf
    _ledgerBuf[_ledgerCount] = row
    _ledgerCount += 1

    ; Buffering exists ONLY to survive the passive channel, which fires on
    ; every matching statistic increment for every enrolled follower. Every
    ; other channel is rare and important, so flush it immediately - otherwise
    ; an authored beat sits in memory and is lost on a crash or a quit, which
    ; is exactly the data you most wanted to keep.
    If asChannel != "passive"
        FlushLedger()
        Return
    EndIf

    Int flushEvery = SkyrimNetApi.GetConfigInt(CFG(), "logFlushEvery", 25)
    If _ledgerCount >= flushEvery
        FlushLedger()
    EndIf
EndFunction

Int Function SAVE_STRING_MAX() Global
    { THE LONGEST PAPYRUS STRING A SAVE CAN BE LOADED WITH (2.6, a player's
      report, 2026-11-21). The game writes any string live in the VM when the
      save is made - a script variable, an array element, or a local on a
      suspended stack - and reads each one back into a 4,096-byte buffer. A
      longer one overruns the buffer and its pointer, and the save crashes the
      game on every load (SkyrimSE.exe+143E7DD, under SaveFileHandleReaderWriter,
      with no plugin frame). Writing it is fine; only loading fails, so nothing
      warns anyone in time.

      The report's save held snrom_met_scan's whole render, 5,288 characters,
      in ScanConversations' `out` while its loop ran. So: a render is never
      kept after it is split, a string that grows in a loop is capped at
      SAVE_STRING_SAFE, and nothing over the limit is held across a call that
      waits (the authoring catalogue's keys are an array, not a "|" list). }
    Return 4096
EndFunction

Int Function SAVE_STRING_SAFE() Global
    { Where a growing string stops growing: under SAVE_STRING_MAX with room
      for whatever one more step adds. }
    Return 3000
EndFunction

Function FlushLedger()
    If _ledgerCount <= 0
        Return
    EndIf
    ; In pieces under SAVE_STRING_SAFE: 32 rows with a talk award's reason
    ; each run well past SAVE_STRING_MAX as one blob.
    Int i = 0
    String blob = ""
    While i < _ledgerCount
        If blob != "" && StringUtil.GetLength(blob) + StringUtil.GetLength(_ledgerBuf[i]) > SAVE_STRING_SAFE()
            WriteLog("ledger.jsonl", LedgerPath(), blob)
            blob = ""
        EndIf
        blob += _ledgerBuf[i] + "\n"
        i += 1
    EndWhile
    WriteLog("ledger.jsonl", LedgerPath(), blob)
    _ledgerCount = 0
EndFunction

String Function Escape(String asText) Global
    { Reason strings are LLM-authored free text and land inside JSON.

      IT DID NOT ESCAPE ANYTHING until 2026-08-08 - it only truncated, while
      its own docstring said what it was for. Any reason containing a quote
      wrote a broken row, and ledger.jsonl is the analysis file, so the damage
      was silent until something tried to parse it. Found when a Sybille row
      carrying `to bear your "storm" within me` threw on ConvertFrom-Json and
      took every row after it down with the parse.

      TRUNCATE FIRST, THEN ESCAPE. The other order can cut a two-character
      escape in half and leave a trailing backslash, which is worse than the
      bug being fixed - the row stays invalid AND the reason is unreadable. }
    Return SNRom_Decorators.JsonEscape(StringUtil.Substring(asText, 0, 300))
EndFunction

Function WriteLog(String asName, String asPath, String asText)
    { One write to one of the mod's log files: through the DLL (natives v7),
      at once and in order, or through MiscUtil without it - which groups
      lines by call site and delivers them late (see Diag). }
    If _dashNatives >= 7 && SNRom_Native.AppendLog(asName, asText)
        Return
    EndIf
    MiscUtil.WriteToFile(asPath, asText, True, False)
EndFunction

Function Diag(Int aiLevel, String asText, Bool abQuiet = False)
    { Every line carries its own sequence number and game time.

      MiscUtil.WriteToFile does NOT guarantee ordering - entries arrive in
      blocks, grouped by call site rather than chronologically, and recent
      writes can lag behind by minutes. Reading position in the file as
      "when it happened" is wrong, and reading absence as "it did not run" is
      worse. Self-stamping every line is the only way to reconstruct order.

      abQuiet WRITES THE FILE AND SKIPS THE NOTIFICATION MIRROR, for the one
      shape of line the mirror cannot carry: a forensic record of arbitrary
      length, containing authored PROSE.

      Notifications are a single line of fixed width. Skyrim shrinks the font
      to fit and then clips, so a long one arrives unreadable AND pushes the
      short useful ones out of the queue - which is how a player with
      logNotifications on ends up seeing less than one with it off. Reported
      2026-09-05 on the parse-failure notification: "the notification text is
      so long that it shrinks the font to where I can't read it."

      The same goes for a line written once per character by a pass over the
      whole roster (the WP4 import): a hundred toasts drain for minutes and
      bury the one summary worth reading.

      This is the emission-point rule again: the constraint belongs on the line
      that emits, not on a caller who has to remember it. Anything the player
      should actually READ goes through Say, which is one short sentence by
      construction and does not depend on a log setting at all. }
    Int configured = SkyrimNetApi.GetConfigInt(CFG(), "logLevel", 3)
    If aiLevel > configured
        Return
    EndIf
    _seq += 1
    String line = "[" + _seq + "] gd=" + Utility.GetCurrentGameTime() + " L" + aiLevel + " " + asText
    WriteLog("snrom.log", DiagPath(), line + NL())
    If !abQuiet && SkyrimNetApi.GetConfigBool(CFG(), "logNotifications", False)
        Debug.Notification("[SNRom] " + asText)
    EndIf
EndFunction

; ===========================================================================
; Phase 3 - LLM-authored dispositions
;
; The distinctive part of the mod: each follower's likes and dislikes are
; derived from who they actually are, not from a class archetype table.
;
; Only ONE authoring call can be in flight at a time - SendCustomPromptToLLM's
; callback signature carries no actor, so the subject is held in _pendingActor.
; A second request while one is pending is dropped rather than queued; these
; fire once per NPC in a lifetime, so contention is not worth the complexity.
; ===========================================================================

Actor  _pendingActor
String _pendingName

; THE SLOT STAYS SHUT UNTIL THE ANSWER IS APPLIED, not only until it arrives
; (2.7). DispositionAuthored frees _pendingActor at its top, but the handler
; then runs for seconds - it calls other scripts, and Papyrus lets other
; threads in at every such call - and the queue's OnUpdate came in there and
; started the next authoring. That one's catalogue (_otherKeyList,
; _otherCount) was then wiped by the first handler's closing
; "_otherCount = 0", so its answer had nothing to be read against and every
; SeverActions and Arousal block it chose was dropped without a line in the
; log. Frea, queued behind Oslaf, and Delphine behind Sven (2026-12-10): our
; own blocks only. In every release since October. _limitPicks and
; _otherPicks were exposed the same way. Bounded by AuthorApplyingSeconds and
; cleared on load, so a handler that dies or a save made inside one can never
; hold the queue shut.
Bool  _authorApplying = False
Float _authorApplyingAt = 0.0

Function ResumeLostAuthoring()
    { On load. A save made while an authoring was in flight carries
      _pendingActor, but the answer it waited for belonged to the session
      that sent it and will never come, and nothing else ever cleared the
      slot: every authoring after it queued behind it for the rest of the
      playthrough (seen while fixing _authorApplying, 2026-12-10). The person
      goes back to the front of the queue and is asked again. A re-author's
      force was used up when it was sent, so it is given back, or the redo
      would be refused as "already authored". What it lifted is still
      remembered, and comes back or is replaced when the new answer lands.
      An answer from the old request that does arrive (a load in the same
      session) finds the slot empty or the same person, and the name check
      voids it for anyone else. }
    _otherCount = 0
    Actor lost = _pendingActor
    If lost == None
        Return
    EndIf
    _pendingActor = None
    If StorageUtil.GetIntValue(lost, "SNRom_DispositionAuthored", 0) == 1
        StorageUtil.SetIntValue(lost, "SNRom_ForceAuthor", 1)
    EndIf
    StorageUtil.FormListRemove(None, "SNRom_AuthorQueue", lost, True)
    If !StorageUtil.FormListInsert(None, "SNRom_AuthorQueue", 0, lost)
        StorageUtil.FormListAdd(None, "SNRom_AuthorQueue", lost, False)
    EndIf
    Diag(LOG_INFO(), "Authoring for " + lost.GetDisplayName() + " was in flight when this save was made - " + \
        "asking again (queue depth " + StorageUtil.FormListCount(None, "SNRom_AuthorQueue") + ").")
    RegisterForSingleUpdate(2.0)
EndFunction

Float Function AuthorApplyingSeconds() Global
    { Oslaf's took nine seconds with the game busy; far longer means the
      handler died. }
    Return 120.0
EndFunction

Bool Function AuthorApplying()
    If !_authorApplying
        Return False
    EndIf
    Float age = Utility.GetCurrentRealTime() - _authorApplyingAt
    If age >= 0.0 && age < AuthorApplyingSeconds()
        Return True
    EndIf
    _authorApplying = False
    Diag(LOG_WARN(), "Authoring: the last answer was still being applied after " + age + \
        " s - taking the slot back. Papyrus.0.log says whether that handler failed.")
    Return False
EndFunction

; Spark assessment keeps its OWN pending slot. It shares nothing with
; disposition authoring: the two run on different callbacks and either may be
; in flight while the other is, and reusing _pendingActor would silently make
; one overwrite the other's subject.
Actor  _sparkActor
String _sparkName
Float  _sparkPendingAt

; ---------------------------------------------------------------------------
; Pending-slot watchdog.
;
; SendCustomPromptToLLM returns rc=1 for a template that FAILS TO RENDER. The
; callback then never fires, so a slot only cleared on `rc != 1` stays occupied
; forever and the scheduled path is silently dead until a game restart. Hit for
; real on 2026-07-30: an Inja parse error in snrom_talk_assess wedged _talkActor
; while Papyrus logged two clean sends.
;
; REAL time, not game time. Game time does not advance while paused, and a
; debugging session is mostly paused - a game-time watchdog would never fire in
; exactly the situation that needs it.
; ---------------------------------------------------------------------------
Float Function PendingTimeoutSeconds() Global
    { Raised 120 -> 300 on 2026-08-04 so the LLM request timeout can go above
      120s without the watchdog racing it.

      THE TWO NUMBERS ARE COUPLED AND NOTHING ENFORCES IT. If a variant's
      request_timeout exceeds this, the watchdog frees the pending slot while
      the request is still in flight, a second assessment starts, and the late
      response then lands against a slot that no longer belongs to it - a double
      award, or one attributed to the wrong follower. Keep this comfortably
      ABOVE the largest request_timeout in OpenRouter.yaml. }
    Return 300.0
EndFunction

; ---------------------------------------------------------------------------
; Durable text store
;
; StorageUtil STRINGS DO NOT SURVIVE A RELOAD. Ints and Floats on the same
; actor do. Proven 2026-08-02 with a clean experiment: Haelga's ARDOR (Int) and
; her WHY (String) were written milliseconds apart in the same response handler;
; after a reload the Int rendered and the String was gone. Svana repeated it.
;
; That silently killed circle differentiation for this mod's entire history -
; BuildCircle reads OTHER roster members' WHYs, which are by definition values
; written in EARLIER sessions, which are exactly the ones lost. It worked
; within a session and never across one, which is why it read as "it reverted
; with the save" for two sessions running.
;
; JsonUtil is FILE-backed (data/skse/plugins/StorageUtilData/), not co-save, so
; it survives reloads, and - just as valuable - the result can be READ FROM
; DISK to confirm a write actually landed. Co-save contents are invisible from
; outside the game, which is why this bug took so long to pin down. Prefer a
; store you can verify over one you have to trust.
; ---------------------------------------------------------------------------


String Function LegacyStoreFile() Global
    { The one file every install had before playthroughs were separated. Still
      the live store for whichever save claims it - see EnsureSaveId. }
    Return "SNRom_Dispositions"
EndFunction

String Function PlaythroughId() Global
    { Which playthrough this save belongs to, as SkyrimNet knows it.

      THE PROBLEM THIS SOLVES. Everything our store keys on is written by us,
      so it only exists in saves made AFTER we first wrote it - which makes an
      older save of the same playthrough indistinguishable from a different one.
      Two earlier attempts failed on exactly that: a `claimedBy` boolean divorced
      a 205-day playthrough from a 19,780-byte store, and the character name that
      replaced it is not unique across playthroughs.

      Skyrim itself does carry a real per-playthrough id - the second field of a
      save filename, e.g. 3D42EC5C, constant across 390 saves spanning weeks on
      this install and distinct for each of six other characters in the same
      folder. Papyrus cannot read it, and po3's extender does not expose it.

      SKYRIMNET ALREADY SOLVED THIS AND PUBLISHES THE ANSWER. It keeps one
      SQLite database per playthrough (data/SkyrimNet-<id>.db, eleven of them
      here) and exposes the id natively. Being an SKSE plugin it can read the
      save itself, so the value is stable for every save of a playthrough
      including ones made long before this mod was installed - which is the
      property nothing we write can have.

      SkyrimNet is already a hard dependency, so this costs nothing. We are the
      first Papyrus caller of it, so treat an empty return as normal rather than
      as impossible.

      SANITISED, because it becomes a filename. A JsonUtil write to a bad path
      is the silent failure this whole store exists to avoid, and a format change
      upstream must not be able to cause one. }
    String raw = SkyrimNetApi.GetSaveUniqueID()
    Int n = StringUtil.GetLength(raw)
    If n == 0
        Return ""
    EndIf
    String out = ""
    Int i = 0
    While i < n
        String c = StringUtil.GetNthChar(raw, i)
        Int o = StringUtil.AsOrd(c)
        If (o >= 48 && o <= 57) || (o >= 65 && o <= 90) || (o >= 97 && o <= 122) || c == "-" || c == "_"
            out = out + c
        EndIf
        i += 1
    EndWhile
    Return out
EndFunction

String Function StoreFile() Global
    { The disposition store FOR THIS PLAYTHROUGH.

      Flat filename, no subfolder. JsonUtil accepts a path here, but whether it
      CREATES a missing directory is undocumented, and a silent write failure is
      the one outcome this whole store exists to avoid.

      WHY THIS IS NOT A CONSTANT. JsonUtil writes one file per INSTALL, not per
      save, and dispositions are keyed on reference FormID - stable for every
      vanilla NPC. So a second playthrough read the FIRST one's authored WHY,
      LIMIT and ADDRESS for everyone, AND the authoring guard then found those
      values and refused to write new ones. The two halves hid each other,
      because a stale disposition looks like a working one.

      SNRom_SaveId is a cached DECISION, not an identity: 1 means this
      playthrough owns the legacy file, 2 means it uses its own. Ints survive a
      reload; strings do not, which is why the id itself is re-read from
      SkyrimNet rather than stored. }
    If StorageUtil.GetIntValue(None, "SNRom_SaveId", 0) == 1
        Return LegacyStoreFile()
    EndIf
    String id = PlaythroughId()
    If id == ""
        ; SkyrimNet has not answered yet. Share rather than invent a file:
        ; sharing is visible and recoverable, a wrong new file looks like the
        ; mod forgetting everyone.
        Return LegacyStoreFile()
    EndIf
    Return LegacyStoreFile() + "_" + id
EndFunction

Function EnsureSaveId()
    { Decides, once per playthrough, whether this save owns the original
      disposition file or gets its own.

      THE FIRST PLAYTHROUGH TO RUN THIS INHERITS THE EXISTING DATA, deliberately.
      On an install that has only ever had one character - the overwhelming
      majority, and every current user - it is silently correct and nobody loses
      the characters they have authored.

      The claim is recorded INSIDE the legacy file, because the question "who
      owns this" has to be answerable from a save that has never seen our
      co-save state.

      SNRom_SaveId IS A DECISION, AND ONLY 0, 1 AND 2 ARE VALID. 0 undecided,
      1 owns the legacy file, 2 has its own. Any other value is a leftover from
      the short-lived scheme that stored a RANDOM id there, and it must be
      re-decided rather than trusted - under the current reading a stale random
      id silently means "not 1", so a save carrying one would quietly use a
      per-playthrough file it never chose. Measured 2026-09-05: a save holding
      1350563096 from an earlier build skipped the decision entirely and went on
      reading the wrong store with nothing logged. }
    Int decided = StorageUtil.GetIntValue(None, "SNRom_SaveId", 0)
    If decided == 1 || decided == 2
        Return
    EndIf
    If decided != 0
        Diag(LOG_INFO(), "Save id " + decided + " is from the earlier random-id scheme. " + \
            "Re-deciding which disposition store this playthrough owns.")
    EndIf

    String id = PlaythroughId()
    If id == ""
        ; Undecided rather than wrong. StoreFile falls back to the legacy file
        ; meanwhile, and the next bootstrap asks again.
        Diag(LOG_WARN(), "SkyrimNet returned no save id, so the disposition store " + \
            "cannot be assigned to a playthrough yet. Using the shared file for now.")
        Return
    EndIf

    String owner = JsonUtil.GetStringValue(LegacyStoreFile(), "claimedById", "")
    ; A NEW GAME MUST NOT INHERIT AN UNCLAIMED STORE, 2026-09-28. "The first
    ; playthrough to run this inherits" was right for the playthrough that WROTE
    ; the file and wrong for a fresh game that merely got here first - a player
    ; who played before 1.4.1 and then started over. The new game took the old
    ; characters' WHY, LIMIT and ADDRESS, and AuthorDisposition, finding a WHY
    ; already stored, skipped authoring them at all ("authored before a save
    ; reload rolled the flag back"), so they kept the old prose over default
    ; numbers forever. Reported by a player 2026-09-28 as relationships that
    ; "carry over through different saves".
    ;
    ; The roster tells the two apart, because it lives in the co-save: the
    ; playthrough that wrote the file has enrolled people in it; a new game has
    ; enrolled nobody yet. An empty roster meeting an existing file takes a
    ; store of its own and leaves the file unclaimed for its real owner, who
    ; still claims it the next time that playthrough loads.
    If owner == "" && StorageUtil.FormListCount(None, "SNRom_Roster") == 0 && \
            JsonUtil.JsonExists(LegacyStoreFile())
        StorageUtil.SetIntValue(None, "SNRom_SaveId", 2)
        Diag(LOG_INFO(), "A new playthrough (" + id + ") found characters in the unclaimed " + \
            "disposition store from an earlier one and left them there. This one uses " + \
            LegacyStoreFile() + "_" + id + ".json and everyone begins as a stranger.")
    ElseIf owner == ""
        JsonUtil.SetStringValue(LegacyStoreFile(), "claimedById", id)
        JsonUtil.Save(LegacyStoreFile())
        StorageUtil.SetIntValue(None, "SNRom_SaveId", 1)
        Diag(LOG_INFO(), "This playthrough (" + id + ") now owns the existing disposition " + \
            "store. Everyone already authored keeps their character.")
    ElseIf owner == id
        StorageUtil.SetIntValue(None, "SNRom_SaveId", 1)
        Diag(LOG_INFO(), "Rejoined the main disposition store - same playthrough (" + id + \
            "), just a save made before it was claimed.")
    Else
        StorageUtil.SetIntValue(None, "SNRom_SaveId", 2)
        Diag(LOG_INFO(), "A different playthrough (" + id + "; the main store belongs to " + \
            owner + "). This one uses " + LegacyStoreFile() + "_" + id + ".json and " + \
            "everyone begins as a stranger, which is what a new game should mean.")
    EndIf
EndFunction

Function StartFreshStore()
    { Give THIS playthrough its own disposition store, leaving the legacy one to
      whoever claimed it. Takes no arguments, so it dispatches from the web API.

      Nothing is deleted: the store it leaves is untouched on disk, and
      AdoptLegacyStore returns to it. }
    If !_ready
        Return
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_SaveId", 2)
    WriteStorePointer()
    DashboardCacheStore()
    If _dashText || _dashNatives >= 14
        PushAllBondText()
    EndIf
    Diag(LOG_INFO(), "This playthrough now has its own disposition store: " + StoreFile() + \
        ".json. Nothing was deleted - the previous store is untouched, and " + \
        "AdoptLegacyStore returns to it.")
EndFunction

Function AdoptLegacyStore()
    { Reattach THIS playthrough to the main disposition store, taking ownership
      of it. For a save that was separated by an earlier version of this logic.

      Takes no arguments, so it dispatches from the web API. Safe and
      reversible: it moves which file this save READS and deletes nothing. }
    If !_ready
        Return
    EndIf
    String id = PlaythroughId()
    StorageUtil.SetIntValue(None, "SNRom_SaveId", 1)
    If id != ""
        JsonUtil.SetStringValue(LegacyStoreFile(), "claimedById", id)
        JsonUtil.Save(LegacyStoreFile())
    EndIf
    WriteStorePointer()
    DashboardCacheStore()
    If _dashText || _dashNatives >= 14
        PushAllBondText()
    EndIf
    Diag(LOG_INFO(), "Adopted the main disposition store, now claimed by playthrough '" + \
        id + "'. Reading " + StoreFile() + ".json - authored characters are visible again.")
EndFunction


Function WriteStorePointer() Global
    { Publishes which disposition file is live, for anything reading from
      outside the game - our own log analysis included.

      The store name is derived from a co-save Int, so nothing outside Skyrim
      can work it out. One key, rewritten every bootstrap so it can never go
      stale. This is also why the store is JsonUtil rather than the co-save at
      all: prefer a store you can verify over one you have to trust. }
    JsonUtil.SetStringValue("SNRom_Current", "store", StoreFile())
    JsonUtil.Save("SNRom_Current")
EndFunction

String Function StoreKey(Actor akActor, String asField) Global
    { Keyed on the reference FormID, not the name and not the ActorBase.

      Not the name: renamed and mod-spawned followers break it, which is the
      trap that dropped every event for an FMR child whose base name differed
      from her display name.

      Not the ActorBase: leveled generics share one base, so several NPCs would
      collide on a single key and overwrite each other's authored line.

      A dynamic reference FormID (FF...) is not guaranteed stable across load
      order changes. If one shifts, that NPC's stored text is orphaned and reads
      as blank - which is exactly the behavior we have today, so the failure
      mode is no worse than the bug this replaces. }
    Return akActor.GetFormID() + "." + asField
EndFunction

Function StoreSetText(Actor akActor, String asField, String asValue) Global
    { Writes AND saves. JsonUtil holds the file in memory until Save() is
      called, so skipping it means the value survives exactly until the game
      exits - reintroducing the bug in a different disguise. }
    If akActor == None || asValue == ""
        Return
    EndIf
    JsonUtil.SetStringValue(StoreFile(), StoreKey(akActor, asField), asValue)
    JsonUtil.Save(StoreFile())
EndFunction

Function StoreForgetText(Actor akActor, String asField) Global
    { StoreSetText refuses "", so that a missing answer never erases a good
      one. This is the way to mean it. }
    If akActor == None
        Return
    EndIf
    JsonUtil.UnsetStringValue(StoreFile(), StoreKey(akActor, asField))
    JsonUtil.Save(StoreFile())
    If asField == "Why"
        StorageUtil.UnsetStringValue(akActor, "SNRom_DispositionWhy")   ; StoreGetText's old location
    EndIf
EndFunction

String Function StoreGetText(Actor akActor, String asField, String asStoreName = "", Int aiFormId = 0) Global
    { Falls back to the old StorageUtil location so NPCs authored before this
      change keep working for the rest of the current session. Their value is
      still lost on the next load - nothing can recover a string the co-save
      never kept - but they degrade to blank rather than breaking.

      asStoreName names the store to read, for the one caller that must not
      ask SkyrimNet which store is live: the dashboard's refresh, which runs
      while the game is paused (OnDashboardRefresh). Empty, as every other
      caller leaves it, means StoreFile().

      aiFormId is akActor's form id when the caller already has it: the
      dashboard's text push, which gets it from SNRom_Native.FormIdOf once per
      actor instead of three GetFormID calls, each of which may wait a frame.
      0, as every other caller leaves it, means StoreKey() asks the actor. The
      key is the same either way. }
    If akActor == None
        Return ""
    EndIf
    String fromStore = asStoreName
    If fromStore == ""
        fromStore = StoreFile()
    EndIf
    ; jsonKey, NOT key: Key is a Papyrus type, and names ignore case.
    String jsonKey
    If aiFormId != 0
        jsonKey = aiFormId + "." + asField   ; StoreKey's shape, without the GetFormID call
    Else
        jsonKey = StoreKey(akActor, asField)
    EndIf
    String v = JsonUtil.GetStringValue(fromStore, jsonKey, "")
    If v != ""
        Return v
    EndIf
    ; Legacy fallback, spelled out rather than built by concatenation.
    ;
    ; Why only: LIMIT is new in this build, so there is no old value of it to
    ; find, and "SNRom_Disposition" + asField would have invented a key name
    ; that never existed. It also hid the real key from check.ps1, whose regex
    ; can only see the literal part before a concatenation - it reported
    ; "SNRom_Disposition is READ but never written", which was true of a string
    ; that is not actually a key.
    If asField == "Why"
        Return StorageUtil.GetStringValue(akActor, "SNRom_DispositionWhy", "")
    EndIf
    Return ""
EndFunction

Bool Function SlotStale(Float afPendingAt) Global
    If afPendingAt <= 0.0
        Return True
    EndIf
    Return (Utility.GetCurrentRealTime() - afPendingAt) > PendingTimeoutSeconds()
EndFunction

String Function VariantName() Global
    { SendCustomPromptToLLM's "variant" names a variant configured in
      OpenRouter.yaml.

      THIS FUNCTION MUST NOT BE NAMED LLMVariant - or any other case-variant
      of the "llmVariant" config key. The Papyrus compiler interns strings
      CASE-INSENSITIVELY, first spelling wins, and identifiers enter the table
      before literals. A function named LLMVariant claims the slot, the
      literal "llmVariant" below folds onto it, and the compiled pex asks
      SkyrimNet for "LLMVariant" - which fails the case-sensitive YAML lookup
      and silently returns the default. Proven by pex disassembly 2026-07-27;
      cost a full diagnostic cycle. The same applies to EVERY identifier vs
      EVERY config-key literal in a script: keep key names and identifiers
      spelled apart.

      DO NOT read "LLM returned empty response" as a variant fault. That
      message is what Papyrus receives for BOTH a genuine provider failure and
      the entirely unrelated case of a prompt with no [ system ]/[ user ]
      section markers, which produces an empty messages array and never
      reaches a provider at all. Chasing it through four variants cost most of
      a day; the marker bug was the real one. SkyrimNet.log names the
      difference - "Messages array is empty" - and Papyrus never sees it.

      What matters is the PROVIDER, not the model_name: KoboldCPP-style
      backends ignore the requested model and serve whatever is loaded, so a
      variant's model_name can disagree with reality without any error.

      Pick a variant whose provider runs your strongest instruction-following
      model, with generous max_tokens and structured output OFF - structured
      output forces a JSON schema that fights our labeled-line format.

      Prefer a LOW temperature. Every prompt this variant serves emits labeled
      lines that get parsed, not prose, and creative sampling is how those come
      back malformed. A variant tuned for diary or dialogue writing - warm, long,
      high temperature - is the wrong shape for this work even on a large model.
      Model capability scales up safely; sampling settings do not travel.

      Avoid naming a variant another subsystem owns. This defaulted to
      DiaryGeneration until 2026-08-19, which meant anyone who made their diary
      entries warmer or longer silently retuned every assessment this mod makes,
      with nothing on screen to connect cause to effect. It then briefly defaulted
      to CharacterProfileGeneration, which was the same mistake with a politer
      name - still somebody else's variant.

      The default is snrom_background: the variant this mod DECLARES in its
      manifest. Declaring it is what puts it on the Models page and what carries
      it into model presets, so it is the only name that is guaranteed to still
      exist after a user applies a preset - and the only one whose settings
      nobody else will retune underneath us.

      Deliberately configurable. Variant names, their providers, token limits
      and flags are entirely user-defined, and setups range from OpenRouter to
      several local endpoints on a LAN. There is no value that is right for
      everyone. }
    Return SkyrimNetApi.GetConfigString(CFG(), "llmVariant", "snrom_background")
EndFunction

Function ClearDisposition(Actor akActor)
    { Wipes every authored character field back to unset, so the next
      authoring starts from nothing.

      1.x also removed the Romantasy preference factions here. From 2.0 this
      mod writes no preferences, and leaves Romantasy's data alone (design 10,
      phase 5: "Do not clear another mod's data on the way out"). }
    If akActor == None
        Return
    EndIf
    StorageUtil.UnsetIntValue(akActor, "SNRom_Orientation")
    ApiTouch(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_OrientationKnown")
    ApiTouch(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_PhysMinTier")
    ApiTouch(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_PhysAttrBypass")
    ApiTouch(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_Ardor")
    StorageUtil.UnsetIntValue(akActor, "SNRom_Exclusivity")
    StorageUtil.SetIntValue(akActor, "SNRom_DispositionAuthored", 0)
    Diag(LOG_INFO(), "Cleared disposition for " + akActor.GetDisplayName() + \
        " - character fields unset")
EndFunction

String Function CHILD_LIST() Global
    { Enrolled children who hold no character, until they are grown. }
    Return "SNRom_ChildNoCharacter"
EndFunction

Function KeepChildrenOut()
    { NO CHILD HOLDS A CHARACTER (2.8). What authoring writes - whom they are
      drawn to, what intimacy asks of them, the blocks chosen to match - is
      about love, and until wpm148 a child who followed the player was given
      all of it. Romance was always refused them (RomanceApplicability), so
      nothing came of it, but they should not hold it. Every housekeeping,
      over whoever on the roster is a child now: their character is cleared
      and our blocks come off. The bond and its points stay.

      And the other way: someone on the list who is no longer a child, or the
      adult a child became (OnGrownUp), has their character written. }
    If _dashNatives < 50 || _bioApi < 0 || _bioWalkPending
        Return                                  ; SeverActions' blocks cannot be read yet
    EndIf
    If StorageUtil.FormListCount(None, "SNRom_Roster") > 0
        Actor[] kids = SNRom_Native.ChildrenAmong(StorageUtil.FormListToArray(None, "SNRom_Roster"))
        Int i = 0
        While kids && i < kids.Length
            If kids[i] != None
                ClearChildCharacter(kids[i])
            EndIf
            i += 1
        EndWhile
    EndIf
    Int n = StorageUtil.FormListCount(None, CHILD_LIST()) - 1
    While n >= 0
        Actor a = StorageUtil.FormListGet(None, CHILD_LIST(), n) as Actor
        If a == None || !a.IsChild()
            StorageUtil.FormListRemoveAt(None, CHILD_LIST(), n)
            If a != None && !a.IsDead() && IsEnrolled(a) && StorageUtil.GetIntValue(a, "SNRom_DispositionAuthored", 0) == 0
                Diag(LOG_INFO(), a.GetDisplayName() + " is no longer a child - writing their character.")
                AuthorDisposition(a)
            EndIf
        EndIf
        n -= 1
    EndWhile
EndFunction

Function ClearChildCharacter(Actor akActor)
    { Clears what authoring wrote for a child, and takes off the blocks we
      chose. Blocks the player put on them stay. Does nothing, and logs
      nothing, once there is nothing left. }
    StorageUtil.FormListAdd(None, CHILD_LIST(), akActor, False)
    Bool written = StorageUtil.GetIntValue(akActor, "SNRom_DispositionAuthored", 0) != 0 || \
        StorageUtil.HasIntValue(akActor, "SNRom_Orientation") || \
        StorageUtil.HasIntValue(akActor, "SNRom_OrientationKnown") || \
        StorageUtil.HasIntValue(akActor, "SNRom_PhysMinTier") || \
        StorageUtil.HasIntValue(akActor, "SNRom_PhysAttrBypass") || \
        StorageUtil.HasIntValue(akActor, "SNRom_Ardor") || \
        StorageUtil.HasIntValue(akActor, "SNRom_Exclusivity") || \
        StoreGetText(akActor, "Why") != "" || StoreGetText(akActor, "Limit") != ""
    Bool blocks = False
    If _bioApi == 1
        Int c = 0
        While c < 4
            blocks = blocks || StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_" + c, 0) > 0
            c += 1
        EndWhile
    EndIf
    String others = ","
    If _bioApiVer >= 4
        others = OthersStored(akActor, "OthersOurs")
    EndIf
    If !written && !blocks && others == ","
        Return
    EndIf
    Int took = 0
    If blocks
        took = BioRun(akActor, SNRom_SABio.AssignedTitles(akActor), BIO_LIFT(), -1, "a child")
        StorageUtil.UnsetIntValue(akActor, "SNRom_BioLiftedLimits")
        ; What the lift did not take was no longer ours alone: not ours now.
        Int r = 0
        While r < 4
            If StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_" + r, 0) > 0
                BioRecSet(akActor, r, "")
            EndIf
            r += 1
        EndWhile
    EndIf
    If others != ","
        String[] keys = StringUtil.Split(others, ",")
        Int i = 0
        While i < keys.Length
            If keys[i] != "" && SNRom_SABio.IsAppliedKey(akActor, keys[i]) && SNRom_SABio.UnapplyKey(akActor, keys[i])
                took += 1
            EndIf
            i += 1
        EndWhile
        OthersClear(akActor, "OthersOurs")
        OthersClear(akActor, "OthersLifted")
    EndIf
    If written
        ClearDisposition(akActor)
        StorageUtil.UnsetIntValue(akActor, "SNRom_DriftStepsIntimacy")
        StorageUtil.UnsetIntValue(akActor, "SNRom_DriftStepsArdor")
        StorageUtil.UnsetIntValue(akActor, "SNRom_DriftStepsExclusivity")
        StoreForgetText(akActor, "Why")
        StoreForgetText(akActor, "Limit")
    EndIf
    StorageUtil.FormListRemove(None, "SNRom_AuthorQueue", akActor, True)
    ApiTouch(akActor)
    If _dashText || _dashNatives >= 14
        PushBondText(akActor)
        PushBond(akActor, 0)
    EndIf
    Diag(LOG_INFO(), akActor.GetDisplayName() + " is a child: the character written for them is cleared, and " + \
        took + " bio blocks of ours came off. Their bond is kept, " + PointsOf(akActor) + " pts.")
EndFunction

Int Function EXCL_REDRAW_VERSION() Global
    Return 1
EndFunction

Function RedrawStrangers()
    { ONE-SHOT (2.8). The strangers authored before EXCLUSIVITY_BASIS existed
      came out "expects the usual arrangement" 84 times in 100, whatever their
      bio said or did not say (native/src/Leaning.h). Those still on that
      answer get the one they draw - for nearly half, the same again.

      ONLY WHERE NOTHING RESTS ON IT YET (the author, 2026-12-30): a Stranger,
      never sparked, no marriage or engagement on record, not moved there by
      drift, and no Attachment block of the player's, nor one of ours they
      took off. Closer bonds were lived with the answer they have. }
    If StorageUtil.GetIntValue(None, "SNRom_ExclRedraw", 0) >= EXCL_REDRAW_VERSION()
        Return
    EndIf
    If _dashNatives < 50 || _bioApi < 0 || _bioWalkPending
        Return                                  ; the player's blocks cannot be read yet
    EndIf
    ; Stamped before the work, as MigrateLegacyExclusivity is and for its reason.
    StorageUtil.SetIntValue(None, "SNRom_ExclRedraw", EXCL_REDRAW_VERSION())
    Int[] drawn = new Int[5]
    Int looked = 0
    Int theirs = 0
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && StorageUtil.GetIntValue(a, "SNRom_Exclusivity", -1) == 50 && \
                StorageUtil.GetIntValue(a, "SNRom_DispositionAuthored", 0) == 1 && \
                StorageUtil.GetIntValue(a, "SNRom_DriftStepsExclusivity", 0) == 0 && \
                StorageUtil.GetIntValue(a, "SNRom_Sparked", 0) == 0 && \
                TierOf(a) == 0 && !a.IsDead() && !a.IsChild() && \
                SNRom_Native.MarriageState(a) == 0 && !IsMarriedToPlayer(a)
            If StorageUtil.GetIntValue(a, "SNRom_BioOurs_2", 0) < 0 || BioPlayerHolds(a, BIO_ATTACHMENT())
                theirs += 1
            Else
                looked += 1
                Int at = SNRom_Native.NaturalLeaning(a)
                drawn[at] = drawn[at] + 1
                If at != 2
                    StorageUtil.SetIntValue(a, "SNRom_Exclusivity", at * 25)
                    ApiTouch(a)
                    Diag(LOG_INFO(), "Redrawn: " + a.GetDisplayName() + " exclusivity 50 -> " + (at * 25), True)
                    SyncOurBlocks(a, "?", "redrawn")
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Strangers on the usual arrangement redrawn: " + looked + " of " + n + " enrolled. Now untroubled " + \
        drawn[0] + ", accepting " + drawn[1] + ", conventional " + drawn[2] + ", possessive " + drawn[3] + \
        ", cannot share " + drawn[4] + ". Left alone for a block you chose: " + theirs + ".")
EndFunction

String Function BuildCircle(Actor akExclude)
    { The authored ENUM PROFILE of everyone else already traveling with the
      player, so a new disposition is made distinct from the ACTUAL CAST
      rather than from an abstraction.

      IT USED TO PASS THEIR WHY SENTENCES, AND THAT CAUSED THE SAMENESS IT
      EXISTS TO PREVENT. Elisif was handed "Bryling: She finds a profound,
      almost addictive sanctuary in the total surrender of her will and the
      physical dismantling of her composure" and answered "She finds a profound
      sanctuary in the total surrender of Haruk's will and the physical
      dismantling of his composure" - the same sentence with the pronouns
      swapped, which inverts the dynamic and is nonsense for her. The author spotted
      it in play on 2026-08-07.

      This is the oldest rule in snrom-prompt-lessons, broken by our own code:
      never put a valid, well-formed answer where the model is about to answer.
      The instruction beside it literally read "must not read as a variation on
      one of the others" and lost to proximity, as instructions always do here.

      Enums cannot be pasted back as a WHY - different field, wrong shape - and
      they are the BETTER comparison anyway: WHY resisted repetition across ~15
      authorings while every enum clustered, so the enums are where sameness
      actually shows up.

      Scope is what makes this tractable. We are not trying to be distinct
      across every NPC in Skyrim - only across the handful the player actually
      travels with and sees side by side.

      The prompt has always said "two different people must not come out the
      same", but it had no idea who the others were, so it was differentiating
      against nothing. This is the difference between "be varied" and "do not
      be another Kayla".

      Scope is what makes this tractable. We are not trying to be distinct
      across every NPC in Skyrim - only across the handful the player actually
      travels with and sees side by side, which is where sameness is
      perceptible at all. Two companions in the same room must not read alike;
      two strangers in opposite holds may be identical and nobody will ever
      know.

      Capped at five. Beyond that it is prompt weight for a comparison the
      player is not making, and the response cap punishes length. }
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Actor[] picked = new Actor[5]
    Float[] ranks = new Float[5]
    Int shown = 0
    Float now = Utility.GetCurrentGameTime()

    ; ONE PASS, keeping the best five in order as it goes. This was a selection
    ; sort - five passes, each asking every companion IsFollowing - written for
    ; a roster of about 20. At 122 that is some 600 follower checks, each
    ; waiting for a frame, and a re-author from the dashboard took 39 seconds
    ; to answer (2026-10-01).
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        ; Only someone actually authored. An unauthored NPC carries nothing
        ; but mapper defaults, and listing those differentiates against a
        ; fiction.
        If a != None && a != akExclude && \
           StorageUtil.GetIntValue(a, "SNRom_DispositionAuthored", 0) == 1
            ; Rank = when they last traveled with the player, with current
            ; followers lifted above every former one. Game time is days
            ; since game start and will not approach the offset in any
            ; playthrough, so the two bands cannot overlap.
            ;
            ; IsFollowing waits for a frame, so it is asked only of someone
            ; stamped in the last day: the follower sweep stamps everyone
            ; following on every pass, so nobody older can be following now.
            Float rank = StorageUtil.GetFloatValue(a, "SNRom_LastFollowingAt", 0.0)
            If rank > 0.0 && now - rank < 1.0 && IsFollowing(a)
                rank += 1000000.0
            EndIf
            ; Into the five, highest first. A tie keeps the one met first, as
            ; the old sort did.
            Int slot = -1
            If shown < 5
                slot = shown
                shown += 1
            ElseIf rank > ranks[4]
                slot = 4
            EndIf
            If slot >= 0
                While slot > 0 && rank > ranks[slot - 1]
                    picked[slot] = picked[slot - 1]
                    ranks[slot] = ranks[slot - 1]
                    slot -= 1
                EndWhile
                picked[slot] = a
                ranks[slot] = rank
            EndIf
        EndIf
        i += 1
    EndWhile

    String out = ""
    Int k = 0
    While k < shown
        Actor best = picked[k]
        If out != ""
            out += "   "
        EndIf
        out += "- " + best.GetDisplayName() + ": " + \
            SNRom_Decorators.IntimacyWordFromTier( \
                StorageUtil.GetIntValue(best, "SNRom_PhysMinTier", 4)) + \
            ", " + SNRom_Decorators.ArdorWord( \
                StorageUtil.GetIntValue(best, "SNRom_Ardor", 2)) + \
            ", exclusivity " + StorageUtil.GetIntValue(best, "SNRom_Exclusivity", 50)
        k += 1
    EndWhile
    Return out
EndFunction

Function UnenrollByName(String asName)
    { Un-enroll someone who is nowhere near the player.

      WHY THIS EXISTS. UnenrollActor needs an Actor, and the web API can only
      supply one as a FormID or a SkyrimNet UUID. Both are easy to obtain for
      someone standing in front of the player - nearby-actors lists them - and
      genuinely hard to obtain for anyone else. Sibbi Black-Briar is the case
      that forced it: accidentally recruited before the two-hour release window
      existed, sitting in Riften jail, and with no row in the disposition store
      to recover a FormID from because he was authored before WHY was written
      to JsonUtil at all. Nothing available could name him.

      THE ROSTER IS THE ANSWER, and it is better than FindActorByName. It is a
      FormList of the exact Actors we enrolled, held whether or not their 3D is
      loaded, so a name lookup against it reaches anyone we are tracking no
      matter where they are. FindActorByName is the fallback for the one case
      the roster cannot serve - an actor Romantasy knows and we never enrolled -
      and it carries the Nicollette hazard documented on ResolveFromBase, where
      a display name and a base name disagree.

      Matching is on the DISPLAY name, because that is what the player and
      every log line calls them. Papyrus compares strings case-insensitively,
      so the caller does not have to match capitalisation. }
    If !_ready || asName == ""
        Return
    EndIf
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && a.GetDisplayName() == asName
            UnenrollActor(a)
            Return
        EndIf
        i += 1
    EndWhile

    Actor found = SkyrimNetApi.FindActorByName(asName)
    If found != None
        Diag(LOG_WARN(), "'" + asName + "' was not on the roster - un-enrolling the " + \
            "actor SkyrimNet resolved by that name instead. Verify this was the " + \
            "person meant; display and base names can disagree.")
        UnenrollActor(found)
        Return
    EndIf
    Diag(LOG_ERROR(), "Cannot un-enroll '" + asName + "' - nobody by that name is on " + \
        "the roster and SkyrimNet could not resolve them. Check the spelling against " + \
        "a log line; the display name is what is matched.")
EndFunction

String Function BlockedFaction(Actor akActor) Global
    { FACTIONS NEVER ENROLLED (2.6, a player's request). The name of the
      blocked faction that keeps akActor off every automatic route into the
      roster - following, the spark action, talking with the player - or "".
      The list is the player's, chosen in the dashboard when they remove
      someone from the roster, and is the same in every playthrough
      (FactionBlock.h). By hand still enrolls anyone, as it does someone the
      player unenrolled. Nobody already enrolled is touched. }
    If akActor == None || StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) < 40
        Return ""
    EndIf
    Return SNRom_Native.BlockedFactionOf(akActor)
EndFunction

Function UnenrollActor(Actor akActor)
    { Undo an accidental enrollment. Dispatch via the web API:
        functionName UnenrollActor, arguments ["0x0001B136"]

      NOT A RESET. Their points, character and prose stay stored; what this
      does is stop us ever acting on them again: off the roster, so neither
      assessor can enumerate them and BuildCircle cannot cite them; out of
      SNRom_Bond and SNRom_Enrolled cleared, so nothing reads them as enrolled;
      and the debounce stamp cleared.

      NEVER RE-ENROLLED AUTOMATICALLY (2.1). SNRom_NoAutoEnroll keeps them off
      every automatic route - following, the spark action, and talking with
      the player - so an unenrolment sticks. Only enrolling them by hand lifts
      it (the author, 2026-10-05). }
    If akActor == None
        Return
    EndIf
    String who = akActor.GetDisplayName()
    StorageUtil.SetIntValue(akActor, "SNRom_NoAutoEnroll", 1)
    StorageUtil.FormListRemove(None, "SNRom_Roster", akActor, True)
    StorageUtil.UnsetIntValue(akActor, "SNRom_Enrolled")
    ApiTouch(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_AutoEnrolled")
    If _bond != None
        akActor.RemoveFromFaction(_bond)
    EndIf
    If _enmity != None
        akActor.RemoveFromFaction(_enmity)
    EndIf
    StorageUtil.UnsetFloatValue(akActor, "SNRom_FirstSeenFollowing")
    ApiTouch(akActor)
    StorageUtil.FormListRemove(None, PENDING_LIST(), akActor, True)
    StorageUtil.UnsetFloatValue(akActor, "SNRom_LastTalkCheck")
    StorageUtil.UnsetFloatValue(akActor, "SNRom_LastSparkCheck")
    ; Drift state too, for the same reason as the two above: if they are ever
    ; deliberately re-added, a stale review clock and a half-full evidence
    ; counter would let their personality move on the strength of a life they
    ; lived before we stopped watching.
    StorageUtil.UnsetFloatValue(akActor, "SNRom_LastDriftCheck")
    StorageUtil.UnsetIntValue(akActor, "SNRom_EventsSinceDrift")
    StorageUtil.UnsetFloatValue(akActor, "SNRom_DriftFirstDay")
    StorageUtil.UnsetFloatValue(akActor, "SNRom_DriftLastDay")
    StorageUtil.UnsetIntValue(akActor, "SNRom_DriftStepsIntimacy")
    StorageUtil.UnsetIntValue(akActor, "SNRom_DriftStepsArdor")
    StorageUtil.UnsetIntValue(akActor, "SNRom_DriftStepsExclusivity")
    Diag(LOG_INFO(), "Un-enrolled " + who + " - off the roster and out of SNRom_Bond, no longer " + \
        "assessed. Roster now " + StorageUtil.FormListCount(None, "SNRom_Roster"))
EndFunction

; ===========================================================================
; GROWING UP KEEPS THE BOND (2.8, F3)
; ===========================================================================

Event OnBondMoves(String asEventName, String asAdult, Float afUnused, Form akSender)
    { SNRom_BondMoves, from GrownUp.cpp: akSender is the child's body, about
      to be deleted; asAdult the reference they are now. The DLL has moved the
      history and the joining day; this moves what StorageUtil and the text
      store keep, the roster and the factions.

      EVERY KEY OF OURS, BY PREFIX, not a list: a list would miss the next one
      somebody adds. Except the bio blocks' records: the blocks themselves are
      SeverActions', kept on the old body, so "ours is on them" would be read
      as the player having taken it off. Theirs are chosen afresh at the end. }
    Actor kid = akSender as Actor
    Actor grown = Game.GetFormEx(asAdult as Int) as Actor
    If kid == None || grown == None || kid == grown
        Diag(LOG_ERROR(), "Grown up: the bond could not be moved to " + asAdult + " - one of the two bodies is gone.")
        Return
    EndIf
    Bool wasEnrolled = IsEnrolled(kid)
    If IsEnrolled(grown)
        Diag(LOG_WARN(), "Grown up: " + grown.GetDisplayName() + " already has a bond as an adult; the child's is left.")
        Return
    EndIf
    Int moved = 0
    Int i = 0
    String[] names = StorageUtil.debug_AllObjIntKeys(kid)
    While i < names.Length
        If MovesWithThem(names[i])
            StorageUtil.SetIntValue(grown, names[i], StorageUtil.GetIntValue(kid, names[i]))
            moved += 1
        EndIf
        i += 1
    EndWhile
    names = StorageUtil.debug_AllObjFloatKeys(kid)
    i = 0
    While i < names.Length
        If MovesWithThem(names[i])
            StorageUtil.SetFloatValue(grown, names[i], StorageUtil.GetFloatValue(kid, names[i]))
            moved += 1
        EndIf
        i += 1
    EndWhile
    names = StorageUtil.debug_AllObjStringKeys(kid)
    i = 0
    While i < names.Length
        If MovesWithThem(names[i])
            StorageUtil.SetStringValue(grown, names[i], StorageUtil.GetStringValue(kid, names[i]))
            moved += 1
        EndIf
        i += 1
    EndWhile
    names = StorageUtil.debug_AllObjFormKeys(kid)
    i = 0
    While i < names.Length
        If MovesWithThem(names[i])
            StorageUtil.SetFormValue(grown, names[i], StorageUtil.GetFormValue(kid, names[i]))
            moved += 1
        EndIf
        i += 1
    EndWhile
    Int texts = MoveText(kid, grown, "Why") + MoveText(kid, grown, "Limit") + MoveText(kid, grown, "Address") + \
        MoveText(kid, grown, "AddressDropped") + MoveText(kid, grown, "History")
    ; The old reference id is used again by the game one day: nothing of
    ; theirs may be waiting under it for whoever gets it.
    StorageUtil.ClearAllObjPrefix(kid, "SNRom_")
    StorageUtil.FormListRemove(None, "SNRom_RecentTalkers", kid, True)
    StorageUtil.FormListRemove(None, "SNRom_AuthorQueue", kid, True)
    StorageUtil.FormListRemove(None, CHILD_LIST(), kid, True)
    If StorageUtil.FormListFind(None, PENDING_LIST(), kid) >= 0
        StorageUtil.FormListRemove(None, PENDING_LIST(), kid, True)
        StorageUtil.FormListAdd(None, PENDING_LIST(), grown, False)
    EndIf
    StorageUtil.FormListRemove(None, "SNRom_Roster", kid, True)
    SNRom_Native.DropBond(kid)
    ApiTouch(kid)
    If wasEnrolled
        StorageUtil.SetIntValue(grown, "SNRom_Enrolled", 1)
        StorageUtil.FormListAdd(None, "SNRom_Roster", grown, False)
        JoinBondFaction(grown)
        ApiTouch(grown)
        If StorageUtil.GetIntValue(grown, "SNRom_DispositionAuthored", 0) != 0
            SyncAfterAuthoring(grown, "?")
        Else
            ; A child holds no character. The next housekeeping writes theirs
            ; (KeepChildrenOut), by when their bio is an adult's.
            StorageUtil.FormListAdd(None, CHILD_LIST(), grown, False)
        EndIf
    EndIf
    Diag(LOG_INFO(), "Grown up: " + grown.GetDisplayName() + " kept what was theirs: enrolled " + wasEnrolled + ", " + \
        moved + " values and " + texts + " texts moved, " + PointsOf(grown) + " pts, " + TierName(TierOf(grown)) + \
        ". Left on the child's body: " + StorageUtil.CountAllObjPrefix(kid, "SNRom_") + ".")
EndEvent

Bool Function MovesWithThem(String asKey) Global
    { Ours, and not a record of a bio block SeverActions put on the old body.
      Compared with ==, which ignores case: PapyrusUtil hands keys back in
      lower case. }
    Return StringUtil.Substring(asKey, 0, 6) == "SNRom_" && StringUtil.Substring(asKey, 0, 9) != "SNRom_Bio"
EndFunction

Int Function MoveText(Actor akFrom, Actor akTo, String asField) Global
    { One field of the text store. 1 when there was something to move. }
    String said = StoreGetText(akFrom, asField)
    If said == ""
        Return 0
    EndIf
    JsonUtil.UnsetStringValue(StoreFile(), StoreKey(akFrom, asField))
    StoreSetText(akTo, asField, said)
    Return 1
EndFunction

; ===========================================================================
; WALKING SIDE BY SIDE (2.8)
;
; "Walk with me." Agreed in conversation, whoever asked (the actions
; WalkTogether and WalkTogetherEnd). The DLL says whether one can begin, keeps them at the player's
; side and ends one that can go no further (Walk.h); here it is begun, ended
; and remembered. What kind of walk it is, is in what they say to each other.
; ===========================================================================

Actor _walking          ; kept in the save: ResumeWalk
Float _walkSince        ; game day they set off

Function WalkTogether(Actor akActor)
    { Action WalkTogether: the two have just agreed to walk side by side. }
    If akActor != None && _ready
        BeginWalk(akActor, "agreed in conversation")
    EndIf
EndFunction

Function WalkTogetherEnd(Actor akActor)
    { Action WalkTogetherEnd: one of them said it is time to stop. }
    If akActor != None && akActor == _walking
        EndWalk("one of them said so", True)
    EndIf
EndFunction

String Function EndWalkByHand(Actor akActor)
    { The button on their card, for when talk does not end it. To both of them
      the walk came to its end. }
    If akActor != _walking
        Return Tr("act.notWalking", "{0} is not walking with you now.", akActor.GetDisplayName())
    EndIf
    EndWalk("the button on their card", True)
    Return Tr("act.walkEnded", "Your walk with {0} is over.", akActor.GetDisplayName())
EndFunction

Function BeginWalk(Actor akWho, String asHow)
    { Nothing when they are walking already: the action can be picked twice. }
    If _dashNatives < 52 || akWho == _walking
        Return
    EndIf
    String why = SNRom_Native.WalkWhyNot(akWho)
    If why != ""
        Diag(LOG_INFO(), "Walk: not with " + akWho.GetDisplayName() + " now (" + asHow + "): " + why + ".")
        Return
    EndIf
    ; Again, for the other of the two: the question above let it run.
    If akWho == _walking
        Return
    EndIf
    _walking = akWho
    _walkSince = Utility.GetCurrentGameTime()
    Bool held = SNRom_Native.WalkHold(akWho, True)
    SNRom_Native.WalkWatch(akWho)
    Actor player = Game.GetPlayer()
    SkyrimNetApi.RegisterPersistentEvent(akWho.GetDisplayName() + " and " + player.GetDisplayName() + \
        " set off on a walk together, side by side.", akWho, player)
    Diag(LOG_INFO(), "Walk: " + akWho.GetDisplayName() + " beside the player (" + asHow + "); " + \
        akWho.GetDistance(player) + " away, sit state " + akWho.GetSitState() + ", following " + IsFollowing(akWho) + \
        ", held from SeverActions " + held + ", a child " + akWho.IsChild() + ".")
    ; How it ends, said once in a playthrough.
    If StorageUtil.GetIntValue(None, "SNRom_WalkHintShown", 0) == 0
        StorageUtil.SetIntValue(None, "SNRom_WalkHintShown", 1)
        Debug.Notification(Tr("walk.hint", "{0} walks beside you. When you have had enough, tell them, or end it on their card.", akWho.GetDisplayName()))
    EndIf
    If akWho.GetSitState() > 0
        akWho.SendModEvent("SNRom_WalkStandUp")
    EndIf
EndFunction

Event OnWalkStandUp(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_WalkStandUp, on a stack of its own: they were sitting when they
      said yes. Given a few seconds to get up by themselves; moved to where
      they already are, which frees them of the seat, if they have not. }
    Actor who = akSender as Actor
    Utility.Wait(5.0)
    If who == None || who != _walking || who.GetSitState() == 0
        Return
    EndIf
    Diag(LOG_INFO(), "Walk: " + who.GetDisplayName() + " is still sitting (" + who.GetSitState() + "), so is got up.")
    who.MoveTo(who)
EndEvent

Event OnWalkOver(String asEventName, String asWhy, Float afTold, Form akSender)
    { SNRom_WalkOver, from Walk.cpp, which has already let akSender go. No
      sender: they are nowhere to be found. }
    If _walking != None && (akSender == None || (akSender as Actor) == _walking)
        EndWalk(asWhy, afTold > 0.0)
    EndIf
EndEvent

Function ResumeWalk()
    { A save made during a walk. The game keeps KeepOffsetFromActor in the save
      and nothing of what turns them to face where they are going, which is the
      DLL's, so unless it is taken up again they are held at the player's side
      walking backwards (Madena, 2026-12-31). The clear alone did not take that
      soon after a load. So the walk goes on; or, when it cannot, they are let
      go now and once more a few seconds later. Runs after the load sweep has
      let SeverActions have them back, so the hold is asked for again. }
    If _walking == None
        Return
    EndIf
    Actor who = _walking
    Actor player = Game.GetPlayer()
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) < 52 || who.IsDead() || !who.Is3DLoaded() || \
        who.IsInCombat() || player.IsInCombat() || who.GetDistance(player) > 2000.0
        EndWalk("a save was loaded, and the walk could not go on", False)
        who.SendModEvent("SNRom_WalkFreeAgain")
        Return
    EndIf
    Bool held = SNRom_Native.WalkHold(who, True)
    SNRom_Native.WalkWatch(who)
    Diag(LOG_INFO(), "Walk: a save was loaded; " + who.GetDisplayName() + " walks on beside the player, " + \
        who.GetDistance(player) + " away, held from SeverActions " + held + ".")
EndFunction

Event OnWalkFreeAgain(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_WalkFreeAgain, on a stack of its own: the second release (ResumeWalk). }
    Actor who = akSender as Actor
    Utility.Wait(6.0)
    If who == None || who == _walking || who.IsDead()
        Return
    EndIf
    who.ClearKeepOffsetFromActor()
    who.EvaluatePackage()
    Diag(LOG_INFO(), "Walk: " + who.GetDisplayName() + " let go a second time.")
EndEvent

Function EndWalk(String asWhy, Bool abTold)
    { abTold: it came to its end, which both remember. A fight or a scene
      speaks for itself. }
    If _walking == None
        Return
    EndIf
    Actor who = _walking
    _walking = None
    Bool ours = StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) >= 47
    If ours
        ; First, and a moment for a spot already on its way to land.
        ; Counted in menus too: the dashboard may have the game paused.
        SNRom_Native.WalkWatch(None)
        Utility.WaitMenuMode(0.3)
    EndIf
    who.SetHeadTracking(True)
    who.ClearKeepOffsetFromActor()
    If !who.IsDead()
        who.EvaluatePackage()
    EndIf
    Float walked = (Utility.GetCurrentGameTime() - _walkSince) * 24.0
    If ours
        SNRom_Native.WalkHold(who, False)
        ; A quarter of a game hour or more is time spent together.
        If walked >= 0.25
            SNRom_Native.TogetherNote(who, "a walk together")
        EndIf
    EndIf
    If abTold && !who.IsDead()
        SkyrimNetApi.RegisterPersistentEvent(who.GetDisplayName() + " and " + Game.GetPlayer().GetDisplayName() + \
            " came to the end of their walk together.", who, Game.GetPlayer())
    EndIf
    Diag(LOG_INFO(), "Walk: " + who.GetDisplayName() + " let go (" + asWhy + ") after " + walked + " game hours.")
EndFunction

Function ReauthorCharacter(Actor akActor)
    { Re-author the character block - orientation, intimacy, ardor,
      exclusivity, WHY, LIMIT, ADDRESS - from the record.

      Dispatch by hand with execute-quest-script-function, questEditorId
      SNRom_Quest, scriptName SNRom_Bridge, functionName ReauthorCharacter, one
      hex FormID argument.

      THE SAME AS ReauthorDisposition FROM 2.0. In 1.x that one also added
      Romantasy preferences, permanently, and this was the character-only
      path; with no preferences there is only the character. Both names are
      kept because the dashboard and every note on dispatching them use them. }
    If akActor == None
        Return
    EndIf
    ReauthorDisposition(akActor)
EndFunction


Function ReauthorDisposition(Actor akActor)
    { Bypasses the once-only guard. Needed for two real cases:

      1. NPCs authored before a schema change. Jordis and Kayla were authored
         when the prompt only produced likes and dislikes, so their
         orientation, intimacy, ardor and exclusivity were never written -
         the two most developed relationships in the save were the only two
         with no authored character.
      2. A player who has pre-seeded facts (a SeverActions custom bio block,
         say) and wants them picked up now rather than never.

      Safe to repeat from 2.2 (WP-D): the fresh response is a new baseline,
      and the steps drift earned are applied on top (KeepDrift). }
    If akActor == None
        Return
    EndIf
    If akActor.IsChild()
        AuthorDisposition(akActor)              ; says why not; nothing lifted, nothing forced
        Return
    EndIf
    Diag(LOG_INFO(), "Re-authoring disposition for " + akActor.GetDisplayName())
    ; DELIBERATELY NOT ZEROING SNRom_DispositionAuthored.
    ;
    ; It used to be zeroed here to get past AuthorDisposition's once-only check,
    ; and SNRom_ForceAuthor below has been the real bypass since the on-disk
    ; store started being consulted. The zero was legacy - and once
    ; PreferencesAreForeign started reading that same flag as the ours/theirs
    ; marker, it became actively harmful: zeroing it made this mod's OWN
    ; preferences look like another author's, so the guard refused to touch them
    ; and re-authoring silently stopped replacing anything.
    ;
    ; That defeated the whole point of API 3's replaceable preferences. Observed
    ; on Endarie 2026-08-22: "already holds preferences this mod did not write
    ; (2 of them)" - both of them ours.
    ; Zeroing the Int is no longer sufficient on its own - AuthorDisposition
    ; also consults the on-disk store, which does not roll back and would
    ; refuse. This says "yes, I mean it", and AuthorDisposition consumes it.
    StorageUtil.SetIntValue(akActor, "SNRom_ForceAuthor", 1)
    ; Our own blocks come off first, or the prompt would read our last guess
    ; as the player's direct answer and copy it back. Put back (or replaced)
    ; when the authoring call answers, whatever it answers.
    LiftOurBlocks(akActor)
    AuthorDisposition(akActor)
EndFunction

Function AuthorDisposition(Actor akActor)
    If !_ready || akActor == None
        Return
    EndIf
    ; EVERY ROUTE TO A CHARACTER ENDS HERE, the queue and the repairs too, so
    ; this is where a child is turned away for good. See KeepChildrenOut.
    If akActor.IsChild()
        StorageUtil.UnsetIntValue(akActor, "SNRom_ForceAuthor")
        StorageUtil.FormListAdd(None, CHILD_LIST(), akActor, False)
        Diag(LOG_INFO(), "Not authoring " + akActor.GetDisplayName() + " - a child. It is written once they are grown.")
        AnnounceAuthored(akActor, akActor.GetDisplayName() + " is a child. Their character is written once they are grown.")
        Return
    EndIf
    ; 1 = LLM-authored: never redo - her opinions are her personality now, and
    ; a re-enrollment after EndRomance must not reroll who she is.
    ; 2 = archetype fallback: DO retry - the fallback was a stopgap, and a
    ; fresh enrollment is the natural moment to upgrade it to the real thing.
    ;
    ; SNRom_ForceAuthor BYPASSES THIS GUARD TOO, and leaving it out of the
    ; condition made ReauthorDisposition a silent no-op for exactly the actors
    ; it exists to serve.
    ;
    ; ReauthorDisposition used to zero the flag above, which got it past this
    ; line. 1.0.2 stopped doing that - correctly, because zeroing it made this
    ; mod's own preferences look foreign to PreferencesAreForeign - and set
    ; SNRom_ForceAuthor instead, on the understanding that the force flag was
    ; "the real bypass". It was only ever the bypass for the ON-DISK guard
    ; below. This one still tested the Int alone, hit Return before the force
    ; flag was ever read, and returned WITHOUT LOGGING ANYTHING.
    ;
    ; Caught on Silana and Lisette 2026-08-24: both logged "Re-authoring
    ; disposition", neither ever dispatched, and nothing said why. Fastred in
    ; the same batch worked, which is what made it look like an LLM problem
    ; rather than a gate - her flag was 0, so she sailed past a guard the other
    ; two hit. A silent Return that only fires for SOME actors is the worst
    ; possible shape for this bug, hence the log line.
    If StorageUtil.GetIntValue(akActor, "SNRom_DispositionAuthored", 0) == 1 &&        StorageUtil.GetIntValue(akActor, "SNRom_ForceAuthor", 0) == 0
        Diag(LOG_INFO(), "Not authoring " + akActor.GetDisplayName() +             " - already LLM-authored. ReauthorDisposition forces a redo.")
        SyncAfterAuthoring(akActor, "?")   ; re-enrolled: blocks from the character they already have
        Return
    EndIf
    ; SECOND GUARD, ON DISK RATHER THAN IN THE SAVE.
    ;
    ; The flag above lives in StorageUtil and ROLLS BACK WITH A SAVE RELOAD.
    ; Romantasy's preferences do not - it keeps its own persistent copy and
    ; restores it - so reloading past an authoring forgets that it happened
    ; while leaving everything it granted in place. The next enrollment would
    ; then stack a whole fresh set on top, permanently, and preference removal
    ; cannot survive a reload either.
    ;
    ; StoreGetText reads the disposition JSON, a FILE - not save data, so it
    ; does not roll back. A stored WHY is durable evidence that this person was
    ; authored, whatever the save believes. Checked second because it is a
    ; string read and the Int above answers the common case.
    ;
    ; THE FILE IS NOW PER-PLAYTHROUGH, and this guard is the reason that matters
    ; more than the prose inheritance. Before StoreFile() was split by save id,
    ; a SECOND playthrough read the FIRST one's file - so this check found a WHY
    ; for every vanilla NPC and refused to author them. A new game therefore
    ; kept the old character AND could never write a new one; the two halves of
    ; the bug hid each other, because the stale disposition looked like a
    ; working one. Scoped to the playthrough, "does not roll back" is true where
    ; it needs to be and false where it must be.
    ;
    ; THE HAZARD IS REAL BUT UNPROVEN. It was added believing Karita had been
    ; double-authored, 4 likes then 7. She had not: there are TWO NPCs named
    ; Karita in Skyrim - 0x01A6C7 and 0x0BC07E - and each was authored once,
    ; correctly. The author caught it. The guard is kept because the rollback
    ; asymmetry is independently documented and the cost is one string read,
    ; not because that incident demonstrated it.
    ;
    ; EXPLICIT RE-AUTHORING MUST STILL WORK. ReauthorDisposition forces a rerun
    ; by zeroing the Int above - but the store still holds the WHY, so this
    ; check would block every ReauthorCharacter and ReauthorDisposition on
    ; anyone ever authored. That is the entire dev workflow. The force flag is
    ; what distinguishes "the save forgot" from "I asked for this".
    If StoreGetText(akActor, "Why") != "" && \
       StorageUtil.GetIntValue(akActor, "SNRom_ForceAuthor", 0) == 0
        Diag(LOG_INFO(), "Not authoring " + akActor.GetDisplayName() + \
            " - the disposition store still holds their WHY, so they were authored before " + \
            "a save reload rolled the flag back. Repairing the flag instead.")
        StorageUtil.SetIntValue(akActor, "SNRom_DispositionAuthored", 1)
        SyncAfterAuthoring(akActor, "?")
        Return
    EndIf
    If _pendingActor != None || AuthorApplying()
        ; QUEUED, not dropped. Dropping was acceptable while authoring only
        ; happened on a deliberate one-at-a-time BeginSpark; with auto-enroll,
        ; hiring two mercenaries in the same breath would have silently left
        ; the second one with no personality forever.
        ;
        ; SNRom_ForceAuthor IS DELIBERATELY STILL SET WHEN THIS RETURNS. Being
        ; queued is not being authored - the dequeue calls this function again
        ; from the top, and the flag has to survive that round trip or the
        ; second pass refuses the very work the first pass accepted.
        ;
        ; It used to be consumed ABOVE this block, so a forced re-author lost
        ; its force the moment anything else was already in flight. Invisible
        ; until the guard at the top learned to read the flag: re-authoring
        ; three followers at once, the first was authored and the other two
        ; were refused on dequeue (Silana yes, Lisette and Fastred no,
        ; 2026-08-24).
        StorageUtil.FormListAdd(None, "SNRom_AuthorQueue", akActor, False)
        Diag(LOG_INFO(), "Authoring busy; queued " + akActor.GetDisplayName() + \
            " (queue depth " + StorageUtil.FormListCount(None, "SNRom_AuthorQueue") + ")")
        Return
    EndIf
    ; Consumed here - past every early return that could still need it, and
    ; before anything that actually authors, so a forced run cannot leak into
    ; the next enrollment.
    StorageUtil.UnsetIntValue(akActor, "SNRom_ForceAuthor")
    If SkyrimNetApi.GetConfigBool(CFG(), "enrollmentLlmPreferences", True) == False
        ApplyArchetype(akActor)
        Return
    EndIf

    _pendingActor = akActor
    _pendingName  = akActor.GetDisplayName()

    ; npc_uuid lets the prompt call render_character_profile, which is the
    ; ONLY way this call sees who the NPC actually is. The old hand-built
    ; npc_bio was twelve words - race, sex, level, "traveling companion" -
    ; and the model was being asked to author a sexual orientation from it.
    ; It invented one for Lynea and hard-blocked her romance. The stub is kept
    ; as a fallback ONLY, for when the profile fails to render.
    ;
    ; IT DOES NOT PICK UP SeverActions' custom bio blocks. This comment used to
    ; claim it did - that they rendered into the character profile, so anything
    ; pre-seeded in PrismaUI arrived as established fact for free. It was never
    ; true under either of SeverActions' designs: the old bioslot submodules and
    ; the revived 0040_severactions_bio_blocks both gate on full/thoughts/
    ; transform, and the profile is assembled from six bio_* modes. The prompt
    ; now calls custom_bio_blocks(npc_uuid) itself, guarded on SeverActions.esp.
    ; A comment asserting a thing works is not evidence that it does; this one
    ; sat here unexamined while the feature it described was removed entirely
    ; and then rebuilt differently.
    ; npc_formid is an INTEGER and the template derives the UUID from it with
    ; formid_to_uuid(). Passing GetEntityUUID's STRING instead looks obviously
    ; right and silently fails: render_character_profile returns "" with NO
    ; error logged, the {% else %} fallback fires, and the model authors from
    ; the twelve-word stub exactly as before - a fix that changes nothing and
    ; reports success. Copied from sever_relationship_assess.prompt:4, which
    ; is the shape known to work on this setup.
    ; ── npc_married: STATE THE FACT, DO NOT HOPE THE BIO CARRIES IT ──────────
    ; Jarl Elisif the Fair is married to the player through MARAS, and was
    ; authored ORIENTATION: WOMEN / BASIS: STATED twice out of three attempts -
    ; STATED being the one confidence level allowed to refuse a romance. The
    ; model was not being perverse: with dynamic bio updates turned off, the
    ; static bio is everything it sees, and the static bio says nothing about
    ; who she married. It was asked to infer an orientation with no evidence
    ; and it obliged, which is the failure mode this prompt already warns about.
    ;
    ; Papyrus KNOWS. IsMarriedToPlayer reads the vanilla faction and MARAS
    ; directly, so the fact can be asserted rather than inferred - and it works
    ; for every NPC automatically, with no per-character bio editing and no
    ; dependency on dynamic bios being enabled.
    ;
    ; This is the general lesson, not an Elisif patch: anything Papyrus can
    ; establish should be STATED in the context, never left for the model to
    ; deduce from prose that may not mention it.
    ; ── KEEP ctx SHORT. A malformed or over-long payload loses EVERYTHING ────
    ;
    ; 2026-08-06: authoring broke completely for every NPC. The template
    ; rendered - catalogue, rules, answer form all present - but npc_name,
    ; npc_bio, npc_formid and cat_seed were ALL undefined, so the model was sent
    ; literal "{{ npc_name }}" and replied "Please provide the details". Two
    ; NPCs, identical failure, so not data-dependent.
    ;
    ; The context is one JSON string. If it is truncated or malformed anywhere,
    ; the WHOLE object is rejected and every field silently becomes undefined -
    ; there is no partial parse and no error. So ctx size is a correctness
    ; concern, not a performance one, and `circle` is the dangerous field: five
    ; roster members' full WHY sentences, unbounded.
    ;
    ; player_name and player_sex are REMOVED rather than shortened. SkyrimNet
    ; already supplies player.name and player.gender as globals to every
    ; prompt - passing our own copies was duplicating data we get for free and
    ; spending payload on it. Check what the engine already gives you before
    ; adding a field.
    ActorBase b = akActor.GetActorBase()
    String circleText = SNRom_Decorators.JsonEscape(BuildCircle(akActor))
    ; Hard cap. BuildCircle is already limited to 5 entries, but each carries a
    ; free-text WHY of unbounded length, so the entry count bounds nothing.
    If StringUtil.GetLength(circleText) > 600
        circleText = StringUtil.Substring(circleText, 0, 600)
        Diag(LOG_WARN(), "Circle text truncated to 600 chars for " + _pendingName + \
            " - it is the only unbounded field in the authoring context, and an over-long " + \
            "context makes EVERY variable undefined rather than just this one.")
    EndIf
    ; ── BUILD THE BOOLEAN LITERAL EXPLICITLY. Never inline it. ──────────────
    ; The context dump caught this red-handed on 2026-08-06:
    ;
    ;     {"npc_name":"Sybille Stentor",...,"npc_married":False,...}
    ;
    ; Capital F. JSON has no such token, so the WHOLE object failed to parse and
    ; every variable - npc_name, npc_formid, cat_seed, circle, npc_bio - came
    ; through undefined. The model received a prompt full of literal
    ; "{{ npc_name }}" and replied "Please provide the details".
    ;
    ; That is Papyrus's implicit Bool->String conversion, which yields
    ; "True"/"False", not JsonBool's lowercase output - even though the source
    ; called JsonBool and the compiled artifact contains only lowercase
    ; literals. I could not reconcile that by inspection, so this stops relying
    ; on the conversion behaving: the string is built by an If, and what goes
    ; into ctx is unambiguously a String.
    ;
    ; THE REAL LESSON IS THE DUMP. Three fixes were shipped for this from
    ; hypotheses - the template, ctx length, JsonEscape - and each cost a
    ; restart. Writing the actual string to a file answered it in one attempt.
    ; When a payload crosses a boundary, log the payload.
    ; ── REVERTED TO THE LAST SHAPE KNOWN TO WORK, 2026-08-06 ────────────────
    ; The four-field shape below is what was in ctx when authoring last
    ; succeeded (Elisif, gd=128.684708, "6 likes (4 new), 4 dislikes (4 new)"),
    ; established as a baseline after a wholesale revert and then PROVEN in
    ; play on 2026-08-07 across Sybille, Bryling and Elisif.
    ;
    ; cat_seed is the FIRST field re-added on the way back up, because Elisif
    ; came back that same session with a verbatim catalogue transcription -
    ; positions 3..N copied straight down the list. Still stripped and awaiting
    ; their own turn: npc_married, player_name, player_sex, the SeverActions
    ; slot block and ADDRESS. One at a time, with a test between each.
    ;
    ; WHY A WHOLESALE REVERT RATHER THAN MORE BISECTING. Four hypothesis-driven
    ; fixes were shipped for this failure - the render mode, ctx length, the
    ; JsonEscape hardening, the False literal - and every one was wrong; one of
    ; them froze the game with an infinite loop. Prompt-side bisecting then
    ; eliminated the CAT array, the SeverActions slot calls and the married
    ; block without finding it either.
    ;
    ; At that point the base itself is no longer trustworthy, and stacking a
    ; sixth guess on top of it is how this went from a one-line feature to two
    ; hours. Go back to a state that demonstrably worked, PROVE it works, then
    ; re-add ONE field at a time with a test between each.
    ;
    ; npc_name is deliberately NOT JsonEscape'd here, matching the working
    ; version exactly. That is a real latent bug for a name containing a quote,
    ; and it gets fixed on the way back up - not now, while establishing a
    ; baseline.
    ; AN INT, NOT A JSON BOOLEAN, AND NOT A STRING LITERAL EITHER.
    ;
    ; JSON has no True/False, so a Papyrus Bool rendered into the context makes
    ; the WHOLE object unparseable and every variable in it - npc_name, npc_bio,
    ; cat_seed, all of them - comes back undefined. Not just this field.
    ;
    ; The obvious fix, assigning the lowercase string "true", DOES NOT WORK and
    ; wasted two attempts before the artifact was checked. Papyrus interns
    ; strings CASE-INSENSITIVELY, so a literal "true" collapses into the
    ; capitalised True already present in the script: source says "true",
    ; SNRom_Bridge.pex's string table says True x6 / False x6, and the context
    ; ships invalid. Same compiler case-fold bug that hid the plugin config.
    ;
    ; An Int cannot be case-folded. The prompt tests `npc_married == 1`.
    ; Verify this one in the .pex, never in the .psc.
    Int marriedFlag = 0
    If IsMarriedToPlayer(akActor)
        marriedFlag = 1
    EndIf

    ; MarasContext, not just marriedFlag. Authoring reads the same six bio_*
    ; modes the seed read does, and SkyrimNet's Dynamic Bio writes into them -
    ; it called Olfina Gray-Mane and Fastred the fiancee of the player while
    ; MARAS recorded ZERO engagements on the save. Without npc_engaged and
    ; npc_candidate the prompt cannot contradict that, so it was believing a
    ; peer system about a fact that system does not own. One extra call on a
    ; path that runs once per character, not per tick.
    ; THE CATALOGUE GOES IN LAST (2.6, SAVE_STRING_MAX). With the default
    ; library the context runs past 4,096 characters, so it must exist for as
    ; short a time as possible: every other part, each a call that can yield,
    ; is built first, and the context is cleared as soon as it is sent. The
    ; fields keep their order.
    String head = "{\"npc_name\":\"" + _pendingName + "\"" + \
        ",\"npc_formid\":" + akActor.GetFormID() + \
\
        ",\"npc_married\":" + marriedFlag + MarasContext(akActor) + \
        ",\"natural_excl\":" + NaturalPlace(akActor) + \
        ",\"circle\":\"" + circleText + "\""
    String tail = ",\"npc_bio\":\"" + b.GetRace().GetName() + ", " + \
        SNRom_Decorators.SexWord(b.GetSex()) + ", level " + akActor.GetLevel() + \
        ". Known to the Dragonborn.\"" + LanguageContext() + "}"
    String ctx = head + ",\"other_blocks\":\"" + OtherBlocksCatalogue(akActor) + "\"" + tail

    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_author_disposition", VariantName(), ctx, \
        Self, "SNRom_Bridge", "OnDispositionAuthored")   ; this script IS the quest
    ctx = ""
    Diag(LOG_INFO(), "Disposition authoring requested for " + _pendingName + " variant='" + VariantName() + "' (rc=" + rc + ")")
    If rc != 1
        _otherCount = 0                         ; no answer is coming to read it against
        Diag(LOG_ERROR(), "SendCustomPromptToLLM failed (rc=" + rc + ") - falling back to archetype")
        ApplyArchetype(_pendingActor)
        _pendingActor = None
    EndIf
EndFunction

Int Function NaturalPlace(Actor akActor)
    { Where this person falls on EXCLUSIVITY when nothing says, 0 untroubled to
      4 cannot share: SNRom_Native.NaturalLeaning. A number in the context and
      not the word, which the compiler could fold into another's case. }
    If _dashNatives < 50
        Return 2
    EndIf
    Return SNRom_Native.NaturalLeaning(akActor)
EndFunction

Event OnUpdate()
    ApiFlush()
    PumpAuthoringQueue()
    OpenPendingBox()
    CollectAskAnswer()
EndEvent

; ===========================================================================
; The consent loop - raising the question and collecting the answer
;
; CheckRomanceQuestion sets SNRom_AskPending when someone reaches Lover while
; sparked, orientation-permitted and never answered. That flag is a debt: the
; player owes this person an answer and does not yet know it. Everything below
; is about collecting that answer without nagging and without ever deciding on
; the player's behalf.
;
; TWO CLOCKS, ON PURPOSE.
;   - ASKING runs on the GAME-TIME sweep, because the retry interval is in game
;     hours and should pass while traveling or sleeping, not while the player
;     stands still.
;   - COLLECTING runs on the REAL-TIME OnUpdate, because a message box is a UI
;     element and the player answers it in seconds.
; ===========================================================================

Actor _boxActor
Int   _boxId
Float _boxOpenedAt

; SHE SPEAKS FIRST, THEN THE BOX APPEARS.
;
; A message box that materialises with no warning reads as the game asking on
; her behalf, which is exactly the register this loop must avoid. So OpenAsk no
; longer opens anything: it fires a mod event, a trigger voices her raising it
; in her own words, and the box follows a few seconds later carrying only the
; player's half of the exchange.
;
; The delay is REAL time, not game time. It is covering an LLM round trip and a
; line of narration appearing on screen, both of which happen in seconds and
; neither of which should pass while the player sleeps.
;
; Nothing waits on the LLM. If the trigger is disabled, the model is slow, or
; the narration never lands, the box still opens on schedule - the voice is an
; enrichment, never a dependency. That is why this is a plain timer and not a
; callback.
Actor _boxPending
Float _boxVoicedAt

Float Function VoiceLeadSeconds() Global
    { How long her line gets to land before the box interrupts it.

      DO NOT RENAME THIS TO MATCH ITS CONFIG PATH, and do not spell that path
      anywhere in this comment either. Papyrus interns strings
      case-insensitively AND docstrings are embedded in the .pex, so a function
      name - or a stray mention in documentation - that differs from the config
      literal only by case collides with it in the string table. The identifier
      wins, the literal is stored folded to it, and GetConfigFloat is handed a
      path that does not exist: it returns the default forever and the manifest
      setting silently does nothing.

      Caught here only by grepping the .pex. The source looks perfect and the
      compiler says OK. This is the same failure that made the whole plugin
      config inert once already. }
    Return SkyrimNetApi.GetConfigFloat(CFG(), "askVoiceSeconds", 6.0)
EndFunction

Float Function AskRetryHours(Int aiAttempts) Global
    { Backoff, so an unanswered question does not become nagging.

      First attempt is immediate - CheckRomanceQuestion stamps LastAskAttempt
      to 0.0 precisely so the debt is raised at the first good moment rather
      than after serving an interval nobody has earned.

      After that it widens: a player who deferred once was busy, a player who
      has deferred three times is telling you something. }
    If aiAttempts <= 0
        Return 0.0
    ElseIf aiAttempts == 1
        Return 2.0
    ElseIf aiAttempts == 2
        Return 6.0
    EndIf
    Return 24.0
EndFunction

Function PumpAskQueue()
    { Raise the outstanding question with ONE person, if conditions allow.

      Conditions are all cheap and local - no LLM call, no allocation - because
      this runs on every sweep whether or not anyone is owed an answer.

      ONE BOX AT A TIME, globally. Two questions on screen at once would be
      unanswerable in any sensible order.

      TWO FLAGS GUARD THAT, NOT ONE. _boxId covers a box already on screen;
      _boxPending covers the window between her being asked to speak and the
      box appearing. Checking only _boxId would let a second follower start
      raising the same question during that gap, and both boxes would then
      queue up behind each other. }
    If !_ready || _boxId != 0 || _boxPending != None
        Return
    EndIf
    Actor player = Game.GetPlayer()
    If player == None || player.IsInCombat()
        Return
    EndIf
    Float now = Utility.GetCurrentGameTime()
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < n && _boxId == 0 && _boxPending == None
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && StorageUtil.GetIntValue(a, "SNRom_AskPending", 0) == 1 && !a.IsDead()
            Int attempts = StorageUtil.GetIntValue(a, "SNRom_AskAttempts", 0)
            Float last = StorageUtil.GetFloatValue(a, "SNRom_LastAskAttempt", 0.0)
            ; Game time is DAYS. Multiply to compare against an hours interval.
            Float waitedH = (now - last) * 24.0
            ; She has to be present. Asking on behalf of someone standing in
            ; another hold reads as the game talking, not as her asking.
            If waitedH >= AskRetryHours(attempts) && a.Is3DLoaded() && a.GetDistance(player) < 600.0
                ; NOT ACROSS A STORY OF THEIRS (2.8, wpm151). Sebione's box came
                ; up as she arrived to begin one, and again a minute before she
                ; asked the same thing herself in it. No attempt is used up: the
                ; question is raised once the story is over.
                If _dashNatives < 51 || !SNRom_Native.QuestionWaits(a)
                    OpenAsk(a)
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
EndFunction

Function OpenAsk(Actor akActor)
    { Have her raise it in her own words. The box follows on a timer.

      This function no longer puts anything on screen. It fires
      SNRom_QuestionRaised, the trigger of the same name voices her asking, and
      OpenPendingBox opens the box once that line has had its moment.

      WHY A MOD EVENT AND NOT THE BOX ITSELF. SkyrimNet does capture message
      boxes into prompt context - iActions' fast-travel box is in
      openrouter_input.log with its full button list and has_callback true - but
      capture is not the same as a trigger-matchable event, and there is no
      message-box event type in WORKFLOW_TRIGGERS.md. A mod event is documented,
      fires exactly when we choose, and carries her identity.

      HER NAME TRAVELS IN str_arg. Sent from the actor, sender_form_id resolves
      to her too, but the existing tier trigger already documents that
      sender_form_id is an ActorBase and awkward to resolve back to a reference.
      str_arg sidesteps that entirely and renders the same either way. }
    String who = akActor.GetDisplayName()

    Int attempts = StorageUtil.GetIntValue(akActor, "SNRom_AskAttempts", 0) + 1
    ; Stamped BEFORE anything can fail. A question that never reaches the screen
    ; must still consume its retry slot, or a missing DLL turns into an attempt
    ; every single sweep forever.
    StorageUtil.SetFloatValue(akActor, "SNRom_LastAskAttempt", Utility.GetCurrentGameTime())
    StorageUtil.SetIntValue(akActor, "SNRom_AskAttempts", attempts)

    akActor.SendModEvent("SNRom_QuestionRaised", who, 0.0)

    _boxPending = akActor
    _boxVoicedAt = Utility.GetCurrentRealTime()
    RegisterForSingleUpdate(1.0)
    Diag(LOG_INFO(), who + " is raising the question in their own words (attempt " + attempts + \
        "); the box follows in " + VoiceLeadSeconds() + "s, next retry in " + \
        AskRetryHours(attempts) + "h if unanswered")
EndFunction

Function OpenPendingBox()
    { Puts the question on screen once her line has had its moment.

      DIEGETIC BODY TEXT. SkyrimNet reads message boxes back to every NPC in
      scene, so this reads as something that happened between two people, never
      as UI addressed to a player. Nothing here names a tier, a point or a
      stance.

      SHE HAS TO STILL BE THERE. The gap is only seconds, but a follower can
      die, be dismissed or walk out of range inside it, and a box asking where
      you stand with someone who just left the room is worse than no box. The
      pending slot clears and the retry timer takes it from the top. }
    If _boxPending == None || _boxId != 0
        Return
    EndIf
    If (Utility.GetCurrentRealTime() - _boxVoicedAt) < VoiceLeadSeconds()
        RegisterForSingleUpdate(1.0)
        Return
    EndIf

    Actor akActor = _boxPending
    String who = akActor.GetDisplayName()
    Actor player = Game.GetPlayer()
    If akActor.IsDead() || !akActor.Is3DLoaded() || player == None || \
       akActor.GetDistance(player) >= 600.0
        _boxPending = None
        Diag(LOG_INFO(), "Dropped the question for " + who + \
            " - they are no longer present. It stays owed and will be raised again.")
        Return
    EndIf

    ; ONE PARAGRAPH, NO FORCED BREAKS. The two newlines here used to split this
    ; into two blocks, and Skyrim's message box wrapped each of them on its own
    ; while most of the box width sat unused - it read as cramped text in a wide
    ; frame. The engine wraps well enough on its own; let it.
    String body = Tr("ask.body", "{0} has asked where the two of you stand. Whatever you answer, you will have answered it plainly.", who)

    ; Unanswered, the timer says nothing for now: the question stays owed.
    Int id = SNRom_Choice.Open(body, \
        Tr("ask.accept", "Tell them you feel the same"), \
        Tr("ask.decline", "Tell them you do not feel that way"), \
        Tr("ask.defer", "Say nothing of it for now"), SNRom_Choice.ANSWER_DEFER(), 30.0)
    If id == 0
        _boxPending = None
        Diag(LOG_WARN(), "Could not open the question for " + who + \
            " - no Meridian UI, Magelight UI or Prisma UI is installed to ask it in. Retrying on a later sweep.")
        Return
    EndIf
    _boxPending = None
    _boxActor = akActor
    _boxId = id
    _boxOpenedAt = Utility.GetCurrentRealTime()
    RegisterForSingleUpdate(2.0)
    Diag(LOG_INFO(), "Question on screen for " + who)
EndFunction

Function CollectAskAnswer()
    { Poll the open box and apply whatever the player chose.

      TIMEOUT, because the poll re-registers itself. A player who walks away
      from the box would otherwise leave this ticking for the rest of the
      session. Discarding leaves SNRom_AskPending SET, so the backoff simply
      raises it again later - which is the correct reading of "did not
      answer". }
    If _boxId == 0
        Return
    EndIf
    If !SNRom_Choice.IsAnswered(_boxId)
        If (Utility.GetCurrentRealTime() - _boxOpenedAt) > 180.0
            SNRom_Choice.Discard(_boxId)
            Diag(LOG_INFO(), "Question for " + _boxActor.GetDisplayName() + \
                " went unanswered and was withdrawn - it stays owed and will be raised again.")
            _boxId = 0
            _boxActor = None
            Return
        EndIf
        RegisterForSingleUpdate(2.0)
        Return
    EndIf

    Int answer = SNRom_Choice.Take(_boxId)
    Actor who = _boxActor
    _boxId = 0
    _boxActor = None
    If who == None
        Return
    EndIf

    If answer == SNRom_Choice.ANSWER_ACCEPT()
        ; Clears SNRom_AskPending via SetStance, and the attempt counter with
        ; it - so a later ReopenRomance starts the backoff fresh rather than
        ; inheriting a stale count that would delay the first new ask by a day.
        StorageUtil.UnsetIntValue(who, "SNRom_AskAttempts")
        AcceptRomance(who)
    ElseIf answer == SNRom_Choice.ANSWER_DECLINE()
        StorageUtil.UnsetIntValue(who, "SNRom_AskAttempts")
        DeclineRomance(who)
    ElseIf answer == SNRom_Choice.ANSWER_DEFER()
        ; DISCARD THE WITHHELD AWARD. The author's rule: on "unsure" the points
        ; that would have been awarded are dropped and the follower stays exactly
        ; where they are until the next opportunity. Only acceptance grants them.
        ; Without this the held amount accumulates across deferrals and a late yes
        ; pays out for every conversation the player declined to answer about.
        StorageUtil.UnsetIntValue(who, "SNRom_BankedPoints")
        ApiTouch(who)
        Diag(LOG_INFO(), "Question deferred for " + who.GetDisplayName() + \
            " - still owed, raised again after backoff.")
    Else
        Diag(LOG_WARN(), "No usable answer for " + who.GetDisplayName() + " - still owed.")
    EndIf
EndFunction

; ===========================================================================
; Attraction feed
;
; SNRom_AttractionRatio was the last gate in this mod that something READ and
; nothing WROTE - PhysicalOk consulted it, so the CASUAL bypass could never
; fire and casual intimacy still effectively required tier 2. Several NPCs are
; authored CASUAL, so an inert key was silently overriding the character the
; LLM wrote for them.
;
; SOURCE IS OSTIM COMMUNITY RESOURCE, NOT A FORMULA OF OURS. OCR already models
; this per-NPC - the answer varies with the NPC's race preference, their social
; class, their sex, and a per-NPC "enthusiast" trait - which is exactly the
; per-character variation this project wants, and a second competing notion of
; attractiveness in the same load order is worse than having no second opinion.
;
; SOFT DEPENDENCY, and the degraded path is the SAFE one: with OCR absent
; GetFormFromFile returns None, the ratio stays 0.0, and PhysicalOk falls back
; to gating on tier alone. The bypass simply never fires, which is what it did
; for this mod's whole history.
; ===========================================================================

; OCR's plugin is a plain ESP (TES4 flags 0x0 - NOT ESL), so these are ordinary
; plugin-local FormIDs read out of the record headers in
; OStimCommunityResource.esp. Verify with the EDID scan in the session notes if
; OCR ever renumbers; a wrong ID here returns None and looks exactly like "OCR
; is not installed", which is the one confusion worth logging apart.
Int Function OCR_ATTRACTION_QUEST() Global
    Return 0x0001710B                           ; OCR_AttractionUtilQST
EndFunction
Int Function OCR_ATTRACTIVENESS_BASE() Global
    Return 0x000170FB                           ; OCR_AttractivenessBase (GLOB)
EndFunction
String Function OCR_PLUGIN() Global
    Return "OStimCommunityResource.esp"
EndFunction

; Set once an unavailability reason has been logged, cleared the moment the
; source resolves again. Purely a log latch - it never suppresses a RETRY.
;
; It exists because the unavailable paths cannot stamp SNRom_LastAttrCheck:
; stamping would mean "checked", and an actor who was skipped because the
; player had not yet answered OCR's questionnaire must be picked up promptly
; once they do, not a game day later. Unstamped, though, the same most-overdue
; actor is re-picked on EVERY tick - so without this latch a missing optional
; dependency would print the same line every two game hours for the rest of the
; playthrough and bury everything worth reading.
;
; A plain script variable is right here rather than StorageUtil: it resets each
; session, which is exactly the cadence a "here is why this feature is idle"
; message wants.
Bool _attrQuiet

OCR_AttractionUtil Function OcrUtil()
    { Resolve OCR's attraction calculator, or None with the reason logged once.

      NEVER NAME THIS AttractionSource (wpm96-102 did): the compiler interns
      strings case-insensitively, identifiers first, so the setting key
      "attractionSource" was asked for as "AttractionSource", SkyrimNet's
      case-sensitive lookup missed, and the setting always read its default.

      Order matters. The plugin check comes first because "OCR is not installed"
      is the overwhelmingly common answer and must stay cheap and quiet; the
      questionnaire check comes before the cast because it is the one condition
      where CALLING the calculator would do something the player did not ask
      for. See RefreshAttraction's docstring. }
    Form qf = Game.GetFormFromFile(OCR_ATTRACTION_QUEST(), OCR_PLUGIN())
    If qf == None
        ; DEBUG, not WARN. OCR is optional and most load orders will not have
        ; it; a warning about a dependency the player never chose to install is
        ; noise that trains people to ignore the log.
        If !_attrQuiet
            Diag(LOG_DEBUG(), "Attraction: OStim Community Resource not present - ratio stays 0.0 and the physical gate runs on tier alone")
            _attrQuiet = True
        EndIf
        Return None
    EndIf

    GlobalVariable gv = Game.GetFormFromFile(OCR_ATTRACTIVENESS_BASE(), OCR_PLUGIN()) as GlobalVariable
    If gv == None
        If !_attrQuiet
            Diag(LOG_WARN(), "Attraction: OCR is loaded but OCR_AttractivenessBase did not resolve - its FormIDs may have moved in an OCR update")
            _attrQuiet = True
        EndIf
        Return None
    EndIf
    If gv.GetValue() == 0.0
        ; NEVER let this become "call it anyway and let OCR ask". See below.
        If !_attrQuiet
            Diag(LOG_INFO(), "Attraction: OCR's attractiveness questionnaire is unanswered, so there is no baseline to read. " + \
                "Answer it through OStim and this starts working on its own - we will not raise that prompt from a background sweep.")
            _attrQuiet = True
        EndIf
        Return None
    EndIf

    OCR_AttractionUtil util = qf as OCR_AttractionUtil
    If util == None
        If !_attrQuiet
            Diag(LOG_WARN(), "Attraction: resolved OCR_AttractionUtilQST but its script did not cast - OCR install may be partial")
            _attrQuiet = True
        EndIf
        Return None
    EndIf
    _attrQuiet = False                          ; a later failure is news again
    Return util
EndFunction

Function RefreshAttraction(Actor akActor)
    { Recompute and store one NPC's attraction ratio. ONE argument, so it is
      dispatchable from the web API for probing; it deliberately re-resolves
      the source and clears the log latch so a manual probe always says why it
      did nothing.

      THIS CALL IS NEITHER FREE NOR PURE, and both facts shape everything else
      in this section.

      Not free: CalculateNPCAttraction runs roughly forty GetActorValue calls,
      ten quest-completion checks and up to thirty GetFactionRank calls, and
      prints ten lines to the console, every time. That is why only ONE actor
      is refreshed per tick and why the interval is a game DAY rather than
      hours - its inputs are player skills, fame and main-quest progress, none
      of which move fast enough to care.

      Not pure: it ADDS THE NPC TO FACTIONS. An OCR social class if they have
      none, and a RANDOMLY CHOSEN "enthusiast" trait if they have none. Both
      are OCR's own bookkeeping and OCR would write exactly the same thing the
      first time it evaluated the NPC itself - we only make it happen sooner -
      but a mod that quietly mutates another mod's data should say so in its
      log and should be switchable off. Hence attractionEnabled.

      THE ONE SIDE EFFECT WE MUST NOT CAUSE: if the player has never answered
      OCR's attractiveness questionnaire, CalculateNPCAttraction SHOWS IT -
      three modal message boxes, raised from a background game-time timer, at
      whatever moment our tick happened to land. Read OCR_AttractivenessBase
      first and refuse to proceed while it is 0. The player answers that
      through OStim, on their own terms; we consume the answer and never
      provoke the question.

      Deliberately calls CalculateNPCAttraction rather than GetAttraction. The
      latter is the same computation plus a write to OCR's OCR_CurrentAttraction
      global, which belongs to whatever scene OStim is running. Reading another
      mod's number is fair; overwriting it from a background sweep is not. }
    If akActor == None || !_ready
        Return
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "attractionEnabled", True) == False
        Return
    EndIf
    _attrQuiet = False                          ; a probe always states its reason
    OCR_AttractionUtil util = OcrUtil()
    If util == None
        Return
    EndIf
    ApplyAttraction(util, akActor)
EndFunction

Function ApplyAttraction(OCR_AttractionUtil akSource, Actor akActor)
    { The reading itself, split out so the scheduled path can resolve the
      source ONCE per tick instead of once per actor. }
    Float ocr = akSource.CalculateNPCAttraction(akActor)
    ; OCR's own number is kept apart from the ratio the gate reads (2.6): with
    ; Body Language as well, the ratio is OCR's times a looks factor.
    StorageUtil.SetFloatValue(akActor, "SNRom_OcrRatio", ocr)
    Float ratio = CombinedAttraction(akActor)
    StorageUtil.SetFloatValue(akActor, "SNRom_AttractionRatio", ratio)
    ApiTouch(akActor)
    StorageUtil.SetFloatValue(akActor, "SNRom_LastAttrCheck", Utility.GetCurrentGameTime())
    ; Log the THRESHOLD alongside the ratio. On its own "1.83" is unreadable -
    ; the only question anyone asks of this line is whether it cleared the bar,
    ; and the bar is a config value that may not be 1.5 any more.
    Float bar = SkyrimNetApi.GetConfigFloat(CFG(), "attractionBypassRatio", 1.5)
    Diag(LOG_INFO(), "Attraction: " + akActor.GetDisplayName() + " OCR=" + ocr + " looks=" + \
        LooksWordName(StorageUtil.GetIntValue(akActor, "SNRom_LooksWord", 0)) + " ratio=" + ratio + \
        " bar=" + bar + " (" + AttrVerdict(ratio >= bar) + ").")
EndFunction

; ---------------------------------------------------------------------------
; Attraction source (2.6; the author, 2026-11-10): OStim Community Resource,
; Body Language, or both.
;
; BODY LANGUAGE GIVES WORDS, NOT A NUMBER. It measures a body from its mesh
; and morphs and describes it (ttlb_get_full_body_description). The looks
; judge (snrom_looks_assess) reads its description of the PLAYER against one
; person's own tastes and answers with one of five words, stored as
; SNRom_LooksWord 1..5 (0 never judged).
;
; The two sources measure different things. OCR's number is standing - skills,
; fame, quests, class - and rises over a playthrough; looks do not. So:
;   OStim only          the ratio is OCR's, as before 2.6
;   Body Language only  the ratio is the looks word on the same scale, 0.3 to
;                       2.0, so the bypass bar means what it says
;   Both (default)      OCR's ratio times a looks factor, 0.6 to 1.4, so the
;                       advice on where to set the bar still holds
; Both falls back to whichever one has a reading.
; ---------------------------------------------------------------------------
String Function AttractionSourceSetting() Global
    Return SkyrimNetApi.GetConfigString(CFG(), "attractionSource", "Both")
EndFunction

Bool Function AttractionUsesOcr() Global
    Return AttractionSourceSetting() != "Body Language"
EndFunction

Bool Function AttractionUsesLooks() Global
    Return AttractionSourceSetting() != "OStim Community Resource"
EndFunction

String Function LooksWordName(Int aiWord) Global
    If aiWord == 1
        Return "REPELLED"
    ElseIf aiWord == 2
        Return "INDIFFERENT"
    ElseIf aiWord == 3
        Return "PLEASED"
    ElseIf aiWord == 4
        Return "DRAWN"
    ElseIf aiWord == 5
        Return "CAPTIVATED"
    EndIf
    Return "unjudged"
EndFunction

Int Function LooksWordOf(String asWord) Global
    Int i = 1
    While i <= 5
        If asWord == LooksWordName(i)
            Return i
        EndIf
        i += 1
    EndWhile
    Return 0
EndFunction

Float Function LooksAlone(Int aiWord) Global
    { Body Language alone: the looks word on the ratio's own scale. DRAWN
      clears the default bar of 1.5; PLEASED is exactly what is expected. }
    If aiWord == 1
        Return 0.3
    ElseIf aiWord == 2
        Return 0.7
    ElseIf aiWord == 3
        Return 1.0
    ElseIf aiWord == 4
        Return 1.5
    ElseIf aiWord == 5
        Return 2.0
    EndIf
    Return 0.0
EndFunction

Float Function LooksFactor(Int aiWord) Global
    { Both: what looks do to OCR's ratio. }
    If aiWord == 1
        Return 0.6
    ElseIf aiWord == 2
        Return 0.85
    ElseIf aiWord == 4
        Return 1.2
    ElseIf aiWord == 5
        Return 1.4
    EndIf
    Return 1.0
EndFunction

Float Function CombinedAttraction(Actor akActor) Global
    { The ratio the intimacy gate reads, from what is stored and the setting.
      0.0 means no reading, which the gate treats as no bypass.

      BEFORE 2.6 ONLY THE RATIO WAS STORED, and it was OCR's. Someone read
      then and never since has no SNRom_OcrRatio; their old ratio stands until
      either source reads them again. }
    Int word = StorageUtil.GetIntValue(akActor, "SNRom_LooksWord", 0)
    If !StorageUtil.HasFloatValue(akActor, "SNRom_OcrRatio")
        If word == 0
            Return StorageUtil.GetFloatValue(akActor, "SNRom_AttractionRatio", 0.0)
        EndIf
    EndIf
    Float ocr = StorageUtil.GetFloatValue(akActor, "SNRom_OcrRatio", 0.0)
    Bool useOcr = AttractionUsesOcr() && ocr > 0.0
    Bool useLooks = AttractionUsesLooks() && word > 0
    If useOcr && useLooks
        Return ocr * LooksFactor(word)
    ElseIf useOcr
        Return ocr
    ElseIf useLooks
        Return LooksAlone(word)
    EndIf
    Return 0.0
EndFunction

Function RecombineAttraction()
    { The setting changed: every reading on the roster again, from what is
      stored. StorageUtil reads and one push each, no reading taken. }
    String src = AttractionSourceSetting()
    If StorageUtil.GetStringValue(None, "SNRom_AttrSourceLast", "") == src
        Return
    EndIf
    StorageUtil.SetStringValue(None, "SNRom_AttrSourceLast", src)
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    Int changed = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && (StorageUtil.HasFloatValue(a, "SNRom_OcrRatio") || StorageUtil.GetIntValue(a, "SNRom_LooksWord", 0) > 0)
            Float was = StorageUtil.GetFloatValue(a, "SNRom_AttractionRatio", 0.0)
            Float now = CombinedAttraction(a)
            If now != was
                StorageUtil.SetFloatValue(a, "SNRom_AttractionRatio", now)
                ApiTouch(a)
                changed += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Attraction: source is " + src + "; " + changed + " reading(s) recombined.")
EndFunction

; The looks judge's own pending slot, as the spark judge has one.
Actor  _looksActor
String _looksName
Float  _looksPendingAt
Int    _looksSig
Bool   _looksQuiet

Function RefreshNextLooks()
    { ONE person per tick asked how they see the player's body, most overdue
      first: anyone never judged, then anyone judged while the player looked
      different (PlayerBodySignature: race, sex, weight, height), then anyone
      judged more than a week of game time ago. A failed or garbled answer is
      tried again after six game hours, never every tick. }
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) < 40 || !SNRom_Native.BodyLanguageLoaded()
        If !_looksQuiet
            Diag(LOG_DEBUG(), "Attraction: Body Language is not loaded, so looks are not judged" + \
                " and the attraction source falls back to OStim Community Resource.")
            _looksQuiet = True
        EndIf
        Return
    EndIf
    _looksQuiet = False
    If _looksActor != None
        If SlotStale(_looksPendingAt)
            Diag(LOG_WARN(), "Looks slot held by " + _looksName + " with no callback for " + \
                PendingTimeoutSeconds() + "s - releasing. SkyrimNet.log says whether the prompt failed to " + \
                "render (it names snrom_looks_assess) or the call timed out.")
            _looksActor = None
        Else
            Return
        EndIf
    EndIf
    Int sig = SNRom_Native.PlayerBodySignature()
    Float now = Utility.GetCurrentGameTime()
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    Actor pick = None
    Float best = -1.0
    While i < n
        Actor a = _observers[i]
        ; Never a child (wpm102 in play: the judge was asked how the player's
        ; young daughter and son see their father's body). Children reach the
        ; roster through family and Kinship, so the observers include them.
        If a != None && !a.IsChild() && (now - StorageUtil.GetFloatValue(a, "SNRom_LastLooksTry", 0.0)) >= 0.25
            Float score = -1.0
            Float age = now - StorageUtil.GetFloatValue(a, "SNRom_LastLooksCheck", 0.0)
            If StorageUtil.GetIntValue(a, "SNRom_LooksWord", 0) == 0
                score = 1000.0 + age
            ElseIf StorageUtil.GetIntValue(a, "SNRom_LooksSig", 0) != sig
                score = 500.0 + age
            ElseIf age >= 7.0
                score = age
            EndIf
            If score > best
                best = score
                pick = a
            EndIf
        EndIf
        i += 1
    EndWhile
    If pick == None || best < 0.0
        Return
    EndIf
    _looksActor = pick
    _looksName = pick.GetDisplayName()
    _looksPendingAt = Utility.GetCurrentRealTime()
    _looksSig = sig
    StorageUtil.SetFloatValue(pick, "SNRom_LastLooksTry", now)
    String ctx = "{\"npc_name\":\"" + _looksName + "\",\"npc_formid\":" + pick.GetFormID() + "}"
    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_looks_assess", VariantName(), ctx, \
        Self, "SNRom_Bridge", "OnLooksAssessed")
    Diag(LOG_INFO(), "Attraction: looks judgment sent for " + _looksName + " (rc=" + rc + ")")
    If rc != 1
        _looksActor = None
    EndIf
EndFunction

Event OnLooksAssessed(String asResponse, Int aiSuccess)
    Actor who = _looksActor
    String asked = _looksName
    _looksActor = None
    If who == None || aiSuccess != 1
        Return                                  ; asked again after six game hours
    EndIf
    String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
    If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
        Diag(LOG_ERROR(), "Looks echo mismatch: asked about '" + asked + "', answered as '" + echoed + "'. Discarded.")
        Return
    EndIf
    String said = SNRom_Decorators.Upper(SNRom_Decorators.FieldValue(asResponse, "LOOKS:"))
    Int word = LooksWordOf(said)
    If word == 0
        Diag(LOG_WARN(), "Looks judgment for " + asked + " gave no answer the game reads ('" + said + "'). Discarded.")
        Return
    EndIf
    ; Someone read before 2.6 has only the ratio, and it was OCR's: keep it as
    ; OCR's before a looks word joins it.
    If !StorageUtil.HasFloatValue(who, "SNRom_OcrRatio") && StorageUtil.GetIntValue(who, "SNRom_LooksWord", 0) == 0
        Float old = StorageUtil.GetFloatValue(who, "SNRom_AttractionRatio", 0.0)
        If old > 0.0
            StorageUtil.SetFloatValue(who, "SNRom_OcrRatio", old)
        EndIf
    EndIf
    StorageUtil.SetIntValue(who, "SNRom_LooksWord", word)
    StorageUtil.SetIntValue(who, "SNRom_LooksSig", _looksSig)
    StorageUtil.SetFloatValue(who, "SNRom_LastLooksCheck", Utility.GetCurrentGameTime())
    Float ratio = CombinedAttraction(who)
    StorageUtil.SetFloatValue(who, "SNRom_AttractionRatio", ratio)
    ApiTouch(who)
    Float bar = SkyrimNetApi.GetConfigFloat(CFG(), "attractionBypassRatio", 1.5)
    Diag(LOG_INFO(), "Attraction: " + asked + " looks=" + LooksWordName(word) + " (" + \
        SNRom_Decorators.FieldValue(asResponse, "WHY:") + ") OCR=" + \
        StorageUtil.GetFloatValue(who, "SNRom_OcrRatio", 0.0) + " source=" + AttractionSourceSetting() + \
        " ratio=" + ratio + " bar=" + bar + " (" + AttrVerdict(ratio >= bar) + ").")
EndEvent

String Function AttrVerdict(Bool abClears) Global
    { Exists only so the log line above reads as a sentence. Inline string
      literals in a Diag concatenation are fine; a bare "true"/"false" next to
      two floats is not. }
    If abClears
        Return "clears the bypass bar"
    EndIf
    Return "below the bypass bar"
EndFunction

Function RefreshNextAttraction()
    { ONE actor per tick, most overdue wins - the same shape as AssessNextTalk
      and AssessNextSpark, for a harder reason than either.

      Those two are bounded naturally: each holds a pending slot until an LLM
      round trip returns, so at most one is ever in flight. This has no round
      trip and would happily run the whole roster inside a single frame, which
      on a ten-follower party is roughly four hundred GetActorValue calls and a
      hundred faction lookups in one Papyrus slice. That is a visible hitch.

      2.6: the source is a setting (attractionSource). Body Language's looks
      judge runs beside OCR's reading, one person each per tick, and its LLM
      round trip holds a slot of its own. }
    If !_ready
        Return
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "attractionEnabled", True) == False
        Return
    EndIf
    RecombineAttraction()
    If AttractionUsesLooks()
        RefreshNextLooks()
    EndIf
    If !AttractionUsesOcr()
        Return
    EndIf
    Float now = Utility.GetCurrentGameTime()
    Float interval = SkyrimNetApi.GetConfigFloat(CFG(), "attractionRefreshHours", 24.0) / 24.0
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    Actor pick = None
    Float bestWait = -1.0
    While i < n
        Actor a = _observers[i]
        ; IsFollowing, matching every other candidate test in this script. The
        ; ratio only matters while they are with the player, and refreshing it
        ; for someone dismissed to Whiterun spends the budget on a number
        ; nothing will read.
        ; Never a child: attraction means nothing there, and OCR's reading
        ; would give them a social class and an "enthusiast" trait besides.
        If a != None && !a.IsChild()
            Float last = StorageUtil.GetFloatValue(a, "SNRom_LastAttrCheck", 0.0)
            If (now - last) >= interval && (now - last) > bestWait
                bestWait = now - last
                pick     = a
            EndIf
        EndIf
        i += 1
    EndWhile
    If pick == None
        Return                                  ; whole party is current - cost so far is a roster walk
    EndIf
    ; Resolve AFTER choosing, not before. With everyone up to date this function
    ; is then just StorageUtil reads, and the two GetFormFromFile calls are only
    ; paid on a tick that is actually going to do something.
    OCR_AttractionUtil util = OcrUtil()
    If util == None
        Return                                  ; reason already logged, once
    EndIf
    ApplyAttraction(util, pick)
EndFunction

; ===========================================================================
; Tier seeding - reconstructing history that already happened
;
; Without it an NPC the game already records as the player's SPOUSE starts at
; Stranger/0 and has to climb the whole ladder as if they had just met.
;
; THE GOVERNING ASYMMETRY: BOND DEPTH IS REVERSIBLE, THE SPARK IS NOT.
; ModifyPoints accepts negatives, so a points seed that lands wrong is a number
; you can walk back. SNRom_Sparked is once-per-NPC-ever and rewrites how they
; speak to the player for the rest of the game. So the two axes are seeded from
; DIFFERENT evidence and only one of them is seeded at all:
;
;   Bond depth (points)          <- objective history, seeded here
;   Romantic track               <- NOT set here. Seeding only sets
;                                   SNRom_SeedRomantic, which EXEMPTS them from
;                                   the tenure gate so the spark assessor may
;                                   judge them now instead of in two game days.
;                                   The assessor still decides. Its prompt
;                                   already says an established fact in the
;                                   profile settles the question, so a spouse
;                                   crosses on the first look - through the
;                                   normal path, on evidence, rather than by us
;                                   inferring a spark from a faction.
;
; A child appears nowhere in the romantic column, which is why the Sapphire case
; - one night, a child, no commitment - falls out with NO special-case logic:
; real bond depth, no romance, and she can still want the player through the
; separately authored INTIMACY axis.
; ===========================================================================

; Evaluated once per session. MARAS is a soft dependency and its Papyrus
; surface is entirely native, so every call is a no-op-with-an-error-line when
; the DLL is absent - cheap individually, but this runs per follower per seed.

String Function MarasStateLine(Actor akActor) Global
    { What MARAS believes about this person, for the log only.

      Added after an afternoon spent reconstructing one companion's marital
      state from a crash log, an OpenRouter transcript and the MARAS source.
      All of it was one native call away the whole time. Nothing reads this - it
      exists so the next question of this shape is a grep. }
    If !MarasPresent() || akActor == None
        Return ""
    EndIf
    String status = "none"
    If MARAS.IsNPCStatus(akActor, "married")
        status = "married"
    ElseIf MARAS.IsNPCStatus(akActor, "engaged")
        status = "engaged"
    ElseIf MARAS.IsNPCStatus(akActor, "candidate")
        status = "candidate"
    EndIf
    Return " marasStatus=" + status + " playerSpouses=" + MARAS.GetStatusCount("married")
EndFunction

String Function MarasContext(Actor akActor) Global
    { The marriage facts, stated rather than inferred, for the three assessors.

      This is the npc_married lesson generalised. Elisif was authored
      ORIENTATION: WOMEN / BASIS: STATED - the one confidence level allowed to
      refuse - because the static bio says nothing about who she married, so the
      model was asked to infer with no evidence and obliged. Papyrus knew all
      along. The same was true of the talk assessor, which had no marriage
      vocabulary at all and paid a LANDMARK award for a wedding that had not
      happened and, with the polygamy quest incomplete, could not happen.

      INTS, NOT STRINGS, for the booleans. A context boolean fed by a String is
      the case-fold trap in another coat, and check.ps1 fails the build over it.

      npc_married sits OUTSIDE the MARAS guard on purpose: IsMarriedToPlayer
      reads the vanilla PlayerMarriedFaction first, so a vanilla marriage is
      still a fact when MARAS is absent.

      WE DO NOT GATE ON ANY OF THIS. Spouse tier is DEPTH, and a shield-sister
      who will never be a lover has to be able to reach it - gating it on a
      marriage system would collapse the two tracks back into one ladder. These
      are facts for the NPC to judge, which is the whole design. }
    ;
    ; 2.5 (M2): RELATIONSHIPS OWNS MARRIAGE. marriage_known gates the prompts'
    ; marriage lines, which used to need MARAS; our record makes a marriage
    ; known without it. mara_exception is the one rule on more spouses. A
    ; candidate is someone at Spouse not yet engaged or married (M3 narrows it
    ; to who may actually be asked); MARAS's candidate list no longer counts.
    ; Its engagements and marriages still do, until the import (M9) takes them;
    ; after it, MARAS is not asked at all (MarriageStandsAside).
    Int present   = 0
    Int known     = 0
    Int exception = 0
    Int married   = 0
    Int engaged   = 0
    Int candidate = 0
    If IsMarriedToPlayer(akActor)
        married = 1
    EndIf
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) >= 15
        known = 1
        If SNRom_Native.MaraException()
            exception = 1
        EndIf
    EndIf
    If OurMarriage(akActor) == MARRIAGE_ENGAGED()
        engaged = 1
    EndIf
    If MarriageStandsAside()
        present = 1
        known = 1
        If MARAS.IsNPCStatus(akActor, "engaged")
            engaged = 1
        EndIf
    EndIf
    If married == 0 && engaged == 0 && PointsOf(akActor) >= SPOUSE_MIN()
        candidate = 1
    EndIf
    Int spouses = SpouseCount()
    Return ",\"maras_present\":" + present + \
        ",\"marriage_known\":" + known + \
        ",\"mara_exception\":" + exception +            ",\"npc_married\":" + married +            ",\"npc_engaged\":" + engaged +            ",\"npc_candidate\":" + candidate +            ",\"player_spouse_count\":" + spouses
EndFunction

Bool Function MarasPresent() Global
    { GLOBAL and uncached, same reasoning as SeverActionsPresent: a Global has
      no instance state to cache into, and IsPluginInstalled is a cheap native
      lookup. Made Global when IsMarriedToPlayer had to be reachable from
      SNRom_Decorators. The previous version cached into _marasState and logged
      once on absence; the log line is the only thing lost, and it was DEBUG.

      MARAS ITSELF, NOT ITS PLUGIN'S NAME (2026-11-02): after the import
      players remove MARAS and keep an empty TT_MARAS.esp so their saves load
      (extras/MARAS Stub). By name that stub is MARAS, every MARAS native is
      unbound, and a save never imported would stand aside for good. The DLL
      answers whether MARAS.dll is loaded (Marriage::MarasInstalled). }
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) >= 36
        Return SNRom_Native.MarasInstalled()
    EndIf
    Return Game.IsPluginInstalled("TT_MARAS.esp")
EndFunction


Int Function SpouseCount() Global
    { Everyone married to the player, each counted once whichever record holds
      them: ours (married or separated), then MARAS's that ours does not have,
      until the import. Vanilla's faction keeps no list and is not counted
      here: from 2.6 an enrolled vanilla spouse is written into ours by
      Marriage::NoteOutsideMarriages (on load, on a location change, on opening
      the dashboard), and counted from then on. One never enrolled is not. }
    Int n = 0
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) >= 15
        n = SNRom_Native.MarriageWithState(MARRIAGE_MARRIED()).Length + \
            SNRom_Native.MarriageWithState(MARRIAGE_SEPARATED()).Length
    EndIf
    If MarriageStandsAside()
        Actor[] theirs = MARAS.GetNPCsByStatus("married")
        Int i = 0
        While i < theirs.Length
            Int ours = OurMarriage(theirs[i])
            If ours != MARRIAGE_MARRIED() && ours != MARRIAGE_SEPARATED()
                n += 1
            EndIf
            i += 1
        EndWhile
    EndIf
    Return n
EndFunction

Int Function SeedTarget(Actor akActor)
    { The point total this NPC's ALREADY-LIVED history justifies.

      Three signals, deliberately chosen because their ranges are KNOWN. This
      project has been burned repeatedly by calibrating against a scale nobody
      verified, so anything whose range I could not confirm from source is read
      and LOGGED but not allowed to move the number:

        SeverFollower_Rapport   -100..100  documented at
                                SeverActions_FollowerManager.psc:30
        GetRelationshipRank     -4..4      vanilla, 4 = Lover
        MARAS married/engaged   boolean

        MARAS GetPermanentAffection - range is UNDOCUMENTED and configurable at
        runtime via SetAffectionMinMax, so it contributes NOTHING and is only
        logged. Give it a ratio once a real save shows what values it takes.

      Rapport is the primary signal and replaces the LLM read of her diary that
      the original design called for: it is a persisted number expressing how
      she actually feels, earned in real play, for anyone who has ever traveled
      with the player. Deterministic beats judged, when the deterministic thing
      is measuring the right quantity.

      A tier is exactly 500. Confirmed by ColdSun directly on 2026-08-20, after
      two independent observations had already agreed: Romantasy's own UI on
      2026-08-03, and Kayla's seed landing precisely on tier 1. This was carried
      as an inference for weeks and this docstring outlived the evidence that
      settled it. The ratios below are still expressed against 500 and the caller
      still logs the tier that actually landed rather than trusting the
      arithmetic, which is worth keeping regardless. }
    ; THE HIGHEST ESTIMATE WINS - these are not contributions to be summed.
    ;
    ; Each signal is a COMPLETE estimate of one quantity (how deep is this bond)
    ; expressed on its own scale, and they overlap almost entirely: a married
    ; companion has rank 4 AND MARAS married AND high rapport, three readings of
    ; the same fact. Adding them paid for that history three times and pinned
    ; every long-standing follower to the cap regardless of who they were, which
    ; flattens exactly the per-character variation this mod exists to produce.
    Int best = 0

    ; ---- Vanilla relationship rank ----------------------------------------
    ; Not a ratio. Vanilla's rank NAMES are Romantasy's tier names - Acquaintance,
    ; Friend, Confidant, then Ally, then Lover - because both are modeling the
    ; same ladder, so this reads the game's own answer rather than inventing a
    ; conversion. Shifted down one deliberately: a vanilla Lover seeds to
    ; Confidant, not Lover, so the romance still has somewhere to go afterwards.
    ; Tiers are exactly 500 apart, 2500 at Spouse - confirmed by ColdSun on
    ; 2026-08-20, and before that by Romantasy's UI on 2026-08-03 and by Kayla's
    ; seed landing exactly on tier 1.
    ; ---- RANK 3 IS CONTAMINATED, AND EVERYTHING BELOW LOVER WITH IT --------
    ; Measured over 34 live seeds on 2026-08-10: THIRTY-ONE came back rank 3,
    ; including Alva and Jonna, both recruited the day before and neither
    ; previously known to the player. Follower frameworks set the vanilla rank
    ; to Ally on recruitment, so rank 3 does not mean "we are close" - it means
    ; "this person is a follower", which is already the precondition for being
    ; seeded at all. It was worth 1250, i.e. tier 2, which is exactly the gate
    ; a CASUAL disposition (72% of authored NPCs) needs for physical intimacy.
    ; Every new companion therefore arrived with that gate already open, which
    ; is the day-one problem re-entering through the seed rather than through
    ; an award.
    ;
    ; The sub-Lover rungs are scaled down together rather than rank 3 alone -
    ; vanilla rank 3 (Ally) outranks rank 2 (Confidant), so moving one without
    ; the others would invert the ladder and seed a Confidant ABOVE an Ally.
    ;
    ; Rank 4 is left alone. Vanilla only reaches it through marriage or a
    ; specific quest, never through recruitment, so it is the one rung that
    ; still means what it says.
    ; SCALED DOWN A SECOND TIME, 2026-08-24. 750 shut the intimacy gate but
    ; still landed a brand-new companion at tier 1 and halfway through it -
    ; Senna, Orla and Hamal all seeded at exactly 750 two game hours after
    ; being met, having done nothing together but talk. Clearing the whole of
    ; Stranger on the strength of recruitment is the same error the 1250 cut
    ; addressed, one rung down: rank 3 carries no information about closeness,
    ; so it must not buy a tier.
    ;
    ; Ratios between the sub-Lover rungs are preserved exactly (5:4:2:1), so
    ; the ladder still cannot invert.
    ;
    ; This also hands the axis back to rapport, the signal that means
    ; something: at 15 points per rapport it overtakes rank 3 from about 14
    ; rapport rather than 50, so someone who has genuinely travelled with the
    ; player now outranks someone hired this morning by a wide margin.
    Int rank = akActor.GetRelationshipRank(Game.GetPlayer())
    Int byRank = 0
    If rank >= 4                                ; Lover - uncontaminated
        byRank = 1500                           ; -> Confidant
    ElseIf rank == 3                            ; Ally - set by recruitment
        byRank = 200                            ; -> Stranger, and only part way
    ElseIf rank == 2                            ; Confidant
        byRank = 160
    ElseIf rank == 1                            ; Friend
        byRank = 80
    ElseIf rank == 0                            ; Acquaintance
        byRank = 40
    EndIf                                       ; hostile ranks estimate nothing
    If byRank > best
        best = byRank
    EndIf

    ; ---- SeverActions rapport ---------------------------------------------
    ; NATIVE, not StorageUtil. SeverFollower_Rapport is a dead key - see the
    ; long note in IsFollowing. Reading it returned 0.0 for everyone, silently,
    ; and the first live seed (Kayla, rapport=0.000000 rank=4) is what exposed
    ; it. Range is -100..100; only the positive half can estimate depth.
    ;
    ; THE MULTIPLIER HAS TO BE ABLE TO BEAT THE RANK BRANCH, or this signal is
    ; decorative. At 10.0 the ceiling was 100 * 10 = 1000, below the old rank-3
    ; constant of 1250, so across 31 seeded NPCs with rapport ranging from 0 to
    ; 100 the rank branch won every single time and all 31 landed on the same
    ; number. A "primary signal" that cannot change the answer is not one.
    ; At 15.0 the ceiling is 1500 and rapport overtakes rank 3 from about 50,
    ; which is the point of this whole function: someone who has actually
    ; traveled with the player outranks someone hired yesterday.
    If SeverActionsPresent()
        Float rapport = SeverActionsNative.Native_GetRapport(akActor)
        Int byRapport = (rapport * SkyrimNetApi.GetConfigFloat(CFG(), "seedPointsPerRapport", 15.0)) as Int
        If byRapport > best
            best = byRapport
        EndIf
    EndIf

    ; ---- Marriage: THE EXCEPTION TO THE SHIFT-DOWN RULE ---------------------
    ;
    ; Everything above deliberately seeds one tier BELOW what the evidence
    ; names, so a romance still has somewhere to go. Marriage is exempt, by
    ; The author's call on 2026-08-04: they should not have to earn the right to be a
    ; Spouse when they are literally already a spouse. A completed ceremony is
    ; not evidence pointing at a relationship, it IS the relationship, and it is
    ; the one piece of state the game records with no ambiguity at all.
    ;
    ; This was previously 1500, on the reasoning that a MARAS marriage and a
    ; vanilla rank-4 Lover were "the same claim by another route". Watching it
    ; apply to an actual spouse showed that was wrong: a relationship STATE and
    ; a completed CEREMONY are not equivalent evidence.
    ;
    ; Engagement raised 1000 -> 2000 to keep the ladder coherent. An engagement
    ; is an explicit mutual commitment to marry; leaving it at Friend while
    ; marriage sits at Spouse put four tiers between two adjacent states. It
    ; stays inside seedMaxPoints, so it is still capped like everything else.
    If IsMarriedToPlayer(akActor)
        best = 2500                             ; Spouse - see the cap exemption
    ElseIf OurMarriage(akActor) == MARRIAGE_ENGAGED() || \
           (MarriageStandsAside() && MARAS.IsNPCStatus(akActor, "engaged"))
        If 2000 > best
            best = 2000                         ; Lover
        EndIf
    EndIf

    Return best
EndFunction

Int Function CommitmentState(Actor akActor) Global
    { How far this person has formally committed: 0 nothing, 1 candidate,
      2 engaged, 3 married. Ordered on purpose, so a rising number is a real
      step forward and a falling one is a real step back.

      READ, NEVER RECORDED. MARAS already owns this state machine -
      candidate, engaged, married, divorced, jilted - and vanilla owns
      PlayerMarriedFaction. Keeping our own copy would mean two records that
      can disagree, and the one that disagrees is always ours, because a
      marriage or a divorce can happen entirely through their dialogue while
      nothing tells us about it.

      Married is checked FIRST and by IsMarriedToPlayer, which accepts either
      the vanilla faction or MARAS, because a completed marriage outranks any
      earlier rung regardless of which mod recorded it. Without MARAS the
      middle two rungs simply do not exist and this collapses to 0 or 3, which
      is the correct answer for a game that only models the wedding.

      THE DASHBOARD DRAWS A COPY OF THIS: Display::Commitment in
      native/src/Display.cpp, line for line. Change one, change both. }
    If akActor == None
        Return 0
    EndIf
    If IsMarriedToPlayer(akActor)
        Return 3
    EndIf
    If OurMarriage(akActor) == MARRIAGE_ENGAGED()       ; 2.5; Display::Commitment too
        Return 2
    EndIf
    If MarriageStandsAside()
        If MARAS.IsNPCStatus(akActor, "engaged")
            Return 2
        EndIf
        If MARAS.IsNPCStatus(akActor, "candidate")
            Return 1
        EndIf
    EndIf
    Return 0
EndFunction
Bool Function IsMarriedToPlayer(Actor akActor) Global
    { Married, by whichever system the player actually uses. Vanilla and MARAS
      both count and neither is preferred - the question is whether the game
      records a completed marriage, not which mod recorded it. MARAS only
      until its marriages are imported: from then on they are ours.

      GLOBAL so SNRom_Decorators.RomanceOk can reach it. That gate runs on
      authored orientation, and an authored trait must never be able to
      contradict a recorded marriage - see the note there.

      THE DASHBOARD DRAWS A COPY OF THIS: Display::MarriedToPlayer in
      native/src/Display.cpp, line for line. Change one, change both. }
    If akActor == None
        Return False
    EndIf
    Faction married = Game.GetFormFromFile(0x000C6472, "Skyrim.esm") as Faction   ; PlayerMarriedFaction
    If married != None && akActor.IsInFaction(married)
        Return True
    EndIf
    ; OUR OWN RECORD (2.5, marriage phase 1): married, or separated and still
    ; married. Display::MarriedToPlayer has the same line.
    Int ours = OurMarriage(akActor)
    If ours == MARRIAGE_MARRIED() || ours == MARRIAGE_SEPARATED()
        Return True
    EndIf
    If MarriageStandsAside() && MARAS.IsNPCStatus(akActor, "married")
        Return True
    EndIf
    Return False
EndFunction

; ===========================================================================
; THE MARRIAGE RECORD (2.5, marriage phase 1, M1). Relationships keeps its own
; record of who the player is engaged or married to, in the DLL and the co-save
; (native/src/Marriage.h), so a player can drop MARAS. Numbered as
; Marriage::State. COURTING is not stored: it is the spark and a yes.
; ===========================================================================

Int Function MARRIAGE_NONE() Global
    Return 0
EndFunction
Int Function MARRIAGE_ENGAGED() Global
    Return 1
EndFunction
Int Function MARRIAGE_MARRIED() Global
    Return 2
EndFunction
Int Function MARRIAGE_BROKEN_OFF() Global
    Return 3
EndFunction
Int Function MARRIAGE_DIVORCED() Global
    Return 4
EndFunction
Int Function MARRIAGE_WIDOWED() Global
    Return 5
EndFunction
Int Function MARRIAGE_SEPARATED() Global
    Return 6
EndFunction

Int Function OurMarriage(Actor akActor) Global
    { Our record's state for this person; MARRIAGE_NONE without the DLL that
      keeps it. Global, for IsMarriedToPlayer and CommitmentState: the natives
      version is the one ArmDashboard stored. }
    If akActor == None || StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) < 15
        Return 0
    EndIf
    Return SNRom_Native.MarriageState(akActor)
EndFunction

Bool Function ChangeMarriage(Actor akActor, Int aiState, String asWhy, Bool abForce = False, \
                             Actor akOfficiant = None, Bool abEloped = False)
    { THE ONE WAY A MARRIAGE CHANGES. Writes the record (which refuses an
      illegal step unless abForce), then puts the game in step with it: married
      means vanilla's PlayerMarriedFaction and a lover's regard, as a vanilla
      wedding leaves them; divorced or widowed takes the faction away. The
      record's event (OnMarriageChanged) does the rest. }
    If akActor == None || _dashNatives < 15
        Return False
    EndIf
    If !SNRom_Native.SetMarriageState(akActor, aiState, asWhy, abForce, akOfficiant, abEloped)
        Return False
    EndIf
    Faction married = Game.GetFormFromFile(0x000C6472, "Skyrim.esm") as Faction   ; PlayerMarriedFaction
    If aiState == MARRIAGE_MARRIED() && married != None && !akActor.IsInFaction(married)
        akActor.AddToFaction(married)
        If akActor.GetRelationshipRank(Game.GetPlayer()) < 4
            akActor.SetRelationshipRank(Game.GetPlayer(), 4)
        EndIf
    EndIf
    ; Rings at a wedding, never for a record forced (the MARAS import, a
    ; developer repair): an import of fourteen marriages is not fourteen
    ; weddings (wpm51).
    If aiState == MARRIAGE_MARRIED() && !abForce
        RingsBecomeWeddingRings(akActor)
    ElseIf (aiState == MARRIAGE_DIVORCED() || aiState == MARRIAGE_WIDOWED()) && married != None
        akActor.RemoveFromFaction(married)
    EndIf
    Return True
EndFunction

Event OnMarriageChanged(String asEventName, String asState, Float afState, Form akSender)
    { SNRom_MarriageChanged, from the record (Marriage.cpp). What every change
      needs downstream: the read API and both decorators see the new commitment,
      and a new spouse is re-read so the Spouse ceiling applies, as a MARAS
      marriage always was. }
    ApiFactsChanged()
    Actor who = akSender as Actor
    If who == None || !_ready
        Return
    EndIf
    ApiTouch(who)
    Diag(LOG_INFO(), "Marriage: " + who.GetDisplayName() + " is now " + asState + ".")
    ; Re-read only when the Spouse floor would lift them: a marriage brought in
    ; from MARAS is usually at Spouse already, and an import must not set off
    ; a read per spouse.
    If (afState as Int) == MARRIAGE_MARRIED() && IsEnrolled(who) && PointsOf(who) < SPOUSE_MIN()
        ReseedActor(who)
    EndIf
EndEvent

; ===========================================================================
; PROPOSALS, RINGS AND ELOPING (2.5, Build A: M3, M3r, M4e, M5). The actions
; in config/actions/Marriage*.yaml. Each is gated by a native decorator, which
; holds while dialogue pauses the game, and asks again here when it runs: the
; check that runs is the one that holds (see OnMarasStatusChanged).
;
; THE PLAYER CONFIRMS every change of state with a message box (P3): the model
; can say yes for an NPC, never for the player.
; ===========================================================================

Float Function ProposalCooldownDays() Global
    { The wait after a no, in game days: three at Normal, scaled by Bond Pace. }
    Return 3.0 / PaceMultiplier()
EndFunction

String Function ProposalRefusal(Actor akActor)
    { Why CanAcceptProposal said no, for the log. }
    If TierOf(akActor) < 5
        Return "below Beloved, at " + TierName(TierOf(akActor))
    ElseIf IsMarriedToPlayer(akActor)
        Return "already married to the player"
    ElseIf OurMarriage(akActor) == MARRIAGE_ENGAGED()
        Return "already engaged"
    ElseIf SpouseCount() > 0 && !SNRom_Native.MaraException()
        Return "the player is married, and Marry More Than One Spouse is off in the settings"
    ElseIf _dashNatives >= 43 && SNRom_Native.DivorceRemarryWait(akActor) > 0.0
        Return "divorced lately; " + Math.Ceiling(SNRom_Native.DivorceRemarryWait(akActor)) + \
            " more game days before the two of you may marry again"
    EndIf
    ; Not the wait after a no: since wpm29 it does not refuse a yes.
    Return "kin, or orientation"
EndFunction

Actor _agreeAsking = None    ; whose yes the player is being asked about now

Function AgreeToMarry(Actor akActor, String asWords)
    { Action AgreeToMarry: they said yes to marrying the player, or proposed and
      heard yes. The player confirms; then ENGAGED. }
    If MarriageStandsAside()
        Return
    EndIf
    If akActor == None || !_ready || _dashNatives < 16
        Return
    EndIf
    String who = akActor.GetDisplayName()
    ; ONE QUESTION PER YES (wpm97). Two replies in a row can each choose
    ; MarriageAgree (Ysolda, 2026-11-15: "it sounds like a dream", then "I'll
    ; marry you", 25 s apart). The second arrived while the first question was
    ; still open, so both passed the rules and the player was asked twice.
    If _agreeAsking == akActor
        Diag(LOG_INFO(), "Proposal: " + who + " said yes again while the player is still being asked; one question is enough.")
        Return
    EndIf
    ; LEFT TO THEIR OWN MOD (2.6): their yes is that mod's to keep, so it is
    ; not ours to record, and nothing is said on screen about it.
    If _dashNatives >= 39 && SNRom_Native.MarriageElsewhere(akActor)
        Diag(LOG_INFO(), "Proposal: " + who + "'s marriage is left to their own mod; nothing recorded here.")
        Return
    EndIf
    If !SNRom_Native.CanAcceptProposal(akActor)
        String why = ProposalRefusal(akActor)
        Diag(LOG_WARN(), "Proposal: " + who + " agreed to marry, but the rules do not allow it now (" + \
            why + "). Not recorded.")
        ; SAID ON SCREEN (2026-10-22): a yes the rules refuse was only a log
        ; line, and the player was left wondering why nothing happened.
        Debug.Notification(Tr("marry.refused", "{0} said yes, but it was not recorded: {1}.", who, why))
        Return
    EndIf
    _agreeAsking = akActor
    Int answer = SNRom_Choice.AskNow(Tr("marry.ask.body", "{0} has said yes. Are the two of you promised to each other?", who), \
        Tr("marry.ask.accept", "Yes, we are engaged"), \
        Tr("marry.ask.decline", "No, I spoke too soon"), \
        Tr("marry.ask.defer", "Not yet"), 60.0, SNRom_Choice.ANSWER_ACCEPT(), 30.0)
    _agreeAsking = None
    Actor player = Game.GetPlayer()
    If answer == SNRom_Choice.ANSWER_ACCEPT()
        If ChangeMarriage(akActor, MARRIAGE_ENGAGED(), "agreed to marry: " + asWords)
            ; Their yes answers any no before it.
            SNRom_Native.ClearProposalDeclined(akActor)
            SkyrimNetApi.RegisterPersistentEvent(who + " and " + player.GetDisplayName() + \
                " are engaged to be married.", akActor, player)
        EndIf
    ElseIf answer == SNRom_Choice.ANSWER_DECLINE()
        SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " stopped short of making a promise to " + \
            who + ".", player, akActor)
        Diag(LOG_INFO(), "Proposal: the player stopped short with " + who + "; nothing recorded.")
    Else
        Diag(LOG_INFO(), "Proposal: " + who + " - the player has not answered; nothing recorded.")
    EndIf
EndFunction

Function DeclineProposal(Actor akActor, String asWhy)
    { Action DeclineProposal: they turned a proposal down. A no is an answer
      for now (spec 5.2): for ProposalCooldownDays 0330 tells them it stands,
      though a yes of their own, their mind truly changed, is still taken. }
    If MarriageStandsAside()
        Return
    EndIf
    If akActor == None || !_ready || _dashNatives < 16
        Return
    EndIf
    If !SNRom_Native.CanDeclineProposal(akActor)
        Return
    EndIf
    SNRom_Native.NoteProposalDeclinedAt(akActor, TierOf(akActor))
    SkyrimNetApi.RegisterPersistentEvent(akActor.GetDisplayName() + " turned down " + \
        Game.GetPlayer().GetDisplayName() + "'s proposal." + InTheirWords(akActor, asWhy), akActor, Game.GetPlayer())
    Diag(LOG_INFO(), "Proposal: " + akActor.GetDisplayName() + " declined (" + asWhy + "); asking again waits " + \
        ProposalCooldownDays() + " game days.")
    ApiTouch(akActor)
EndFunction

Function EndEngagement(Actor akActor, String asWhy)
    { Action EndEngagement: the engagement is off, by either of them. Rings
      already given stay where they are; giving one back is its own moment. }
    If MarriageStandsAside()
        Return
    EndIf
    If akActor == None || !_ready || OurMarriage(akActor) != MARRIAGE_ENGAGED()
        Return
    EndIf
    If ChangeMarriage(akActor, MARRIAGE_BROKEN_OFF(), "engagement ended: " + asWhy)
        SkyrimNetApi.RegisterPersistentEvent(akActor.GetDisplayName() + " and " + \
            Game.GetPlayer().GetDisplayName() + " are no longer engaged." + InTheirWords(akActor, asWhy), akActor, Game.GetPlayer())
    EndIf
EndFunction

; ===========================================================================
; SEPARATION AND DIVORCE (2.7, DV1-DV3; docs: STANDALONE_PLAN_2.7.md, the
; fourth feature). The actions in config/actions/Marriage{Separate,
; WantDivorce,DivorceAgree,DivorceRefuse,Reconcile}.yaml and DivorcePetition.
;
; NOTHING IS AUTOMATIC (the author, 2026-12-03, D4): separating and wanting a
; divorce are declared, by either spouse, to the other; either consents or
; refuses; either petitions a jarl or a priest, who grants, refuses or delays.
; The spouse's side is the action itself; the player's side is confirmed in a
; box, as every change of state is (P3). The DLL keeps who declared what
; (native/src/Divorce.h); the marriage record keeps the state.
; ===========================================================================

Int Function SIDE_PLAYER() Global
    Return 1
EndFunction
Int Function SIDE_SPOUSE() Global
    Return 2
EndFunction
Int Function VERDICT_GRANTED() Global
    Return 1
EndFunction
Int Function VERDICT_REFUSED() Global
    Return 2
EndFunction
Int Function VERDICT_DELAYED() Global
    Return 3
EndFunction

Actor _divorceAsking = None    ; whose divorce question is in a box now

Bool Function DivorceApplies(Actor akSpouse, String asAction)
    { Married to the player in our record (married or separated), with a DLL
      that keeps divorce, and not left to their own mod (D7: theirs to end). }
    If MarriageStandsAside() || akSpouse == None || !_ready || _dashNatives < 43
        Return False
    EndIf
    Int marState = OurMarriage(akSpouse)
    If marState != MARRIAGE_MARRIED() && marState != MARRIAGE_SEPARATED()
        Diag(LOG_INFO(), "Divorce: " + akSpouse.GetDisplayName() + " chose " + asAction + \
            ", but is not married to the player in our record. Nothing recorded.")
        Return False
    EndIf
    If SNRom_Native.MarriageElsewhere(akSpouse)
        Diag(LOG_INFO(), "Divorce: " + akSpouse.GetDisplayName() + "'s marriage is left to their own mod; " + \
            asAction + " is theirs. Nothing recorded.")
        Return False
    EndIf
    If _divorceAsking == akSpouse
        Diag(LOG_INFO(), "Divorce: " + akSpouse.GetDisplayName() + " chose " + asAction + \
            " while the player is still being asked about them; one question is enough.")
        Return False
    EndIf
    Return True
EndFunction

Int Function AskWhoSaid(Actor akSpouse, String asBody)
    { The player says who declared it: SIDE_PLAYER, SIDE_SPOUSE, or 0 for
      neither (the model heard something that was not said). Unanswered is
      neither: nothing about a marriage is recorded on a timer. }
    String who = akSpouse.GetDisplayName()
    _divorceAsking = akSpouse
    Int answer = SNRom_Choice.AskNow(asBody, Tr("divorce.who.me", "I did"), \
        Tr("divorce.who.them", "{0} did", who), Tr("divorce.who.neither", "Neither of us"), \
        60.0, SNRom_Choice.ANSWER_DEFER(), 30.0)
    _divorceAsking = None
    If answer == SNRom_Choice.ANSWER_ACCEPT()
        Return SIDE_PLAYER()
    ElseIf answer == SNRom_Choice.ANSWER_DECLINE()
        Return SIDE_SPOUSE()
    EndIf
    Return 0
EndFunction

Bool Function AskPlayerConfirms(Actor akSpouse, String asBody, String asYes, String asNo)
    _divorceAsking = akSpouse
    Int answer = SNRom_Choice.AskNow(asBody, asYes, asNo, "", 60.0, SNRom_Choice.ANSWER_DECLINE(), 30.0)
    _divorceAsking = None
    Return answer == SNRom_Choice.ANSWER_ACCEPT()
EndFunction

String Function SaidBy(Actor akSpouse, Int aiSide)
    If aiSide == SIDE_PLAYER()
        Return Game.GetPlayer().GetDisplayName()
    EndIf
    Return akSpouse.GetDisplayName()
EndFunction

String Function InTheirWords(Actor akWhose, String asText) Global
    { A sentence someone gave of themselves ("while I carry his child"), as it
      goes at the end of an event: whose words they are, said outright. An
      event is read later by anyone who was there, and a bare "I" after
      "Haruk told Bryling they want a divorce." reads as Haruk's (2026-12-21).
      By the script, not asked of the model, so it always holds. No sentence
      gives "". It begins with its own space. }
    String said = SNRom_Decorators.Trim(asText)
    If said == "" || akWhose == None
        Return ""
    EndIf
    Return " In " + akWhose.GetDisplayName() + "'s own words: " + said
EndFunction

Function SeparateFromPlayer(Actor akActor, String asWhy)
    { Action MarriageSeparate: one of them said they will live apart for now
      (D2). SEPARATED; still married. }
    If !DivorceApplies(akActor, "MarriageSeparate")
        Return
    EndIf
    String who = akActor.GetDisplayName()
    If OurMarriage(akActor) == MARRIAGE_SEPARATED()
        Diag(LOG_INFO(), "Divorce: " + who + " and the player are already separated.")
        Return
    EndIf
    Int by = AskWhoSaid(akActor, Tr("divorce.separate.ask", "{0} and you: separating, living apart for now but still married. This is not a divorce. Who said so?", who))
    If by == 0
        Diag(LOG_INFO(), "Divorce: the player says neither of them declared a separation from " + who + "; nothing recorded.")
        Return
    EndIf
    If ChangeMarriage(akActor, MARRIAGE_SEPARATED(), "separated, declared by " + SaidBy(akActor, by) + "." + \
            InTheirWords(akActor, asWhy))
        SNRom_Native.DivorceNoteSeparated(akActor, by)
        SkyrimNetApi.RegisterPersistentEvent(SaidBy(akActor, by) + " declared that " + who + " and " + \
            Game.GetPlayer().GetDisplayName() + " are separated, living apart for now; still married." + \
            InTheirWords(akActor, asWhy), \
            akActor, Game.GetPlayer())
        ApiTouch(akActor)
    EndIf
EndFunction

Function WantDivorce(Actor akActor, String asWhy)
    { Action MarriageWantDivorce: one of them said they want a divorce (D3).
      Recorded with that side's consent; the other's is still to come. The
      marriage stays as it is: wanting it is not getting it. }
    If !DivorceApplies(akActor, "MarriageWantDivorce")
        Return
    EndIf
    String who = akActor.GetDisplayName()
    Int by = AskWhoSaid(akActor, Tr("divorce.want.ask", "A divorce, between {0} and you. Who said they want one?", who))
    If by == 0
        Diag(LOG_INFO(), "Divorce: the player says neither of them asked " + who + " for a divorce; nothing recorded.")
        Return
    EndIf
    SNRom_Native.DivorceWish(akActor, by)
    String other = SaidBy(akActor, SIDE_PLAYER())
    If by == SIDE_PLAYER()
        other = who
    EndIf
    SkyrimNetApi.RegisterPersistentEvent(SaidBy(akActor, by) + " told " + other + " they want a divorce." + \
        InTheirWords(akActor, asWhy), \
        akActor, Game.GetPlayer())
    Diag(LOG_INFO(), "Divorce: " + SaidBy(akActor, by) + " wants a divorce (" + who + ")." + InTheirWords(akActor, asWhy))
    ApiTouch(akActor)
EndFunction

Function AgreeToDivorce(Actor akActor)
    { Action MarriageDivorceAgree: they both want it now. The player confirms
      their half. }
    If !DivorceApplies(akActor, "MarriageDivorceAgree")
        Return
    EndIf
    String who = akActor.GetDisplayName()
    If !AskPlayerConfirms(akActor, Tr("divorce.agree.ask", "{0} and you both want the divorce. Is that so?", who), \
            Tr("divorce.agree.yes", "Yes, we both do"), Tr("divorce.agree.no", "No"))
        Diag(LOG_INFO(), "Divorce: the player did not confirm wanting the divorce with " + who + "; nothing recorded.")
        Return
    EndIf
    If SNRom_Native.DivorceWishedBy(akActor) == 0
        SNRom_Native.DivorceWish(akActor, SIDE_SPOUSE())
    EndIf
    SNRom_Native.DivorceConsent(akActor, SIDE_PLAYER(), True)
    SNRom_Native.DivorceConsent(akActor, SIDE_SPOUSE(), True)
    SkyrimNetApi.RegisterPersistentEvent(who + " and " + Game.GetPlayer().GetDisplayName() + \
        " both want a divorce; a jarl or a priest has yet to grant it.", akActor, Game.GetPlayer())
    ApiTouch(akActor)
EndFunction

Function RefuseDivorce(Actor akActor, String asWhy)
    { Action MarriageDivorceRefuse: the divorce one of them asked for is
      refused by the other. Whose refusal follows from whose wish. A refusal
      stops nothing: the one who wants it may still petition. }
    If !DivorceApplies(akActor, "MarriageDivorceRefuse")
        Return
    EndIf
    String who = akActor.GetDisplayName()
    Int wished = SNRom_Native.DivorceWishedBy(akActor)
    If wished == 0
        Diag(LOG_INFO(), "Divorce: " + who + " chose a refusal, but no divorce has been asked for; nothing recorded.")
        Return
    EndIf
    Int refuser = SIDE_SPOUSE()
    If wished == SIDE_SPOUSE()
        refuser = SIDE_PLAYER()
        If !AskPlayerConfirms(akActor, Tr("divorce.refuse.ask", "You refuse the divorce {0} wants?", who), \
                Tr("divorce.refuse.yes", "I refuse it"), Tr("divorce.refuse.no", "No, I did not refuse"))
            Diag(LOG_INFO(), "Divorce: the player did not confirm refusing " + who + "'s divorce; nothing recorded.")
            Return
        EndIf
    EndIf
    SNRom_Native.DivorceConsent(akActor, refuser, False)
    SkyrimNetApi.RegisterPersistentEvent(SaidBy(akActor, refuser) + " refused the divorce " + \
        SaidBy(akActor, wished) + " asked for." + InTheirWords(akActor, asWhy), akActor, Game.GetPlayer())
    ApiTouch(akActor)
EndFunction

Function ReconcileWithPlayer(Actor akActor, String asWords)
    { Action MarriageReconcile: they both want to try again (D2). Separated
      becomes married; the wish and the consents are forgotten. }
    If !DivorceApplies(akActor, "MarriageReconcile")
        Return
    EndIf
    String who = akActor.GetDisplayName()
    Bool separated = OurMarriage(akActor) == MARRIAGE_SEPARATED()
    If !separated && SNRom_Native.DivorceWishedBy(akActor) == 0
        Diag(LOG_INFO(), "Divorce: " + who + " chose to reconcile, but they are neither separated nor asked " + \
            "for a divorce; nothing to reconcile.")
        Return
    EndIf
    If !AskPlayerConfirms(akActor, Tr("divorce.reconcile.ask", "{0} and you: trying again, together. Is that so?", who), \
            Tr("divorce.reconcile.yes", "Yes, we are"), Tr("divorce.reconcile.no", "No"))
        Diag(LOG_INFO(), "Divorce: the player did not confirm reconciling with " + who + "; nothing recorded.")
        Return
    EndIf
    ; FORCED, as a step it is legal anyway: a forced MARRIED makes no rings of
    ; a wedding that is not one (ChangeMarriage).
    If separated
        ChangeMarriage(akActor, MARRIAGE_MARRIED(), "reconciled: " + asWords, True)
    EndIf
    SNRom_Native.DivorceReconciled(akActor)
    SkyrimNetApi.RegisterPersistentEvent(who + " and " + Game.GetPlayer().GetDisplayName() + \
        " have agreed to try again; the marriage goes on." + InTheirWords(akActor, asWords), akActor, Game.GetPlayer())
    ApiTouch(akActor)
EndFunction

; ---- the petition (DV2) ----------------------------------------------------
;
; ONE RULING AT A TIME, like the betrayal check. The judge call weighs it as
; the jarl or priest: consent, each spouse's standing, the grievances, and the
; judge's own ties (snrom_divorce_judge). The player's petition is heard by the
; officiant in front of them; a spouse's own by the jarl of the hold they are
; in, off-screen (D3), once they have wanted it three game days.
Actor  _divorceJudge
Actor  _divorceSpouse
Int    _divorcePetitioner
String _divorceGrievance
Float  _divorcePendingAt

Function HearDivorcePetition(Actor akJudge, String asGrievance, String asSpouse)
    { Action DivorcePetition: a jarl, priest or priestess agrees to hear the
      player's petition. The spouse need not be there (D1). Petitioning is
      the player's wish for it, if they had not said so before.

      ONLY THE PLAYER'S OWN MARRIAGES. A name that is no spouse's is another
      couple's divorce (Jora ended Greta and Addvar's, 2027-01-01): theirs to
      say aloud, with nothing recorded here and nothing shown. The event is
      written here, once a petition is heard, and not by the action, which
      said "Jora hears Haruk's petition" three times over that. }
    If MarriageStandsAside() || akJudge == None || !_ready || _dashNatives < 53
        Return
    EndIf
    String judge = akJudge.GetDisplayName()
    Actor spouse = SNRom_Native.DivorceSpouseNamed(asSpouse, akJudge)
    If spouse == None
        Diag(LOG_INFO(), "Divorce: " + judge + " would hear a petition, but whose divorce is not clear (\"" + \
            asSpouse + "\").")
        ; Someone by that name who is no spouse: not the player's divorce. Two
        ; spouses by one name are still asked about.
        If asSpouse != ""
            Actor other = SNRom_Native.PersonNamed(asSpouse)
            If other != None && OurMarriage(other) != MARRIAGE_MARRIED() && OurMarriage(other) != MARRIAGE_SEPARATED()
                Return
            EndIf
        EndIf
        Debug.Notification(Tr("divorce.petition.whom", "{0} would hear it, but whose divorce? Name your spouse.", judge))
        Return
    EndIf
    If !DivorceApplies(spouse, "a petition")
        Return
    EndIf
    String who = spouse.GetDisplayName()
    String notNow = SNRom_Native.DivorceMayPetition(spouse)
    If notNow != ""
        Diag(LOG_INFO(), "Divorce: " + judge + " was asked to hear a petition against " + who + ", but " + notNow + ".")
        Debug.Notification(Tr("divorce.petition.wait", "{0} will not hear it again so soon: {1}.", judge, notNow))
        Return
    EndIf
    If SNRom_Native.DivorceWishedBy(spouse) == 0 || SNRom_Native.DivorceConsentOf(spouse, SIDE_PLAYER()) != 1
        SNRom_Native.DivorceWish(spouse, SIDE_PLAYER())
    EndIf
    If !AskDivorceJudge(akJudge, spouse, SIDE_PLAYER(), asGrievance)
        Debug.Notification(Tr("divorce.petition.busy", "{0} cannot rule just now; ask again shortly.", judge))
        Return
    EndIf
    SkyrimNetApi.RegisterPersistentEvent(judge + " hears " + Game.GetPlayer().GetDisplayName() + \
        "'s petition to divorce " + who + ".", akJudge, Game.GetPlayer())
EndFunction

Function PursueDivorces()
    { Housekeeping (OnUpdateGameTime): a spouse who wanted a divorce three
      game days ago, and was not divorced, petitions the jarl of the hold they
      are in themselves (D3). One at a time; never polled. }
    If _dashNatives < 43 || MarriageStandsAside()
        Return
    EndIf
    If _divorceSpouse != None && !SlotStale(_divorcePendingAt)
        Return
    EndIf
    Actor spouse = SNRom_Native.DivorceDue()
    If spouse == None
        Return
    EndIf
    Actor jarl = SNRom_Native.DivorceJarlFor(spouse)
    If jarl == None
        Diag(LOG_WARN(), "Divorce: " + spouse.GetDisplayName() + " would petition a jarl, but none lives to hear it.")
        Return
    EndIf
    Diag(LOG_INFO(), "Divorce: " + spouse.GetDisplayName() + " goes to " + jarl.GetDisplayName() + \
        " to petition for a divorce from the player.")
    AskDivorceJudge(jarl, spouse, SIDE_SPOUSE(), "")
EndFunction

Bool Function AskDivorceJudge(Actor akJudge, Actor akSpouse, Int aiPetitioner, String asGrievance)
    { Sends snrom_divorce_judge. False when a ruling is already out, or the
      call could not be sent. }
    If _divorceSpouse != None && !SlotStale(_divorcePendingAt)
        Diag(LOG_INFO(), "Divorce: a ruling on " + _divorceSpouse.GetDisplayName() + " is still out; " + \
            akSpouse.GetDisplayName() + "'s waits.")
        Return False
    EndIf
    Actor player = Game.GetPlayer()
    Int bounty = 0
    Faction crime = akJudge.GetCrimeFaction()
    If crime != None
        bounty = crime.GetCrimeGold()
    EndIf
    String judgeBond = ""
    If IsEnrolled(akJudge)
        judgeBond = TierName(TierOf(akJudge))
    EndIf
    String spouseBond = ""
    If IsEnrolled(akSpouse)
        spouseBond = TierName(TierOf(akSpouse))
    EndIf
    String marState = "married"
    If OurMarriage(akSpouse) == MARRIAGE_SEPARATED()
        marState = "separated"
    EndIf
    String petitioner = "player"
    If aiPetitioner == SIDE_SPOUSE()
        petitioner = "spouse"
    EndIf
    _divorceJudge = akJudge
    _divorceSpouse = akSpouse
    _divorcePetitioner = aiPetitioner
    _divorceGrievance = asGrievance
    _divorcePendingAt = Utility.GetCurrentRealTime()
    String ctx = "{\"judge_name\":\"" + SNRom_Decorators.JsonEscape(akJudge.GetDisplayName()) + "\"" + \
        ",\"judge_formid\":" + akJudge.GetFormID() + \
        ",\"spouse_name\":\"" + SNRom_Decorators.JsonEscape(akSpouse.GetDisplayName()) + "\"" + \
        ",\"spouse_formid\":" + akSpouse.GetFormID() + \
        ",\"petitioner_side\":" + aiPetitioner + \
        ",\"grievance\":\"" + SNRom_Decorators.JsonEscape(asGrievance) + "\"" + \
        ",\"state\":\"" + marState + "\"" + \
        ",\"spouses\":" + SpouseCount() + \
        ",\"bounty\":" + bounty + \
        ",\"judge_bond\":\"" + SNRom_Decorators.JsonEscape(judgeBond) + "\"" + \
        ",\"spouse_bond\":\"" + SNRom_Decorators.JsonEscape(spouseBond) + "\"" + \
        ",\"facts\":" + SNRom_Native.DivorceFacts(akSpouse, akJudge) + LanguageContext() + "}"
    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_divorce_judge", JudgeVariantName(), ctx, \
        Self, "SNRom_Bridge", "OnDivorceJudged")
    Diag(LOG_INFO(), "Divorce: " + akJudge.GetDisplayName() + " rules on the " + petitioner + "'s petition (" + \
        akSpouse.GetDisplayName() + "), rc=" + rc + ", variant " + JudgeVariantName() + ".")
    If rc != 1
        _divorceSpouse = None
        Return False
    EndIf
    Return True
EndFunction

Float Function WaitWithin(Float afDays, Float afLeast, Float afMost, Float afUsual) Global
    { The judge's wait, kept in range. None given (0, or no number) is the
      usual; more than the most is the most, never the usual: Elisif's 90 days
      came out as 14 (2026-12-21). }
    If afDays <= 0.0
        Return afUsual
    ElseIf afDays < afLeast
        Return afLeast
    ElseIf afDays > afMost
        Return afMost
    EndIf
    Return afDays
EndFunction

Event OnDivorceJudged(String asResponse, Int aiSuccess)
    { The ruling: VERDICT GRANTED, REFUSED or DELAYED, WAIT_DAYS, REASON. A
      ruling that did not come back decides nothing: the player is told to ask
      again, and a spouse's own petition is tried at the next housekeeping. }
    Actor judge = _divorceJudge
    Actor spouse = _divorceSpouse
    Int petitioner = _divorcePetitioner
    String grievance = _divorceGrievance
    _divorceSpouse = None
    If spouse == None || judge == None
        Return
    EndIf
    String jn = judge.GetDisplayName()
    String sn = spouse.GetDisplayName()
    String pn = Game.GetPlayer().GetDisplayName()
    String verdictWord = ""
    If aiSuccess == 1
        verdictWord = SNRom_Decorators.Upper(SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "VERDICT:")))
    EndIf
    Int verdict = 0
    If StringUtil.Find(verdictWord, "GRANT") == 0
        verdict = VERDICT_GRANTED()
    ElseIf StringUtil.Find(verdictWord, "REFUS") == 0
        verdict = VERDICT_REFUSED()
    ElseIf StringUtil.Find(verdictWord, "DELAY") == 0
        verdict = VERDICT_DELAYED()
    EndIf
    Diag(LOG_INFO(), "Divorce: the ruling on " + sn + " came back (success " + aiSuccess + "): " + asResponse)
    If verdict == 0
        Diag(LOG_WARN(), "Divorce: no ruling could be read for " + sn + "; nothing decided.")
        If petitioner == SIDE_PLAYER()
            Debug.Notification(Tr("divorce.ruling.lost", "{0}'s ruling did not come; ask again.", jn))
        EndIf
        Return
    EndIf
    String reason = SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "REASON:"))
    Float wait = SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "WAIT_DAYS:")) as Float
    If verdict == VERDICT_DELAYED()
        wait = WaitWithin(wait, 1.0, 30.0, 7.0)
    ElseIf verdict == VERDICT_REFUSED()
        wait = WaitWithin(wait, 7.0, 60.0, 14.0)
    Else
        wait = 0.0
    EndIf
    SNRom_Native.DivorceRule(spouse, verdict, petitioner, judge, wait, reason, grievance)
    String whose = pn + "'s petition"
    If petitioner == SIDE_SPOUSE()
        whose = sn + "'s petition"
    EndIf
    ; Two tellings: "said" is SkyrimNet's record, always English; "shown" is the
    ; player's notice, in their language.
    String said = ""
    String shown = ""
    If verdict == VERDICT_GRANTED()
        shown = Tr("divorce.away.granted", "{0} has granted the divorce: you and {1} are divorced.", jn, sn)
        said = jn + " granted " + whose + ": " + pn + " and " + sn + " are divorced." + InTheirWords(judge, reason)
        GrantDivorce(spouse, judge, reason)
    ElseIf verdict == VERDICT_REFUSED()
        shown = Tr("divorce.away.refused", "{0} has refused the divorce: you and {1} remain married.", jn, sn)
        said = jn + " refused " + whose + " to divorce; " + pn + " and " + sn + " remain married." + InTheirWords(judge, reason)
    Else
        shown = Tr("divorce.away.delayed", "{0} has put off ruling on your divorce from {1}.", jn, sn)
        said = jn + " put off ruling on " + whose + " to divorce for " + (wait as Int) + " days." + InTheirWords(judge, reason)
    EndIf
    SkyrimNetApi.RegisterPersistentEvent(said, judge, spouse)
    ; THE JUDGE SAYS IT, when the player is before them: the action heard it,
    ; and the ruling is theirs to give in their own voice.
    If petitioner == SIDE_PLAYER() && judge.Is3DLoaded() && judge.GetDistance(Game.GetPlayer()) < 2000.0
        SkyrimNetApi.DirectNarration(jn + " gives their ruling on " + whose + " to divorce " + sn + ", aloud, to " + \
            pn + ": " + verdictWord + ". " + reason, judge, Game.GetPlayer())
    Else
        Debug.Notification(shown + " " + reason)
    EndIf
    ApiTouch(spouse)
EndEvent

Function GrantDivorce(Actor akSpouse, Actor akJudge, String asReason)
    { DV3. DIVORCED in our record and in the game's (PlayerMarriedFaction,
      ChangeMarriage; vanilla's spouse alias let go); the romance ends as a
      breakup does (D5). Rings and the painting stay where they are. }
    String sn = akSpouse.GetDisplayName()
    If !ChangeMarriage(akSpouse, MARRIAGE_DIVORCED(), "divorced by " + akJudge.GetDisplayName() + ": " + asReason)
        Diag(LOG_ERROR(), "Divorce: " + sn + "'s divorce was granted, but the record refused it.")
        Return
    EndIf
    ; VANILLA'S SPOUSE, when it is them: RelationshipMarriageFIN's LoveInterest
    ; (Skyrim.esm 0x21382) is what its home and shop scenes read.
    Quest fin = Game.GetFormFromFile(0x00021382, "Skyrim.esm") as Quest
    If fin != None
        ReferenceAlias love = fin.GetAliasByName("LoveInterest") as ReferenceAlias
        If love != None && love.GetActorReference() == akSpouse
            love.Clear()
            Diag(LOG_INFO(), "Divorce: vanilla's marriage quest lets go of " + sn + ".")
        EndIf
    EndIf
    If IsEnrolled(akSpouse)
        ; Whose words the reason is, said outright: this becomes the spouse's
        ; private thought, and Bryling thought "I'll grant this divorce" from
        ; Elisif's "I grant the divorce" (seen in play, 2026-12-22).
        EndRomance(akSpouse, "You are divorced, by " + akJudge.GetDisplayName() + "'s ruling." + \
            InTheirWords(akJudge, asReason))
    EndIf
    SkyrimNetApi.RegisterPersistentEvent(sn + " and " + Game.GetPlayer().GetDisplayName() + " are divorced, by " + \
        akJudge.GetDisplayName() + "'s ruling." + InTheirWords(akJudge, asReason), akSpouse, Game.GetPlayer())
    Diag(LOG_INFO(), "Divorce: " + sn + " and the player are divorced (" + akJudge.GetDisplayName() + ").")
EndFunction

Form Function PlaceholderRing() Global
    { The ring a betrothed gives when they carry none of their own: our Gold
      Engagement Ring; vanilla's gold diamond ring (JewelryRingGoldDiamond) if
      the plugin is somehow older than these scripts. }
    Form ours = EngagementRing()
    If ours != None
        Return ours
    EndIf
    Return Game.GetFormFromFile(0x000877C9, "Skyrim.esm")
EndFunction

Form Function EngagementRing() Global
    { SNRom_EngagementRingGold (2.5): the engagement ring alone. Worn on the
      left ring finger; built by tools/rings from a modder's resource. }
    Return Game.GetFormFromFile(0x00000D66, OurPlugin())
EndFunction

Form Function WeddingRing() Global
    { SNRom_WeddingRingGold (2.5): the engagement ring with its band, which an
      engagement ring of ours becomes at the wedding. }
    Return Game.GetFormFromFile(0x00000D68, OurPlugin())
EndFunction

Form Function WeddingBand() Global
    { SNRom_WeddingBandGold (2.5): the band alone, which the player is given at
      the wedding when no engagement ring of ours became theirs. }
    Return Game.GetFormFromFile(0x00000D74, OurPlugin())
EndFunction

Form Function RingSlotBlocker(Actor akWearer, Form akRing) Global
    { What holds akWearer's ring slot (36, mask 0x40) and would not give way to
      a ring: anything there but a ring, which a ring simply replaces. None if
      the slot is free, holds a ring, or holds akRing. }
    Form worn = akWearer.GetWornForm(0x00000040)
    If worn == None || worn == akRing
        Return None
    EndIf
    Keyword ring = Game.GetFormFromFile(0x0010CD09, "Skyrim.esm") as Keyword   ; ClothingRing
    If ring != None && worn.HasKeyword(ring)
        Return None
    EndIf
    Return worn
EndFunction

Function WearAndName(Actor akWearer, Form akRing)
    { Puts the ring on and names this one ring after its wearer: "Hroki's Gold
      Engagement Ring" (the author, 2026-10-18). The name belongs to this
      ring alone, kept with it in the save, whoever holds it later. Renamed
      once it is worn, which is how SKSE names an item instance; the ring
      slot is 36 (mask 0x40). }
    ; ONCE THE GAME RUNS. The ring arrives in the gift menu, mid-conversation,
    ; with the game paused, and an NPC's equipment does not change while it is:
    ; Hroki took hers and never wore it. Utility.Wait counts only time the game
    ; runs, so this resumes after every menu has closed, whichever paused it.
    ; (A DLL wait on UI::GameIsPaused never ended in play: a Prisma UI screen
    ; counts as a pausing menu while it exists.)
    Utility.Wait(0.5)
    If akWearer == None || akWearer.IsDead() || akWearer.GetItemCount(akRing) == 0
        Return
    EndIf
    ; AN OUTFIT SEVERACTIONS ENFORCES TAKES THE RING OFF, so it is not put on:
    ; the ring stays in their inventory and the player is told why. Unless our
    ; rings are on SeverActions' blacklist, where the first such outfit puts
    ; them (KeepRingsOnThroughOutfits).
    Int enforced = 0
    If SeverActionsPresent()
        enforced = SNRom_SABio.OutfitEnforcement(akWearer, akRing)
        If enforced != 0 && KeepRingsOnThroughOutfits(akWearer)
            enforced = 0
        EndIf
    EndIf
    If enforced == 2
        String preset = SNRom_SABio.ActivePresetName(akWearer)
        Debug.Notification(Tr("ring.preset", "{0}'s SeverActions outfit '{1}' re-dresses them, so the ring would come off. Add the ring to that outfit in SeverActions to keep it on.", akWearer.GetDisplayName(), preset))
        Diag(LOG_INFO(), "Ring: " + akWearer.GetDisplayName() + "'s SeverActions preset '" + preset + \
            "' is re-applied on its own; " + akRing.GetName() + " left in their inventory.", True)
        Return
    ElseIf enforced == 1
        Debug.Notification(Tr("ring.locked", "{0} has the ring, but their outfit is locked in SeverActions, so it is not worn. Add it to their outfit there to wear it.", akWearer.GetDisplayName()))
        Diag(LOG_INFO(), "Ring: " + akWearer.GetDisplayName() + "'s outfit is locked in SeverActions; " + \
            akRing.GetName() + " left in their inventory.", True)
        Return
    EndIf
    ; THE RING SLOT TAKEN BY SOMETHING THAT IS NOT A RING. Equipping a ring
    ; replaces another ring, but not gloves that also claim slot 36 (some armour
    ; mods' do): Hroki's ring would not go on until her gloves came off
    ; (2026-10-18). Their gloves are their own business, so they are not taken
    ; off; the player is told what is in the way.
    Form blocker = RingSlotBlocker(akWearer, akRing)
    If blocker != None
        Debug.Notification(Tr("ring.blocked", "{0} cannot wear the ring while wearing {1}, which covers the ring finger.", akWearer.GetDisplayName(), blocker.GetName()))
        Diag(LOG_INFO(), "Ring: " + akWearer.GetDisplayName() + "'s " + blocker.GetName() + \
            " holds the ring slot; " + akRing.GetName() + " left in their inventory.", True)
        Return
    EndIf
    akWearer.EquipItem(akRing, False, True)
    Float waited = 0.0
    While !akWearer.IsEquipped(akRing) && waited < 3.0
        Utility.Wait(0.25)
        waited += 0.25
    EndWhile
    If !akWearer.IsEquipped(akRing)
        Form worn = akWearer.GetWornForm(0x00000040)
        String what = "nothing"
        If worn != None
            what = worn.GetName()
        EndIf
        Diag(LOG_INFO(), "Ring: " + akWearer.GetDisplayName() + " did not keep " + akRing.GetName() + \
            " on (the ring slot now holds " + what + "); it is in their inventory, unnamed.", True)
        Return
    EndIf
    String named = Tr("ring.named", "{0}'s {1}", akWearer.GetDisplayName(), akRing.GetName())
    WornObject.SetDisplayName(akWearer, 0, 0x00000040, named, True)
    Diag(LOG_INFO(), "Ring: " + akWearer.GetDisplayName() + " wears " + named + ".")
EndFunction

Bool Function KeepRingsOnThroughOutfits(Actor akWearer)
    { SEVERACTIONS' EQUIPMENT BLACKLIST FOR OUR RINGS (2.5). An outfit
      SeverActions enforces takes a ring off; a piece on its blacklist it never
      takes off, through any outfit, lock or undress. The first time one of our
      rings meets such an outfit, all twelve go on it (every shape, every
      metal), without asking (the author, 2026-10-20: a question there landed
      in the middle of the wedding); the player can take them off it in
      SeverActions, and once they have been put there this save never puts them
      back. True when the ring being worn is on it now. }
    Form[] ours = SNRom_Native.RingAllOurs()
    If ours.Length == 0
        Return False
    EndIf
    Form first = ours[0]
    If SNRom_SABio.OnBlacklist(first) && SNRom_SABio.OnBlacklist(ours[ours.Length - 1])
        Return True
    EndIf
    If StorageUtil.GetIntValue(None, "SNRom_RingsBlacklisted", 0) == 1
        Return False    ; the player took them off it again
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_RingsBlacklisted", 1)
    Int i = 0
    While i < ours.Length
        SNRom_SABio.AddToBlacklist(ours[i])
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Ring: " + akWearer.GetDisplayName() + "'s SeverActions outfit would take the ring off, so our " + \
        ours.Length + " rings are now on SeverActions' equipment blacklist (removable there).")
    Return SNRom_SABio.OnBlacklist(first)
EndFunction

Function RingsBecomeWeddingRings(Actor akSpouse)
    { At the wedding, each of them comes away wearing one wedding ring of
      ours (the author, 2026-10-18 and 2026-10-26), worked out the same way for
      both: whoever gave whom an engagement ring, and whatever either of them
      is. Each wears their style: the slim set - the engagement ring of ours
      they wear, joined to its band, or the slim braided band when they wear
      none - or the wide plain band. In the metal chosen, else the engagement
      ring's, else gold. The planner's choices where a plan made them (Build
      B, wpm51); otherwise the slim set, which presumes nothing of anyone. }
    If akSpouse == None || _dashNatives < 22
        Return
    EndIf
    WeddingRingFor(akSpouse, akSpouse, True, _planTheirStyle, _planRingMetal)
    WeddingRingFor(Game.GetPlayer(), akSpouse, False, _planBandWide, _planBandMetal)
EndFunction

Function WeddingRingFor(Actor akWearer, Actor akSpouse, Bool abSpouseWears, Int aiStyle, Int aiMetal)
    { One of the two wedding rings (RingsBecomeWeddingRings). abSpouseWears:
      the spouse's ring, which the marriage record keeps as the one from the
      player; else the player's. Ring kinds: 0 engagement ring, 1 wedding ring
      (the engagement ring joined to its band), 2 braided band, 3 wide band.
      Once per marriage: someone already wearing one of our wedding rings from
      this marriage keeps it. }
    If akWearer == None
        Return
    EndIf
    Form recorded = SNRom_Native.MarriageRing(akSpouse, abSpouseWears)
    Int kind = SNRom_Native.RingKindOf(recorded)
    Bool held = recorded != None && akWearer.GetItemCount(recorded) > 0
    If held && kind >= 1
        Return
    EndIf
    Bool engaged = held && kind == 0
    Int metal = aiMetal
    If metal < 0
        metal = SNRom_Native.RingMetalOf(recorded)
    EndIf
    If metal < 0
        metal = 0
    EndIf
    ; THE USUAL RING (the author, 2026-11-03): with no style chosen - an
    ; elopement, or a plan that never said - a man wears the wide band and a
    ; woman the slim set. A plan's own reading (PlanRing) already applies it.
    Int style = aiStyle
    If style < 0
        style = 1
        If akWearer.GetActorBase().GetSex() == 1
            style = 0
        EndIf
    EndIf
    Form ring = None
    If style == 1
        ring = SNRom_Native.RingBand(metal, True)
    ElseIf engaged
        ring = SNRom_Native.RingWeddingOfMetal(metal)
    Else
        ring = SNRom_Native.RingBand(metal, False)
    EndIf
    If ring == None
        Return
    EndIf
    Actor player = Game.GetPlayer()
    ; THE BANDS THEY BROUGHT (the author, 2026-10-31: "the original design was
    ; for the couple to acquire their wedding bands before the ceremony ...
    ; the bride would carry the groom's ring until the ceremony, and the groom
    ; would carry the bride's ring"). The band that goes on - alone, or
    ; joined to the engagement ring - is the one the giver carries, else one
    ; the wearer already holds; only when neither has it is one made, so the
    ; wedding never fails for a band left at home, and never leaves a spare.
    Form band = SNRom_Native.RingBand(metal, style == 1)
    Actor giver = akSpouse
    If abSpouseWears
        giver = player
    EndIf
    Actor source = None
    If band != None && giver.GetItemCount(band) > 0
        source = giver
    ElseIf band != None && akWearer.GetItemCount(band) > 0
        source = akWearer
    EndIf
    If engaged && style != 1
        ; The engagement ring becomes the wedding ring: its band joined to it.
        akWearer.RemoveItem(recorded, 1, True)
    ElseIf engaged
        ; The wide band takes the finger; the engagement ring is kept.
        akWearer.UnequipItem(recorded, False, True)
    EndIf
    If source != None && ring == band
        If source != akWearer
            source.RemoveItem(band, 1, True, akWearer)
        EndIf
    ElseIf source != None
        source.RemoveItem(band, 1, True)    ; joined to the engagement ring
        akWearer.AddItem(ring, 1, True)
    Else
        akWearer.AddItem(ring, 1, True)
    EndIf
    String brought = "made for the wedding"
    If source == giver
        brought = "brought by " + giver.GetDisplayName()
    ElseIf source != None
        brought = "already " + akWearer.GetDisplayName() + "'s"
    EndIf
    ; Whose band it was (wpm70).
    Diag(LOG_INFO(), "Ring: " + ring.GetName() + " for " + akWearer.GetDisplayName() + ", its band " + brought + ".")
    ; Her outfits keep the wedding ring on, not the engagement ring (wpm70).
    If engaged && akWearer != player && SeverActionsPresent()
        Int outfits = SNRom_SABio.ReplaceInOutfits(akWearer, recorded, ring)
        If outfits > 0
            Diag(LOG_INFO(), "Ring: " + ring.GetName() + " takes " + recorded.GetName() + "'s place in " + outfits + \
                " of " + akWearer.GetDisplayName() + "'s SeverActions outfits.")
        EndIf
    EndIf
    SNRom_Native.SetMarriageRing(akSpouse, abSpouseWears, ring)
    String who = akSpouse.GetDisplayName()
    If abSpouseWears
        Diag(LOG_INFO(), "Ring: " + who + " wears " + ring.GetName() + ".")
    Else
        Debug.Notification(Tr("ring.band", "{0} put {1} on your finger.", who, ring.GetName()))
        SkyrimNetApi.RegisterPersistentEvent(who + " put a wedding ring on " + player.GetDisplayName() + \
            "'s finger.", akSpouse, player)
        Diag(LOG_INFO(), "Ring: " + who + " gave the player " + ring.GetName() + ".")
    EndIf
    WearAndName(akWearer, ring)
EndFunction

Function GiveEngagementRing(Actor akActor)
    { Action GiveEngagementRing: they give the player a ring. One they carry and
      are not wearing, or the placeholder, had made for the purpose. }
    If MarriageStandsAside()
        Return
    EndIf
    If akActor == None || !_ready || _dashNatives < 16 || OurMarriage(akActor) != MARRIAGE_ENGAGED()
        Return
    EndIf
    If SNRom_Native.MarriageRing(akActor, False) != None
        Diag(LOG_INFO(), "Ring: " + akActor.GetDisplayName() + " has already given the player a ring.")
        Return
    EndIf
    Form ring = None
    Form[] carried = SNRom_Native.RingsCarried(akActor)
    Int i = 0
    While i < carried.Length && ring == None
        If !akActor.IsEquipped(carried[i])
            ring = carried[i]
        EndIf
        i += 1
    EndWhile
    If ring == None
        ring = PlaceholderRing()
        If ring == None
            Return
        EndIf
        akActor.AddItem(ring, 1, True)
    EndIf
    Actor player = Game.GetPlayer()
    akActor.RemoveItem(ring, 1, True, player)
    SNRom_Native.SetMarriageRing(akActor, False, ring)
    Debug.Notification(Tr("ring.received", "{0} gave you {1}.", akActor.GetDisplayName(), ring.GetName()))
    SkyrimNetApi.RegisterPersistentEvent(akActor.GetDisplayName() + " gave " + player.GetDisplayName() + \
        " an engagement ring: " + ring.GetName() + ".", akActor, player)
EndFunction

Function AcceptEngagementRing(Actor akActor, String asRing)
    { Action AcceptEngagementRing: the player offers them a ring. The one the
      player named, once confirmed; otherwise the player chooses in the gift
      menu, filtered to rings, which lists every one they carry however many
      (a message box shows only what fits). Then it is theirs, and they put
      it on. }
    If MarriageStandsAside()
        Return
    EndIf
    If akActor == None || !_ready || _dashNatives < 16 || OurMarriage(akActor) != MARRIAGE_ENGAGED()
        Return
    EndIf
    Actor player = Game.GetPlayer()
    String who = akActor.GetDisplayName()
    ; THEY ALREADY HOLD THE PLAYER'S RING: the model can take this action again
    ; (Hroki, 2026-10-18: once for the ring, again for "diamond ring"), and a
    ; second gift menu helps no one. Put it on if it is off; nothing more.
    Form given = SNRom_Native.MarriageRing(akActor, True)
    If given != None && akActor.GetItemCount(given) > 0
        If !akActor.IsEquipped(given)
            WearAndName(akActor, given)
        EndIf
        Return
    EndIf
    If SNRom_Native.RingsCarried(player).Length == 0
        Debug.Notification(Tr("ring.none", "You have no ring to give."))
        Return
    EndIf
    Form ring = None
    If asRing != ""
        ring = SNRom_Native.RingNamed(player, asRing)
    EndIf
    If ring != None
        Int answer = SNRom_Choice.AskNow(Tr("ring.give.body", "Give {0} your {1}?", who, ring.GetName()), \
            Tr("ring.give.accept", "Give it"), Tr("ring.give.decline", "Choose another"), "",             60.0, SNRom_Choice.ANSWER_ACCEPT(), 30.0)
        If answer == SNRom_Choice.ANSWER_ACCEPT()
            player.RemoveItem(ring, 1, True, akActor)
        ElseIf answer == SNRom_Choice.ANSWER_DECLINE()
            ring = None
        Else
            Return
        EndIf
    EndIf
    If ring == None
        ; THE GIFT MENU MOVES THE ITEM ITSELF, so what was chosen is read back
        ; as the ring that left the player's inventory. No favor points: this
        ; is not a bribe.
        SNRom_Native.SnapshotRings(player)
        akActor.ShowGiftMenu(True, SNRom_Native.RingGiftFilter(), False, False)
        ring = SNRom_Native.RingGivenSince(player)
        If ring == None
            Diag(LOG_INFO(), "Ring: the gift menu closed with no ring given to " + who + ".")
            Return
        EndIf
    EndIf
    SNRom_Native.SetMarriageRing(akActor, True, ring)
    WearAndName(akActor, ring)
    SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " gave " + who + " an engagement ring: " + \
        ring.GetName() + ".", player, akActor)
    Diag(LOG_INFO(), "Ring: the player gave " + who + " " + ring.GetName() + ".")
EndFunction

Function BlessUnion(Actor akOfficiant, String asBetrothed)
    { Action BlessUnion (MarriageBless): a priest, priestess or jarl agrees to
      marry the player to their betrothed, here and now. THE WEDDING IS SPOKEN
      AND DIRECTED (the author, 2026-10-20): this begins it, and the DLL runs
      the rest as a fixed script that moves on when it hears the right person
      speak (native/src/Ceremony.h): the officiant's opening, the player's
      vows, the betrothed's, each "do you take...", the pronouncement. Nothing
      is asked in a box; only the pronouncement records the marriage
      (OnCeremonyMarried). }
    If MarriageStandsAside()
        Return
    EndIf
    If akOfficiant == None || !_ready || _dashNatives < 23
        Return
    EndIf
    String priest = akOfficiant.GetDisplayName()
    If !SNRom_Native.CanBless(akOfficiant)
        Diag(LOG_WARN(), "Ceremony: " + priest + " offered to marry the player, but nobody engaged to them is " + \
            "here, or Mara has not granted another marriage. Not begun.")
        Return
    EndIf
    ; The one named, else the one engaged to the player who is nearest.
    Actor[] here = SNRom_Native.BetrothedNear()
    Actor player = Game.GetPlayer()
    Actor betrothed = None
    Float nearest = 1000000.0
    Int i = 0
    While i < here.Length
        If here[i] != akOfficiant
            If asBetrothed != "" && StringUtil.Find(here[i].GetDisplayName(), asBetrothed) >= 0
                betrothed = here[i]
                nearest = -1.0
            ElseIf nearest >= 0.0 && here[i].GetDistance(player) < nearest
                betrothed = here[i]
                nearest = here[i].GetDistance(player)
            EndIf
        EndIf
        i += 1
    EndWhile
    If betrothed == None
        Return
    EndIf
    ; THEIR OWN WEDDING, ON ITS DAY (wpm67): the officiant who agreed to it,
    ; offering to begin again after it stopped short, begins the planned one,
    ; with its parts, places and rings.
    If _dashNatives >= 34 && SNRom_Native.PlanToday(betrothed) && SNRom_Native.PlanOfficiant(betrothed) == akOfficiant
        Diag(LOG_INFO(), "Ceremony: " + priest + " begins the planned wedding again.")
        Bool underWay = SNRom_Native.CeremonyBetrothed() != None
        BeginPlannedWedding(betrothed)
        If !underWay && SNRom_Native.CeremonyBetrothed() == betrothed
            WeddingBegun(akOfficiant, betrothed)
        EndIf
        Return
    EndIf
    If !SNRom_Native.CeremonyBegin(akOfficiant, betrothed, VariantName())
        Diag(LOG_WARN(), "Ceremony: " + priest + " offered to begin, but a wedding is already under way, or " + \
            "SkyrimNet's dialogue events are missing (see SkyrimNetRelationships.log).")
        Return
    EndIf
    ReleaseWeddingHold()
    HoldForWedding(akOfficiant, betrothed)
    WeddingBegun(akOfficiant, betrothed)
    Diag(LOG_INFO(), "Ceremony: " + priest + " begins to marry the player to " + betrothed.GetDisplayName() + ".")
EndFunction

Function WeddingBegun(Actor akOfficiant, Actor akBetrothed)
    { Told once it has begun (wpm158), and never for an offer that came to
      nothing. }
    SkyrimNetApi.RegisterPersistentEvent(akOfficiant.GetDisplayName() + " began to marry " + \
        Game.GetPlayer().GetDisplayName() + " and " + akBetrothed.GetDisplayName() + ".", akOfficiant, Game.GetPlayer())
EndFunction

; THE TWO AT THE ALTAR STAY THERE (SkyrimNet beta 28's package holds; the
; author, 2026-10-24, wpm30). For the length of the wedding SkyrimNet applies
; none of the officiant's or the betrothed's packages - following the player,
; walking to someone to talk - so nobody wanders off mid-vow. A hold survives
; a save, and a wedding never does (Ceremony::Reset), so the two held are kept
; here and released on the next load too.
Actor _weddingHeldA
Actor _weddingHeldB

String Function WeddingHolder() Global
    Return "Relationships"
EndFunction

Function HoldForWedding(Actor akOfficiant, Actor akBetrothed, Actor[] akPlaced = None)
    { akPlaced: those walking to their places (GoToPlace), who stand still
      when they get there (OnWeddingInPlace) rather than where they are. }
    _weddingHeldA = akOfficiant
    _weddingHeldB = akBetrothed
    If !(akPlaced.Length > 0 && akPlaced.Find(akOfficiant) >= 0)
        StandToWatch(akOfficiant)
    EndIf
    ; The betrothed too (seen in play, wpm59): not held, Olfina walked on
    ; about her day, and the wedding ended as if she had left.
    If !(akPlaced.Length > 0 && akPlaced.Find(akBetrothed) >= 0)
        StandToWatch(akBetrothed)
    EndIf
    Int a = SkyrimNetApi.HoldPackages(akOfficiant, WeddingHolder())
    Int b = SkyrimNetApi.HoldPackages(akBetrothed, WeddingHolder())
    Diag(LOG_INFO(), "Ceremony: SkyrimNet's packages held for the wedding (" + a + " and " + b + " rows).")
EndFunction

; ---- THE WEDDING PLAN (2.5, Build B, M4p, M4o, M4w; WeddingPlan.h) ---------
;
; Everything planned by talking, each part an action taken when it is agreed,
; over as many conversations as it takes. The plan lives in the DLL (in the
; co-save); these carry out what the actions agree. The planner's choices of
; rings, read at the wedding:
Int _planRingMetal = -1
Int _planBandMetal = -1
Int _planBandWide = -1      ; the player's ring's style: 0 slim, 1 wide
Int _planTheirStyle = -1    ; the betrothed's (wpm51)

Bool Function MarriageStandsAside() Global
    { WHO RUNS MARRIAGE (the author, 2026-10-25). MARAS, only while it is
      installed and its marriages have not been imported: then every marriage
      feature of ours stands aside, and the player is invited to import
      (Playthrough repairs). Once imported, Relationships runs marriage even
      with MARAS still installed, and MARAS is silenced (SilenceMaras).

      AND MARAS IS NO LONGER A SOURCE OF FACTS (the author, 2026-11-02:
      "remove MARAS from everything that Relationships owns"). Every read of
      MARAS's record - married, engaged, spouse counts, the dashboard's
      batch - asks this, not MarasPresent, so after the import only our
      record speaks. GLOBAL for those readers, which are. }
    Return MarasPresent() && StorageUtil.GetIntValue(None, "SNRom_MarasImported", 0) != 1
EndFunction

Event OnSilenceMarasLater(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SilenceMaras again after MARAS's own load handler has registered its
      actions: twenty seconds in, and a minute in. }
    Utility.WaitMenuMode(20.0)
    If MarasPresent() && !MarriageStandsAside()
        SilenceMaras()
    EndIf
    Utility.WaitMenuMode(40.0)
    If MarasPresent() && !MarriageStandsAside()
        SilenceMaras()
    EndIf
EndEvent

Function SilenceMaras()
    { MARAS IS STILL INSTALLED, BUT ITS MARRIAGES ARE OURS NOW (the author,
      2026-10-25: "effectively disable MARAS as much as possible"). Its
      SkyrimNet actions are taken out of the action library for the session,
      so its proposals, engagements and divorces are never offered (the
      names as it registers them, for 0.x and 2.0); its proposals are closed
      on everyone we know (MaintainProposalGate); and an engagement it makes
      anyway is reversed (OnMarasStatusChanged). Removing MARAS is still the
      clean end of it. }
    String[] names = new String[10]
    names[0] = "ACCEPTMARRIAGEPROPOSAL"
    names[1] = "CANCELWEDDINGENGAGEMENT"
    names[2] = "INITIATEDIVORCE"
    names[3] = "AFFECTIONESTRANGEDDIVORCERESOLUTION"
    names[4] = "ProposeEngagement"
    names[5] = "ConsiderEngagementProposal"
    names[6] = "CallOffEngagement"
    names[7] = "Divorce"
    names[8] = "PROPOSEENGAGEMENT"
    names[9] = "CALLOFFENGAGEMENT"
    Int removed = 0
    Int i = 0
    While i < names.Length
        If SkyrimNetApi.IsActionRegistered(names[i]) && SkyrimNetApi.UnregisterAction(names[i]) == 0
            removed += 1
        EndIf
        i += 1
    EndWhile
    If removed > 0
        Diag(LOG_INFO(), "MARAS is installed, but its marriages were imported, so Relationships runs marriage: " + \
            removed + " of MARAS's marriage actions set aside. Removing MARAS is the clean end of it.")
    EndIf
EndFunction

Function StandAsideForMaras()
    { Bootstrap, with MARAS installed: our marriage and wedding actions are
      taken out of SkyrimNet's action library for the session, so they are
      never offered beside MARAS's own (a reload of actions from disk brings
      them back, and each refuses when it runs). The DLL marks no officiants
      or planners either (Officiant::MarkAll). }
    String[] names = new String[21]
    names[0] = "MarriageAgree"
    names[1] = "MarriageDecline"
    names[2] = "MarriageGiveRing"
    names[3] = "MarriageAcceptRing"
    names[4] = "MarriageEndEngagement"
    names[5] = "MarriageBless"
    names[6] = "MarriageColdFeet"
    names[7] = "WeddingHirePlanner"
    names[8] = "WeddingSetDay"
    names[9] = "WeddingSetPlace"
    names[10] = "WeddingOfficiate"
    names[11] = "WeddingChooseOfficiant"
    names[12] = "WeddingGuests"
    names[13] = "WeddingCeremony"
    names[14] = "WeddingRings"
    names[15] = "WeddingOutfit"
    names[16] = "WeddingPostpone"
    names[17] = "Marriage"
    names[18] = "Wedding"
    names[19] = "WeddingMark"
    names[20] = "WeddingSides"
    Int removed = 0
    Int i = 0
    While i < names.Length
        If SkyrimNetApi.IsActionRegistered(names[i]) && SkyrimNetApi.UnregisterAction(names[i]) == 0
            removed += 1
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "MARAS runs marriage until its marriages are imported: " + removed + " of our marriage actions " + \
        "set aside. To have Relationships run marriage, import MARAS's marriages from the dashboard's Playthrough " + \
        "repairs, then restart the game.")
EndFunction

Book Function PlannerBook() Global
    { The wedding planner's book (Build B): what can be chosen for a wedding,
      and from what. Given when a planner is hired. }
    Return Game.GetFormFromFile(0x00000D88, OurPlugin()) as Book
EndFunction

Function ChooseWeddingOfficiant(Actor akSpeaker, String asFor, String asOfficiant)
    { Action WeddingChooseOfficiant: the planner (or the betrothed) chooses who
      will marry them, from every priest, priestess and jarl (the author,
      2026-10-25: assumed willing, and they travel to the wedding on the day,
      jarls too). Anyone may still be asked in person (WeddingOfficiate). }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, False)
        Return
    EndIf
    Actor officiant = SNRom_Native.OfficiantNamed(asOfficiant)
    If officiant == None
        Diag(LOG_INFO(), "Wedding plan: no priest, priestess or jarl called '" + asOfficiant + "' was found.")
        Return
    EndIf
    If officiant == betrothed
        Return
    EndIf
    If SNRom_Native.PlanSetOfficiant(betrothed, officiant)
        Actor player = Game.GetPlayer()
        SkyrimNetApi.RegisterPersistentEvent(officiant.GetDisplayName() + " will marry " + player.GetDisplayName() + \
            " and " + betrothed.GetDisplayName() + " at their wedding.", officiant, player)
        PlanNoted(betrothed, officiant.GetDisplayName() + " chosen to marry them.")
    EndIf
EndFunction

Actor[] _weddingWatchers

; ---- HELD FROM SEVERACTIONS (2.7, W1; native/src/SAHold.h) ------------------
;
; While we move someone for a wedding, SeverActions 4.9.2+ leaves their AI
; alone: no reset, no schedule, no wait or sandbox of its own, no follower
; upkeep. Each reason is held and let go where the wedding takes and releases
; them; SeverActions lets go at the last, and a companion who was waiting is
; waiting again. Reasons: 1 on their way, 2 at the reception, 4 at the
; wedding, 8 brought along.
Bool Function WeddingHoldSA(Actor akWho, Int aiWhy)
    If akWho == None || _dashNatives < 44
        Return False
    EndIf
    Return SNRom_Native.WeddingSAHold(akWho, aiWhy)
EndFunction

Function WeddingUnholdSA(Actor akWho, Int aiWhy)
    If akWho != None && _dashNatives >= 44
        SNRom_Native.WeddingSAUnhold(akWho, aiWhy)
    EndIf
EndFunction

Function StandToWatch(Actor akWho, Actor akLookAt = None)
    { STAYING FOR THE CEREMONY (the author, 2026-10-25): the officiant and the
      guests keep their places and watch the couple until it is over, then are
      released (ReleaseWeddingHold). Kept here, so a load releases them too.
      They look at akLookAt, the player when None. }
    If akWho == None || akWho.IsDead() || akWho == Game.GetPlayer()
        Return
    EndIf
    If _weddingWatchers.Length == 0
        _weddingWatchers = new Actor[48]
    EndIf
    If akLookAt == None
        akLookAt = Game.GetPlayer()
    EndIf
    Int i = 0
    While i < _weddingWatchers.Length
        If _weddingWatchers[i] == akWho
            Return
        ElseIf _weddingWatchers[i] == None
            _weddingWatchers[i] = akWho
            WeddingHoldSA(akWho, 4)
            akWho.SetDontMove(True)
            akWho.SetLookAt(akLookAt)
            Return
        EndIf
        i += 1
    EndWhile
EndFunction

; ---- EACH TO THEIR PLACE (wpm65; WeddingPlan.h, TakePlaces) -----------------
;
; When it begins, everyone who came walks to their own place and stands still
; there, facing the couple (the author, 2026-10-30). The walk is a PapyrusUtil
; package override, not a SkyrimNet package: SkyrimNet's hold on the officiant
; and the betrothed (HoldForWedding) stops every package it applies, ours too,
; but never an ActorUtil override.
Actor[] _weddingPlaced

Package Function WeddingPlacePackage()
    Return Game.GetFormFromFile(0x00000D8E, OurPlugin()) as Package
EndFunction

Function GoToPlace(Actor akWho)
    Package walk = WeddingPlacePackage()
    If akWho == None || walk == None
        Return
    EndIf
    If _weddingPlaced.Length == 0
        _weddingPlaced = new Actor[64]
    EndIf
    Int i = _weddingPlaced.Find(None)
    If i < 0 || _weddingPlaced.Find(akWho) >= 0
        Return
    EndIf
    _weddingPlaced[i] = akWho
    WeddingHoldSA(akWho, 4)
    ; HELD, AS THE TWO AT THE ALTAR ARE (seen in play, wpm65): the guests'
    ; SkyrimNet sandbox outranked the walk, and some sandboxed on through the
    ; vows. The hold stops it (and any walk to talk); the override walks on.
    SkyrimNetApi.HoldPackages(akWho, WeddingHolder())
    ActorUtil.AddPackageOverride(akWho, walk, 100, 1)
    akWho.EvaluatePackage()
EndFunction

Event OnWeddingInPlace(String asEventName, String asRole, Float afUnused, Form akSender)
    { SNRom_WeddingInPlace: akSender is in their place (or as near as they
      could come), turned to the couple: there they stay. The betrothed's
      guests look at the betrothed; everyone else at the player. }
    Actor who = akSender as Actor
    If who == None
        Return
    EndIf
    Actor lookAt = None
    If asRole == "theirs"
        lookAt = SNRom_Native.CeremonyBetrothed()
    EndIf
    StandToWatch(who, lookAt)
EndEvent

Actor[] _weddingBrought

Function BringToWatch(Actor akWho)
    { One brought in when it began: they walk up by following the player,
      which ends with the wedding (ReleaseWatchers). }
    If _weddingBrought.Length == 0
        _weddingBrought = new Actor[48]
    EndIf
    Int i = _weddingBrought.Find(None)
    If i >= 0 && _weddingBrought.Find(akWho) < 0
        _weddingBrought[i] = akWho
        ; A trip still under way (or waiting somewhere else) would pull them
        ; back: called off first, by whichever mod took them there.
        Int cancelled = -1
        If StorageUtil.GetIntValue(akWho, "SNRom_SentBy", 0) == SENT_BY_INTELENGINE()
            String cancelName = "CancelCurrentTask"
            If !SkyrimNetApi.IsActionRegistered(cancelName)
                cancelName = "Intel_CancelCurrentTask"
            EndIf
            cancelled = SkyrimNetApi.ExecuteAction(cancelName, akWho, "{}")
        ElseIf SkyrimNetApi.IsActionRegistered("CancelTravel")
            cancelled = SkyrimNetApi.ExecuteAction("CancelTravel", akWho, "{\"restoreFollower\":true}")
        EndIf
        StorageUtil.UnsetIntValue(akWho, "SNRom_SentBy")
        WeddingHoldSA(akWho, 8)
        Int rc = SkyrimNetApi.RegisterPackageEx(akWho, "FollowPlayer", -1, False, WeddingHolder(), "At the wedding", False)
        Diag(LOG_INFO(), "Ceremony: " + akWho.GetDisplayName() + " brought in (trip called off rc " + cancelled + \
            ", following rc " + rc + ").")
    EndIf
EndFunction

Function ReleaseWatchers()
    ; Array variables never assigned are checked by Length: comparing one to
    ; None fails at load ("Cannot cast from None to Actor[]").
    StopApplause()
    Int b = 0
    While b < _weddingBrought.Length
        If _weddingBrought[b] != None
            SkyrimNetApi.UnregisterPackageEx(_weddingBrought[b], "FollowPlayer", WeddingHolder())
            WeddingUnholdSA(_weddingBrought[b], 8)
            _weddingBrought[b] = None
        EndIf
        b += 1
    EndWhile
    Package walk = WeddingPlacePackage()
    Int p = 0
    While p < _weddingPlaced.Length
        If _weddingPlaced[p] != None
            If walk != None
                ActorUtil.RemovePackageOverride(_weddingPlaced[p], walk)
            EndIf
            SkyrimNetApi.ReleaseHeldPackages(_weddingPlaced[p], WeddingHolder())
            WeddingUnholdSA(_weddingPlaced[p], 4)
            _weddingPlaced[p].EvaluatePackage()
            _weddingPlaced[p] = None
        EndIf
        p += 1
    EndWhile
    If _dashNatives >= 33
        SNRom_Native.WeddingPlacesClear()
    EndIf
    Int i = 0
    While i < _weddingWatchers.Length
        Actor who = _weddingWatchers[i]
        If who != None
            who.SetDontMove(False)
            who.ClearLookAt()
            WeddingUnholdSA(who, 4)
            _weddingWatchers[i] = None
        EndIf
        i += 1
    EndWhile
EndFunction

; ---- EACH TO THEIR MARK (wpm61; WeddingPlan.h) ------------------------------
;
; Everyone who sets out for the wedding takes one of our packages to their
; mark (SNRom_Integration.esl: SNRom_WeddingStand for the officiant and the
; betrothed, SNRom_WeddingGather* for the guests), applied by SkyrimNet for
; us. The DLL links each one to their mark and says when they leave; they are
; let go when the wedding is over, or when the day will not come.
Actor[] _weddingGoers
String[] _weddingGoerPackages

Event OnWeddingGo(String asEventName, String asPackage, Float afLeadHours, Form akSender)
    { SNRom_WeddingGo: akSender sets out for their mark, taking asPackage. }
    Actor who = akSender as Actor
    If who == None || who.IsDead() || asPackage == ""
        Return
    EndIf
    If _weddingGoers.Length == 0
        _weddingGoers = new Actor[64]
        _weddingGoerPackages = new String[64]
    EndIf
    Int i = _weddingGoers.Find(who)
    If i >= 0 && _weddingGoerPackages[i] != asPackage
        SkyrimNetApi.UnregisterPackageEx(who, _weddingGoerPackages[i], WeddingHolder())
    ElseIf i < 0
        i = _weddingGoers.Find(None)
    EndIf
    If i < 0
        Diag(LOG_INFO(), "Wedding: no room to send " + who.GetDisplayName() + "; 64 are already on their way.")
        Return
    EndIf
    _weddingGoers[i] = who
    _weddingGoerPackages[i] = asPackage
    ; HELD FROM SEVERACTIONS (2.7, W1): on their way (1), or staying for the
    ; reception (2), which ends the way there. Held, SeverActions takes its
    ; own wait off them itself and puts it back when the wedding is over.
    Bool held = False
    If afLeadHours > 0.0
        held = WeddingHoldSA(who, 1)
    Else
        held = WeddingHoldSA(who, 2)
        WeddingUnholdSA(who, 1)
    EndIf
    ; A COMPANION LEFT WAITING (seen in play, wpm97): SeverActions' wait
    ; outranks ours, so Ysolda, set to wait, sandboxed in the market through
    ; her own wedding until the player removed it. Ended here as the Package
    ; Manager's Remove ends it; SeverActions hears that and lets her go.
    ; Only when SeverActions could not hold them (older than 4.9.2, or it
    ; refused): this ends the wait for good, where the hold gives it back.
    Int waits = 0
    If held
        ; nothing to end
    ElseIf SkyrimNetApi.HasPackage(who, "SeverActions_LeisureSandbox") == 1
        SkyrimNetApi.UnregisterPackage(who, "SeverActions_LeisureSandbox")
        waits += 1
    EndIf
    If !held && SkyrimNetApi.HasPackage(who, "SeverActions_WaitPackage") == 1
        SkyrimNetApi.UnregisterPackage(who, "SeverActions_WaitPackage")
        waits += 1
    EndIf
    If waits > 0
        Diag(LOG_INFO(), "Wedding: " + who.GetDisplayName() + " was waiting for you; the wait is over, so they can go.")
    EndIf
    Int rc = SkyrimNetApi.RegisterPackageEx(who, asPackage, -1, True, WeddingHolder(), "Going to the wedding", False)
    ; rc 1 applied, 2 stored while held, 0 failed (wpm61).
    If afLeadHours > 0.0
        Diag(LOG_INFO(), "Wedding: " + who.GetDisplayName() + " is on their way (" + asPackage + ", " + afLeadHours + \
            " h before the hour, rc " + rc + ", SeverActions hold " + held + ").")
    Else
        Diag(LOG_INFO(), "Wedding: " + who.GetDisplayName() + " stays for the reception (" + asPackage + ", rc " + rc + \
            ", SeverActions hold " + held + ").")
    EndIf
EndEvent

Event OnWeddingRecall(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_WeddingRecall: the day will not come after all (lapsed, missed, the
      engagement over). }
    ReleaseWeddingGoers()
EndEvent

Function ReleaseWeddingGoers()
    Int n = 0
    Int i = 0
    While i < _weddingGoers.Length
        If _weddingGoers[i] != None
            ReleaseWeddingGoerAt(i)
            n += 1
        EndIf
        i += 1
    EndWhile
    If n > 0
        Diag(LOG_INFO(), "Wedding: the " + n + " who set out for it let go.")
    EndIf
EndFunction

Function ReleaseWeddingGoer(Actor akWho)
    If akWho != None && _weddingGoers.Length > 0
        Int i = _weddingGoers.Find(akWho)
        If i >= 0
            ReleaseWeddingGoerAt(i)
        EndIf
    EndIf
EndFunction

Function ReleaseWeddingGoerAt(Int aiAt)
    Actor who = _weddingGoers[aiAt]
    SkyrimNetApi.UnregisterPackageEx(who, _weddingGoerPackages[aiAt], WeddingHolder())
    WeddingUnholdSA(who, 3)
    If _dashNatives >= 32
        SNRom_Native.WeddingLetGo(who)
    EndIf
    _weddingGoers[aiAt] = None
    _weddingGoerPackages[aiAt] = ""
EndFunction

Actor Function PlanTarget(Actor akSpeaker, String asFor)
    { Whose wedding a planning action is about: the speaker's own when they are
      engaged to the player; else the betrothed named, or the only one. None
      without natives v28. }
    If MarriageStandsAside()
        Return None
    EndIf
    If _dashNatives < 28
        Return None
    EndIf
    If akSpeaker != None && OurMarriage(akSpeaker) == MARRIAGE_ENGAGED()
        Return akSpeaker
    EndIf
    Return SNRom_Native.BetrothedNamed(asFor)
EndFunction

Bool Function MayPlan(Actor akSpeaker, Actor akBetrothed, Bool abOfficiantToo)
    { Whose plan this is to change: the betrothed's own, and the planner hired
      for it; with abOfficiantToo, the officiant who agreed to marry them (the
      day and the place are agreed with the officiant, spec 5.3). A planner
      not hired, or anyone else, plans nothing. }
    If akSpeaker == None || akSpeaker == akBetrothed
        Return True
    EndIf
    If SNRom_Native.PlanPlanner(akBetrothed) == akSpeaker
        Return True
    EndIf
    If abOfficiantToo && SNRom_Native.PlanOfficiant(akBetrothed) == akSpeaker
        Return True
    EndIf
    Diag(LOG_INFO(), "Wedding plan: " + akSpeaker.GetDisplayName() + " is not planning " +         akBetrothed.GetDisplayName() + "'s wedding (not hired, and not the one marrying them); nothing planned.")
    Return False
EndFunction

Function PlanNoted(Actor akBetrothed, String asWhat)
    { One part of the plan agreed: logged, and the dashboard and the read API
      told. The prompts read the plan as it stands, so nothing is kept as an
      event that a later change would make untrue. }
    String how = ""
    If _planHeard
        how = " (heard)"
    ElseIf _planByHand
        how = " (by hand)"
    EndIf
    Diag(LOG_INFO(), "Wedding plan for " + akBetrothed.GetDisplayName() + ": " + asWhat + how + \
        " Still open: [" + SNRom_Native.PlanOpen(akBetrothed) + "].")
    ApiTouch(akBetrothed)
EndFunction

Function PlanSaid(Actor akSpeaker, Actor akBetrothed, String asKey, String asDid)
    { A part of the plan, settled in conversation, told for a little while to
      those near, and only once it is in the plan (2.8, wpm158): the actions
      used to say it themselves, whether anything was recorded or not. Short-
      lived, as theirs was, since the plan may change and the prompts read it
      as it stands. asDid ends where the wedding is named. Silent for what the
      judge heard and for the dashboard, as before.

      THE SENTENCE IS BOTH THE DESCRIPTION AND THE DATA: SkyrimNet prints the
      data, and an event without any prints as nothing. }
    If _planHeard || _planByHand || akBetrothed == None
        Return
    EndIf
    Actor speaker = akSpeaker
    String wedding = "their wedding"
    If speaker == None
        speaker = akBetrothed
    ElseIf speaker != akBetrothed
        wedding = Game.GetPlayer().GetDisplayName() + "'s wedding to " + akBetrothed.GetDisplayName()
    EndIf
    String told = speaker.GetDisplayName() + " and " + Game.GetPlayer().GetDisplayName() + " " + asDid + " " + wedding + "."
    SkyrimNetApi.RegisterShortLivedEvent("snrom_plan_" + asKey + "_" + akBetrothed.GetFormID(), "custom_action", \
        told, told, 120000, speaker, Game.GetPlayer())
EndFunction

Bool _planHeard = False     ; recording what the judge heard (OnPlanHeard)
Bool _planByHand = False    ; recording an edit from the dashboard (EditWeddingPlanByHand)

String Function EditWeddingPlanByHand(Actor akBetrothed, Int[] aiArgs, String asText)
    { THE PLAN BY HAND (wpm85; the author, 2026-11-03: "allowing the user to
      edit the wedding plan in the UI as a last resort. I think there's always
      going to be some risk that the right actions don't get taken"). One
      change from the betrothed's page, made as the betrothed would make it -
      through the same functions the Wedding actions call, so the same rules
      hold and the same notes are kept - and logged "(by hand)".

      aiArgs[0] is what changes; the rest and asText its value:
        1  the day: aiArgs[1] days from today, aiArgs[2] the hour (-1 keeps it)
        2  the place, asText
        3  what the place is by, asText
        4  who marries them, asText (a priest, priestess or jarl, by name)
        5  invite asText (names, separated by commas); aiArgs[1] their side:
           0 the betrothed's, 1 the player's, 2 both, -1 not known
        6  take asText off the guest list
        7  one guest's side: asText the guest, aiArgs[1] as for 5
        8  the ceremony's parts: aiArgs[1] the bits (1 address, 2 reading,
           4 rings, 8 kiss)
        9  the rings: aiArgs[1..4] the player's style and metal, then theirs
           (style 0 slim, 1 wide; metal 0 gold, 1 silver, 2 ebony; -1 keeps)
        10 the day put off (the rest kept)
        11 what they wear now, kept for the wedding
        12 (v38) the place right where the player stands; asText its name, or
           empty for one from the nearest place on the map
        13 (v38) a mark where the player stands: aiArgs[1] 0 the officiant,
           1 the player, 2 the betrothed's guests, 3 the player's guests,
           4 the betrothed }
    If akBetrothed == None || _dashNatives < 37 || OurMarriage(akBetrothed) != MARRIAGE_ENGAGED()
        Return Tr("plan.edit.notEngaged", "There is no wedding to plan with them.")
    EndIf
    String whoName = akBetrothed.GetDisplayName()
    String playerName = Game.GetPlayer().GetDisplayName()
    Int what = aiArgs[0]
    String text = SNRom_Decorators.Trim(asText)
    String answer = Tr("plan.edit.done", "The wedding plan is changed.")
    _planByHand = True
    If what == 1 && aiArgs.Length >= 3
        If SNRom_Native.PlanSetDayAt(akBetrothed, aiArgs[1], aiArgs[2])
            PlanNoted(akBetrothed, "the day set: " + aiArgs[1] + " days from today, hour " + aiArgs[2] + ".")
        EndIf
    ElseIf what == 2 || what == 3
        If text == "" && what == 2
            answer = Tr("plan.edit.needPlace", "Write where the wedding is to be.")
        ElseIf what == 2
            PlanWeddingPlace(akBetrothed, "", text, "")
        Else
            PlanWeddingPlace(akBetrothed, "", "", text)
        EndIf
    ElseIf what == 4
        If SNRom_Native.OfficiantNamed(text) == None
            answer = Tr("plan.edit.noOfficiant", "No priest, priestess or jarl called {0} was found.", text)
        Else
            ChooseWeddingOfficiant(akBetrothed, "", text)
        EndIf
    ElseIf what == 5 && text != ""
        PlanWeddingGuests(akBetrothed, "", text, "", SideWord(akBetrothed, aiArgs, playerName))
    ElseIf what == 6 && text != ""
        PlanWeddingGuests(akBetrothed, "", "", text, "")
    ElseIf what == 7 && text != "" && aiArgs.Length >= 2
        If aiArgs[1] == 0
            PlanWeddingSides(akBetrothed, "", text, "", "")
        ElseIf aiArgs[1] == 1
            PlanWeddingSides(akBetrothed, "", "", text, "")
        ElseIf aiArgs[1] == 2
            PlanWeddingSides(akBetrothed, "", "", "", text)
        EndIf
    ElseIf what == 8 && aiArgs.Length >= 2
        If SNRom_Native.PlanSetParts(akBetrothed, aiArgs[1])
            PlanNoted(akBetrothed, "the ceremony's parts set (" + aiArgs[1] + ").")
        EndIf
    ElseIf what == 9 && aiArgs.Length >= 5
        If SNRom_Native.PlanSetRings(akBetrothed, aiArgs[1], aiArgs[2], aiArgs[3], aiArgs[4])
            PlanNoted(akBetrothed, "the rings chosen: the player's style " + aiArgs[1] + " metal " + aiArgs[2] + \
                ", theirs style " + aiArgs[3] + " metal " + aiArgs[4] + ".")
        EndIf
    ElseIf what == 10
        PostponeWedding(akBetrothed, "")
    ElseIf what == 11
        SaveWeddingOutfit(akBetrothed)
    ElseIf what == 12 && _dashNatives >= 38
        If SNRom_Native.PlanPlaceHere(akBetrothed, text, True) == 1
            PlanNoted(akBetrothed, "the place set: right here, '" + SNRom_Native.PlanPlace(akBetrothed) + "', by '" + \
                SNRom_Native.PlanNear(akBetrothed) + "'.")
        Else
            answer = Tr("plan.edit.unknown", "That change could not be made.")
        EndIf
    ElseIf what == 13 && aiArgs.Length >= 2 && _dashNatives >= 38
        If aiArgs[1] == 0
            PlanWeddingMark(akBetrothed, "", "officiant", "")
        ElseIf aiArgs[1] == 1
            PlanWeddingMark(akBetrothed, "", "player", "")
        ElseIf aiArgs[1] == 2
            PlanWeddingMark(akBetrothed, "", "guests", whoName)
        ElseIf aiArgs[1] == 3
            PlanWeddingMark(akBetrothed, "", "guests", playerName)
        ElseIf aiArgs[1] == 4
            PlanWeddingMark(akBetrothed, "", "betrothed", "")
        EndIf
    Else
        answer = Tr("plan.edit.unknown", "That change could not be made.")
    EndIf
    _planByHand = False
    Return answer
EndFunction

String Function SideWord(Actor akBetrothed, Int[] aiArgs, String asPlayerName)
    { A side as PlanSideNamed reads it: the betrothed's name, the player's, or
      "both"; empty when not known. }
    If aiArgs.Length < 2
        Return ""
    ElseIf aiArgs[1] == 0
        Return akBetrothed.GetDisplayName()
    ElseIf aiArgs[1] == 1
        Return asPlayerName
    ElseIf aiArgs[1] == 2
        Return "both"
    EndIf
    Return ""
EndFunction

Event OnPlanHeard(String asEventName, String asToken, Float afToken, Form akSender)
    { THE PLANNER HEARD (wpm85; the author, 2026-11-03: "Build the backstop").
      What a conversation with the hired planner settled, as judged by
      snrom_plan_judge (native/src/PlanJudge.cpp), recorded through the same
      functions the Wedding actions call, as the planner: MayPlan, the names
      read as said, the notes. What an action already recorded changes
      nothing the second time. }
    Int token = afToken as Int
    Actor betrothed = akSender as Actor
    If betrothed == None || !_ready || _dashNatives < 37 || OurMarriage(betrothed) != MARRIAGE_ENGAGED()
        SNRom_Native.PlanHeardDone(token)
        Return
    EndIf
    Actor planner = SNRom_Native.PlanPlanner(betrothed)
    If planner == None
        SNRom_Native.PlanHeardDone(token)
        Return
    EndIf
    String forName = betrothed.GetDisplayName()
    String day = SNRom_Native.PlanHeardField(token, "DAY")
    String time = SNRom_Native.PlanHeardField(token, "TIME")
    String place = SNRom_Native.PlanHeardField(token, "PLACE")
    String near = SNRom_Native.PlanHeardField(token, "NEAR")
    String officiant = SNRom_Native.PlanHeardField(token, "OFFICIANT")
    String theirs = SNRom_Native.PlanHeardField(token, "INVITE_THEIRS")
    String yours = SNRom_Native.PlanHeardField(token, "INVITE_YOURS")
    String unsided = SNRom_Native.PlanHeardField(token, "INVITE")
    String uninvite = SNRom_Native.PlanHeardField(token, "UNINVITE")
    String address = SNRom_Native.PlanHeardField(token, "ADDRESS")
    String reading = SNRom_Native.PlanHeardField(token, "READING")
    String rings = SNRom_Native.PlanHeardField(token, "RINGS")
    String kiss = SNRom_Native.PlanHeardField(token, "KISS")
    String theirStyle = SNRom_Native.PlanHeardField(token, "THEIR_STYLE")
    String theirMetal = SNRom_Native.PlanHeardField(token, "THEIR_METAL")
    String yourStyle = SNRom_Native.PlanHeardField(token, "YOUR_STYLE")
    String yourMetal = SNRom_Native.PlanHeardField(token, "YOUR_METAL")
    String wearing = SNRom_Native.PlanHeardField(token, "OUTFIT")
    String marks = ""
    If _dashNatives >= 38
        marks = SNRom_Native.PlanHeardField(token, "MARK")
        ; "Here" is where the player stood saying it, not where they stand now.
        SNRom_Native.PlanHeardSpot(token)
    EndIf
    _planHeard = True
    If day != "" || time != ""
        PlanWeddingDay(planner, forName, day, time)
    EndIf
    If place != "" || near != ""
        PlanWeddingPlace(planner, forName, place, near)
    EndIf
    If officiant != ""
        ChooseWeddingOfficiant(planner, forName, officiant)
    EndIf
    If theirs != ""
        PlanWeddingGuests(planner, forName, theirs, "", forName)
    EndIf
    If yours != ""
        PlanWeddingGuests(planner, forName, yours, "", Game.GetPlayer().GetDisplayName())
    EndIf
    If unsided != ""
        PlanWeddingGuests(planner, forName, unsided, "", "")
    EndIf
    If uninvite != ""
        PlanWeddingGuests(planner, forName, "", uninvite, "")
    EndIf
    ; The parts only once all four were judged: one said alone is not a choice.
    If address != "" && reading != "" && rings != "" && kiss != ""
        PlanWeddingCeremony(planner, forName, address, reading, rings, kiss)
    EndIf
    If theirStyle != "" || theirMetal != "" || yourStyle != "" || yourMetal != ""
        PlanWeddingRings(planner, forName, yourStyle, yourMetal, theirStyle, theirMetal)
    EndIf
    ; What they wear now: only while they are here to be seen in it.
    If YesWord(wearing) && betrothed.Is3DLoaded() && betrothed.GetDistance(Game.GetPlayer()) < 1500.0
        SaveWeddingOutfit(betrothed)
    EndIf
    ; WHERE EVERYONE STANDS (wpm86; seen in play: "Hamal will be the
    ; officiant, and she will stand in this spot" was not marked). After the
    ; place, so marks made with it are its own.
    If marks != ""
        HeardMarks(planner, betrothed, marks)
    EndIf
    SNRom_Native.PlanHeardDone(token)
    _planHeard = False
EndEvent

Function HeardMarks(Actor akPlanner, Actor akBetrothed, String asMarks)
    { MARK as the judge said it: officiant, player, betrothed, their guests,
      your guests or none, separated by commas; each through WeddingMark's
      function. }
    String forName = akBetrothed.GetDisplayName()
    String playerName = Game.GetPlayer().GetDisplayName()
    String[] each = StringUtil.Split(asMarks, ",")
    Int i = 0
    While i < each.Length
        String m = SNRom_Decorators.Upper(SNRom_Decorators.Trim(each[i]))
        If StringUtil.Find(m, "GUEST") >= 0
            If StringUtil.Find(m, "YOUR") >= 0 || StringUtil.Find(m, SNRom_Decorators.Upper(playerName)) >= 0
                PlanWeddingMark(akPlanner, forName, "guests", playerName)
            Else
                PlanWeddingMark(akPlanner, forName, "guests", forName)
            EndIf
        ElseIf m != ""
            PlanWeddingMark(akPlanner, forName, m, "")
        EndIf
        i += 1
    EndWhile
EndFunction

Bool Function YesWord(String asText)
    { "yes", "true", "1", "y", "on", "keep": yes. Action parameters arrive as
      strings. }
    String w = SNRom_Decorators.Trim(asText)
    Return w == "yes" || w == "true" || w == "1" || w == "y" || w == "on" || w == "keep"
EndFunction

Int Function MetalWord(String asText)
    { "gold", "silver", "ebony" to 0, 1, 2; -1 otherwise. }
    String w = SNRom_Decorators.Trim(asText)
    If StringUtil.Find(w, "gold") >= 0
        Return 0
    ElseIf StringUtil.Find(w, "silver") >= 0
        Return 1
    ElseIf StringUtil.Find(w, "ebony") >= 0
        Return 2
    EndIf
    Return -1
EndFunction

Function HireWeddingPlanner(Actor akPlanner, String asFor)
    { Action WeddingHirePlanner: a wedding planner takes on the wedding, for
      their fee (the author, 2026-10-20: about 50 gold). The ceremony then has
      every part a planner can add until the couple says otherwise. }
    If MarriageStandsAside()
        Return
    EndIf
    If akPlanner == None || !_ready || _dashNatives < 28 || !SNRom_Native.IsWeddingPlanner(akPlanner)
        Return
    EndIf
    Actor betrothed = PlanTarget(None, asFor)
    If betrothed == None
        Diag(LOG_INFO(), "Wedding plan: " + akPlanner.GetDisplayName() + " offered to plan a wedding, but the player " + \
            "is engaged to no one.")
        Return
    EndIf
    Actor player = Game.GetPlayer()
    MiscObject gold = Game.GetFormFromFile(0x0000000F, "Skyrim.esm") as MiscObject
    Int fee = 50
    If player.GetItemCount(gold) < fee
        Debug.Notification(Tr("plan.noFee", "You do not have the {0} gold {1} asks.", fee, akPlanner.GetDisplayName()))
        Diag(LOG_INFO(), "Wedding plan: the player could not pay " + akPlanner.GetDisplayName() + "'s fee.")
        Return
    EndIf
    If !SNRom_Native.PlanHire(betrothed, akPlanner)
        Return    ; already theirs to plan
    EndIf
    player.RemoveItem(gold, fee, False, akPlanner)
    SkyrimNetApi.RegisterPersistentEvent(akPlanner.GetDisplayName() + " is planning the wedding of " + \
        player.GetDisplayName() + " and " + betrothed.GetDisplayName() + ".", akPlanner, player)
    ; THE PLANNER'S BOOK (the author, 2026-10-25): everything a wedding can
    ; have, and the choices for each, for the player to read and then say.
    Book guide = PlannerBook()
    If guide != None && player.GetItemCount(guide) == 0
        player.AddItem(guide, 1, False)
    EndIf
    PlanNoted(betrothed, akPlanner.GetDisplayName() + " hired to plan it.")
EndFunction

Function PlanWeddingDay(Actor akSpeaker, String asFor, String asDay, String asTimeOfDay)
    { Action WeddingSetDay: the day as said and the time of day, read by the
      DLL against Skyrim's calendar (v29). THE DAY AS SAID (2026-10-26): the
      action took a count of days, a model holding "Loredas, 4 Sun's Height"
      sent nothing, and nothing was read as today at noon. Now a date, a
      weekday or how far off is read, and what cannot be read changes
      nothing. }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, True)
        Return
    EndIf
    If _dashNatives < 29
        Return
    EndIf
    If SNRom_Native.PlanSetDay(betrothed, asDay, asTimeOfDay)
        PlanNoted(betrothed, "the day set: '" + asDay + "', '" + asTimeOfDay + "'.")
        PlanSaid(akSpeaker, betrothed, "day", "settled the day of")
    EndIf
EndFunction

Function PlanWeddingPlace(Actor akSpeaker, String asFor, String asPlace, String asNear)
    { Action WeddingSetPlace: the place, and what it is by when it is a spot
      rather than a building or a town; either may come alone. }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, True) || _dashNatives < 31
        Return
    EndIf
    ; RIGHT HERE (wpm86; seen in play: "This is the place for the ceremony",
    ; on a Reach crag near nothing, was never recorded): the spot itself.
    If _dashNatives >= 38
        Int here = SNRom_Native.PlanPlaceHere(betrothed, asPlace, False)
        If here == 1
            PlanNoted(betrothed, "the place set: right here, '" + SNRom_Native.PlanPlace(betrothed) + "', by '" + \
                SNRom_Native.PlanNear(betrothed) + "'.")
            PlanSaid(akSpeaker, betrothed, "place", "settled the place of")
            Return
        ElseIf here < 0
            Return
        EndIf
    EndIf
    If SNRom_Native.PlanSetPlace(betrothed, asPlace, asNear)
        PlanNoted(betrothed, "the place set: '" + asPlace + "', by '" + asNear + "'.")
        PlanSaid(akSpeaker, betrothed, "place", "settled the place of")
        FindWeddingPlace(betrothed)
    EndIf
EndFunction

Function FindWeddingPlace(Actor akBetrothed)
    { A PLACE PEOPLE CAN FIND (seen in play, wpm59): "Under the Gildergreen"
      was no place SeverActions knew, and the officiant, the betrothed and
      twelve guests sent to it all went nowhere. Looked for when it is agreed,
      so the planner can ask what it is by, and again on the day for a plan
      from before wpm60. Without SeverActions it is not looked for: people
      are sent by the place's name, as before. }
    If !SeverActionsPresent() || !SeverActionsNative.IsLocationResolverReady()
        Return
    EndIf
    String place = SNRom_Native.PlanPlace(akBetrothed)
    String near = SNRom_Native.PlanNear(akBetrothed)
    String found = ""
    ObjectReference at = None
    If place != ""
        at = SeverActionsNative.ResolveDestination(akBetrothed, place)
        If at != None
            found = place
        EndIf
    EndIf
    If at == None && near != ""
        at = SeverActionsNative.ResolveDestination(akBetrothed, near)
        If at != None
            found = near
        EndIf
    EndIf
    SNRom_Native.PlanSetFindable(akBetrothed, found)
    ; THE PLANNER'S BEST EFFORT (wpm61): with nothing marked, everyone gathers
    ; at what was found, by our own packages, rather than sent by its name.
    If _dashNatives >= 32
        SNRom_Native.PlanSetAnchor(akBetrothed, at)
    EndIf
EndFunction

Function AgreeToOfficiate(Actor akOfficiant, String asFor)
    { Action WeddingOfficiate: a priest, priestess or jarl agrees to marry them
      on the day they planned. Only the officiant's own action sets it: they
      agree for themselves. }
    If MarriageStandsAside()
        Return
    EndIf
    If akOfficiant == None || !_ready || _dashNatives < 28 || !SNRom_Native.IsOfficiant(akOfficiant)
        Return
    EndIf
    Actor betrothed = PlanTarget(None, asFor)
    If betrothed == None || betrothed == akOfficiant
        Return
    EndIf
    If SNRom_Native.PlanSetOfficiant(betrothed, akOfficiant)
        Actor player = Game.GetPlayer()
        SkyrimNetApi.RegisterPersistentEvent(akOfficiant.GetDisplayName() + " agreed to marry " + \
            player.GetDisplayName() + " and " + betrothed.GetDisplayName() + " at their wedding.", akOfficiant, player)
        PlanNoted(betrothed, akOfficiant.GetDisplayName() + " will marry them.")
    EndIf
EndFunction

Function PlanWeddingGuests(Actor akSpeaker, String asFor, String asInvite, String asUninvite, String asSide = "")
    { Action WeddingGuests: names, separated by commas, invited or taken off
      the list. Each one invited is told, and decides as themselves whether to
      come. WHOSE GUESTS (wpm61): asSide, whichever of the couple was named for
      them; else the game's family records; else the planner asks. }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, False)
        Return
    EndIf
    Int said = -1
    If _dashNatives >= 32
        said = SNRom_Native.PlanSideNamed(betrothed, akSpeaker, asSide)
    EndIf
    Actor player = Game.GetPlayer()
    ; NO GUESTS IS AN ANSWER (wpm51): said, the planner does not ask again.
    String noGuests = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asInvite))
    If noGuests == "NONE" || noGuests == "NO ONE" || noGuests == "NOBODY" || noGuests == "NO GUESTS"
        If _dashNatives >= 29 && SNRom_Native.PlanSettleGuests(betrothed)
            PlanNoted(betrothed, "no guests.")
            PlanSaid(akSpeaker, betrothed, "guests", "settled that no guests are coming to")
        EndIf
        Return
    EndIf
    ; GUESTS AS THEY ARE SAID (wpm52): names, relations ("Olfina's mother",
    ; "my brothers") and names behind a title ("Uncle Vignar"), read by the DLL,
    ; which logs each one it could not place. Olfina's own list found one
    ; guest of five by name alone.
    If _dashNatives < 30
        Return
    EndIf
    Actor[] invite = SNRom_Native.GuestsNamed(akSpeaker, asInvite)
    Int i = 0
    While i < invite.Length
        Actor guest = invite[i]
        If guest != None && guest != betrothed && SNRom_Native.PlanGuest(betrothed, guest, True)
            SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " and " + betrothed.GetDisplayName() + \
                " invited " + guest.GetDisplayName() + " to their wedding.", guest, player)
            PlanNoted(betrothed, guest.GetDisplayName() + " invited.")
        EndIf
        If guest != None && guest != betrothed && _dashNatives >= 32
            SideGuest(betrothed, guest, said)
        EndIf
        i += 1
    EndWhile
    Actor[] uninvite = SNRom_Native.GuestsNamed(akSpeaker, asUninvite)
    i = 0
    While i < uninvite.Length
        Actor gone = uninvite[i]
        If gone != None && SNRom_Native.PlanGuest(betrothed, gone, False)
            PlanNoted(betrothed, gone.GetDisplayName() + " no longer invited.")
            PlanSaid(akSpeaker, betrothed, "guests", "took " + gone.GetDisplayName() + " off the guests of")
            ReleaseWeddingGoer(gone)
        EndIf
        i += 1
    EndWhile
EndFunction

Function SideGuest(Actor akBetrothed, Actor akGuest, Int aiSaid)
    { A guest's side: as said; else, when not yet known, from the game's
      family records. Left unknown, the planner asks. }
    Int side = aiSaid
    If side < 0
        If SNRom_Native.PlanSideOf(akBetrothed, akGuest) >= 0
            Return
        EndIf
        side = SNRom_Native.GuestSideOf(akBetrothed, akGuest)
    EndIf
    If side >= 0 && SNRom_Native.PlanGuestSide(akBetrothed, akGuest, side)
        PlanNoted(akBetrothed, akGuest.GetDisplayName() + " is " + SideWords(akBetrothed, side) + ".")
    EndIf
EndFunction

String Function SideWords(Actor akBetrothed, Int aiSide)
    If aiSide == 0
        Return akBetrothed.GetDisplayName() + "'s guest"
    ElseIf aiSide == 1
        Return Game.GetPlayer().GetDisplayName() + "'s guest"
    EndIf
    Return "a guest of both"
EndFunction

Function PlanWeddingSides(Actor akSpeaker, String asFor, String asTheirs, String asYours, String asBoth)
    { Action WeddingSides (wpm61; the author, 2026-10-28): whose guests those
      invited are, named by each partner ("Olfina's guests"), as the planner
      asks about each one whose side is not known. }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, False) || _dashNatives < 32
        Return
    EndIf
    Int sided = SideGuests(akSpeaker, betrothed, asTheirs, 0)
    sided += SideGuests(akSpeaker, betrothed, asYours, 1)
    sided += SideGuests(akSpeaker, betrothed, asBoth, 2)
    If sided > 0
        PlanSaid(akSpeaker, betrothed, "sides", "settled whose guests are whose at")
    EndIf
EndFunction

Int Function SideGuests(Actor akSpeaker, Actor akBetrothed, String asNames, Int aiSide)
    { Each one named given that side. How many that changed. }
    Int taken = 0
    If SNRom_Decorators.Trim(asNames) == ""
        Return 0
    EndIf
    Actor[] named = SNRom_Native.GuestsNamed(akSpeaker, asNames)
    Int i = 0
    While i < named.Length
        If named[i] != None
            If SNRom_Native.PlanGuestSide(akBetrothed, named[i], aiSide)
                PlanNoted(akBetrothed, named[i].GetDisplayName() + " is " + SideWords(akBetrothed, aiSide) + ".")
                taken += 1
            ElseIf SNRom_Native.PlanSideOf(akBetrothed, named[i]) < 0
                Diag(LOG_INFO(), "Wedding plan: " + named[i].GetDisplayName() + " was given a side, but is not invited.")
            EndIf
        EndIf
        i += 1
    EndWhile
    Return taken
EndFunction

Function PlanWeddingMark(Actor akSpeaker, String asFor, String asWhat, String asWhose)
    { Action WeddingMark (wpm61; the author, 2026-10-28): WHERE EVERYONE
      STANDS, marked where the player stands as they say it - the officiant's
      place, the couple's, or where either one's guests gather. Only the player
      marks (the author); "none" leaves it to the planner, who then does their
      best with the place found. Kept with the place, for another wedding
      there. }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, False) || _dashNatives < 32
        Return
    EndIf
    String w = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asWhat))
    If w == ""
        Return
    EndIf
    If w == "NONE" || w == "NO" || StringUtil.Find(w, "LEAVE") >= 0 || StringUtil.Find(w, "YOU DECIDE") >= 0
        If SNRom_Native.PlanSettleLayout(betrothed)
            PlanNoted(betrothed, "where everyone stands left to the planner.")
            PlanSaid(akSpeaker, betrothed, "mark", "left it to the planner where everyone stands at")
        EndIf
        Return
    EndIf
    ; EACH OF THE COUPLE THEIR OWN (seen in play, wpm61): "I will stand here"
    ; and "Olfina will stand here" had no mark but "the couple"; Danica marked
    ; Olfina's as her guests'. The guests first, since "Olfina's guests" names
    ; her too.
    Int role = -1
    If StringUtil.Find(w, "GUEST") >= 0 || StringUtil.Find(w, "SIDE") >= 0
        Int side = SNRom_Native.PlanSideNamed(betrothed, akSpeaker, asWhose + " " + asWhat)
        If side == 0
            role = 2
        ElseIf side == 1
            role = 3
        Else
            Diag(LOG_INFO(), "Wedding plan: guests marked, but whose was not said ('" + asWhose + "'); nothing marked.")
            Return
        EndIf
    ElseIf StringUtil.Find(w, "OFFICIANT") >= 0 || StringUtil.Find(w, "PRIEST") >= 0 || StringUtil.Find(w, "ALTAR") >= 0
        role = 0
    ElseIf StringUtil.Find(w, "BETROTHED") >= 0 || StringUtil.Find(w, "BRIDE") >= 0 || StringUtil.Find(w, "GROOM") >= 0
        role = 4
    ElseIf StringUtil.Find(w, "PLAYER") >= 0 || StringUtil.Find(w, "COUPLE") >= 0
        role = 1
    Else
        ; A name alone: whichever of the couple it is.
        Int whose = SNRom_Native.PlanSideNamed(betrothed, akSpeaker, asWhose + " " + asWhat)
        If whose == 0
            role = 4
        ElseIf whose == 1
            role = 1
        EndIf
    EndIf
    If role < 0
        Diag(LOG_INFO(), "Wedding plan: '" + asWhat + "' (" + asWhose + ") is no mark (the officiant, the player, " + \
            "the betrothed, or either one's guests); nothing marked.")
        Return
    EndIf
    If !SNRom_Native.PlanMark(betrothed, role)
        Return
    EndIf
    PlanNoted(betrothed, "a mark made where the player stands: " + asWhat + " " + asWhose + ".")
    PlanSaid(akSpeaker, betrothed, "mark", "marked where someone will stand at")
    Actor officiant = SNRom_Native.PlanOfficiant(betrothed)
    String priest = Tr("plan.theOfficiant", "the officiant")
    If officiant != None
        priest = officiant.GetDisplayName()
    EndIf
    If role == 0
        Debug.Notification(Tr("plan.markOfficiant", "Marked: where {0} will stand to marry you.", priest))
    ElseIf role == 1
        Debug.Notification(Tr("plan.markYou", "Marked: where you will stand."))
    ElseIf role == 4
        Debug.Notification(Tr("plan.markBetrothed", "Marked: where {0} will stand.", betrothed.GetDisplayName()))
    ElseIf role == 2
        Debug.Notification(Tr("plan.markTheirs", "Marked: where {0}'s guests will gather.", betrothed.GetDisplayName()))
    Else
        Debug.Notification(Tr("plan.markYours", "Marked: where your guests will gather."))
    EndIf
EndFunction

Function PlanWeddingCeremony(Actor akPlanner, String asFor, String asAddress, String asReading, String asRings, \
    String asKiss)
    { Action WeddingCeremony: what the ceremony has beyond the minimum, as the
      planner and the couple settle it. }
    Actor betrothed = PlanTarget(akPlanner, asFor)
    If betrothed == None || !MayPlan(akPlanner, betrothed, False)
        Return
    EndIf
    Int parts = 0
    If YesWord(asAddress)
        parts += 1
    EndIf
    If YesWord(asReading)
        parts += 2
    EndIf
    If YesWord(asRings)
        parts += 4
    EndIf
    If YesWord(asKiss)
        parts += 8
    EndIf
    If SNRom_Native.PlanSetParts(betrothed, parts)
        PlanNoted(betrothed, "the ceremony's parts set (" + parts + ").")
        PlanSaid(akPlanner, betrothed, "ceremony", "settled the ceremony of")
    EndIf
EndFunction

Function PlanWeddingRings(Actor akPlanner, String asFor, String asYourStyle, String asYourMetal, \
    String asTheirStyle, String asTheirMetal)
    { Action WeddingRings: each of the couple's wedding ring, as a planner
      settles them (the author, 2026-10-20: the planner is where ring choices
      are made, except for an elopement). THE SAME CHOICE FOR EACH OF THEM
      (the author, 2026-10-26): whoever gave whom an engagement ring, and
      whatever either of them is, each chooses the slim set or the wide plain
      band, in gold, silver or ebony; both may choose the same. Anything left
      empty is left as it is. Made at the wedding. }
    Actor betrothed = PlanTarget(akPlanner, asFor)
    If betrothed == None || !MayPlan(akPlanner, betrothed, False) || _dashNatives < 29
        Return
    EndIf
    If SNRom_Native.PlanSetRings(betrothed, RingStyleWord(asYourStyle), MetalWord(asYourMetal), \
        RingStyleWord(asTheirStyle), MetalWord(asTheirMetal))
        PlanNoted(betrothed, "the rings chosen: the player's " + asYourStyle + " " + asYourMetal + ", theirs " + \
            asTheirStyle + " " + asTheirMetal + ".")
        PlanSaid(akPlanner, betrothed, "rings", "chose the rings for")
    EndIf
EndFunction

Int Function RingStyleWord(String asWords) Global
    { A wedding ring's style as said: 1 the wide plain band ("wide", "plain",
      "broad", "masculine"), 0 the slim set ("slim", "braided", "thin",
      "feminine", "set", "with the engagement ring"); -1 for nothing said. }
    String s = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asWords))
    If s == ""
        Return -1
    EndIf
    If StringUtil.Find(s, "WIDE") >= 0 || StringUtil.Find(s, "PLAIN") >= 0 || StringUtil.Find(s, "BROAD") >= 0 || \
        StringUtil.Find(s, "MASCULINE") >= 0
        Return 1
    EndIf
    If StringUtil.Find(s, "SLIM") >= 0 || StringUtil.Find(s, "BRAID") >= 0 || StringUtil.Find(s, "THIN") >= 0 || \
        StringUtil.Find(s, "FEMININE") >= 0 || StringUtil.Find(s, "SET") >= 0 || StringUtil.Find(s, "ENGAGEMENT") >= 0
        Return 0
    EndIf
    Return -1
EndFunction

Function SaveWeddingOutfit(Actor akBetrothed)
    { Action WeddingOutfit (M4o): the betrothed keeps what they wear now for
      the wedding, as a SeverActions outfit preset named "wedding", put on on
      the day. Without SeverActions they wear what they wear. }
    If MarriageStandsAside()
        Return
    EndIf
    If akBetrothed == None || !_ready || _dashNatives < 28 || OurMarriage(akBetrothed) != MARRIAGE_ENGAGED()
        Return
    EndIf
    If !SkyrimNetApi.IsActionRegistered("SaveOutfitPreset")
        Diag(LOG_INFO(), "Wedding plan: no SeverActions outfits; " + akBetrothed.GetDisplayName() + \
            " will wear what they wear.")
        Return
    EndIf
    Int rc = SkyrimNetApi.ExecuteAction("SaveOutfitPreset", akBetrothed, "{\"presetName\":\"wedding\"}")
    If SNRom_Native.PlanSetOutfit(akBetrothed, True)
        PlanNoted(akBetrothed, "their wedding clothes saved (rc " + rc + ").")
    Else
        ; SAVED AGAIN (seen in play, wpm88): Daighre, given a new dress, chose
        ; it, and the preset was saved over in silence.
        PlanNoted(akBetrothed, "their wedding clothes saved again, as they wear them now (rc " + rc + ").")
    EndIf
    PlanSaid(akBetrothed, akBetrothed, "outfit", "settled what " + akBetrothed.GetDisplayName() + " will wear to")
EndFunction

Function PostponeWedding(Actor akSpeaker, String asFor)
    { Action WeddingPostpone: the day put off, agreed in conversation; the rest
      of the plan kept. }
    Actor betrothed = PlanTarget(akSpeaker, asFor)
    If betrothed == None || !MayPlan(akSpeaker, betrothed, True)
        Return
    EndIf
    If SNRom_Native.PlanPostpone(betrothed)
        PlanNoted(betrothed, "the day put off.")
        If !_planByHand
            SkyrimNetApi.RegisterPersistentEvent(Game.GetPlayer().GetDisplayName() + " and " + \
                betrothed.GetDisplayName() + "'s wedding has been put off; no new day is set.", akSpeaker, Game.GetPlayer())
        EndIf
        ReleaseWeddingGoers()
    EndIf
EndFunction

Int Function SENT_BY_INTELENGINE() Global
    Return 1
EndFunction
Int Function SENT_BY_SEVERACTIONS() Global
    Return 2
EndFunction

Bool Function SendToWedding(Actor akWho, String asPlace)
    { One person on their way to the wedding (M4w), by whichever mod can take
      them (the author, 2026-12-29): IntelEngine from 4.3, else SeverActions'
      TravelToPlace - an option in its installer, so it may be missing - else
      an older IntelEngine. Without any they are not sent, and the player
      brings them.

      4.3 IS KNOWN BY Intel_GoToLocation, which shipped with it. GoToLocation
      is what is run while it is there: both names run the same function, and an
      action run by name ignores which of the two SkyrimNet offers. waitForPlayer 1: the
      player asked them there, and without it a place known by a loose name is
      refused. The rest is said outright, since what is left out may arrive
      as nothing at all. }
    If akWho == None || akWho.IsDead() || asPlace == ""
        Return False
    EndIf
    String place = SNRom_Decorators.JsonEscape(asPlace)
    String intelArgs = "{\"destination\":\"" + place + "\",\"speed\":0,\"waitForPlayer\":1," + \
        "\"companions\":\"none\",\"thenPlace\":\"none\",\"thenTime\":\"none\"}"
    Bool intelNew = SkyrimNetApi.IsActionRegistered("Intel_GoToLocation")
    Bool intelAny = SkyrimNetApi.IsActionRegistered("GoToLocation")
    Bool sever = SkyrimNetApi.IsActionRegistered("TravelToPlace")
    Int rc = -1
    Int by = 0
    If intelNew
        String intelName = "GoToLocation"
        If !intelAny
            intelName = "Intel_GoToLocation"
        EndIf
        by = SENT_BY_INTELENGINE()
        rc = SkyrimNetApi.ExecuteAction(intelName, akWho, intelArgs)
    EndIf
    If rc != 0 && sever
        by = SENT_BY_SEVERACTIONS()
        rc = SkyrimNetApi.ExecuteAction("TravelToPlace", akWho, "{\"destination\":\"" + place + \
            "\",\"WaitHours\":24,\"stopFollowing\":true,\"Speed\":0,\"waitForPlayer\":true}")
    EndIf
    If rc != 0 && intelAny && !intelNew
        by = SENT_BY_INTELENGINE()
        rc = SkyrimNetApi.ExecuteAction("GoToLocation", akWho, intelArgs)
    EndIf
    If rc == 0
        StorageUtil.SetIntValue(akWho, "SNRom_SentBy", by)
    Else
        by = 0
    EndIf
    Diag(LOG_INFO(), "Wedding day: " + akWho.GetDisplayName() + " sent to " + asPlace + " (rc " + rc + ", by " + by + \
        " [1 IntelEngine, 2 SeverActions, 0 nobody]; IntelEngine " + intelAny + ", 4.3 or later " + intelNew + \
        ", SeverActions travel " + sever + ").")
    Return rc == 0
EndFunction

Event OnWeddingDay(String asEventName, String asPlace, Float afUnused, Form akSender)
    { SNRom_WeddingDay (WeddingPlan.h): the wedding is a few hours off. The
      officiant, the betrothed and the guests go to the place; the betrothed
      puts on their wedding clothes; and everyone knows it is today. }
    Actor betrothed = akSender as Actor
    If betrothed == None || _dashNatives < 28
        Return
    EndIf
    Actor player = Game.GetPlayer()
    String who = betrothed.GetDisplayName()
    If SNRom_Native.PlanOutfit(betrothed) && SkyrimNetApi.IsActionRegistered("ApplyOutfitPreset")
        SkyrimNetApi.ExecuteAction("ApplyOutfitPreset", betrothed, "{\"presetName\":\"wedding\"}")
    EndIf
    ; Where they are sent: the place, or what it is by, whichever can be
    ; found. Found by neither, no one is sent; whoever is not there when it
    ; begins is brought (OnWeddingBegin).
    String dest = asPlace
    If _dashNatives >= 31
        ; A place found before wpm61 kept no reference to gather at: found
        ; again, for one.
        If SNRom_Native.PlanFindable(betrothed) < 0 || \
            (_dashNatives >= 32 && SNRom_Native.PlanFindable(betrothed) == 1 && SNRom_Native.PlanMarked(betrothed) == 0)
            FindWeddingPlace(betrothed)
        EndIf
        Int findable = SNRom_Native.PlanFindable(betrothed)
        If findable == 1
            dest = SNRom_Native.PlanTravelTo(betrothed)
        ElseIf findable == 0 || findable == 2
            ; 2 (wpm86): a spot chosen where they stood. No one can be sent
            ; there by its name; the DLL walks each one to it.
            dest = ""
        EndIf
    EndIf
    ; EACH TO THEIR MARK (wpm61): with a mark or a place found, the DLL sends
    ; each one in their own time (OnWeddingGo); by name only otherwise.
    If _dashNatives >= 32 && SNRom_Native.PlanMarked(betrothed) > 0
        dest = ""
    EndIf
    If dest != ""
        SendToWedding(SNRom_Native.PlanOfficiant(betrothed), dest)
        SendToWedding(betrothed, dest)
        Actor[] guests = SNRom_Native.PlanGuests(betrothed)
        Int i = 0
        While i < guests.Length
            SendToWedding(guests[i], dest)
            i += 1
        EndWhile
    EndIf
    SkyrimNetApi.RegisterPersistentEvent("Today is the wedding of " + player.GetDisplayName() + " and " + who + \
        ", at " + asPlace + ".", betrothed, player)
    Debug.Notification(Tr("plan.today", "Your wedding to {0} is today, at {1}.", who, asPlace))
EndEvent

Event OnWeddingBegin(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_WeddingBegin: the player is with the officiant and the betrothed
      on the day. The wedding begins, with the planner's parts. }
    BeginPlannedWedding(akSender as Actor)
EndEvent

Function BeginPlannedWedding(Actor betrothed)
    { The planned wedding begins: at the hour (OnWeddingBegin), or when the
      officiant begins it again after it stopped short (BlessUnion). }
    If betrothed == None || _dashNatives < 28
        Return
    EndIf
    Actor officiant = SNRom_Native.PlanOfficiant(betrothed)
    If officiant == None
        Return
    EndIf
    If SNRom_Native.CeremonyBeginPlanned(officiant, betrothed, VariantName(), SNRom_Native.PlanParts(betrothed))
        ReleaseWeddingHold()
        ; EACH TO THEIR PLACE (wpm65): everyone who came walks to their own
        ; place and stands there, facing the couple.
        Actor[] placed
        If _dashNatives >= 33
            placed = SNRom_Native.WeddingPlaces(betrothed)
            Int w = 0
            While w < placed.Length
                GoToPlace(placed[w])
                w += 1
            EndWhile
        EndIf
        HoldForWedding(officiant, betrothed, placed)
        ; The guests who came keep their places and watch. ANYONE NOT THERE
        ; (the author, 2026-10-28) comes in through the nearest door and
        ; joins them, following the player until it is over.
        Actor[] guests = SNRom_Native.PlanGuests(betrothed)
        Actor player = Game.GetPlayer()
        Int came = 0
        Int brought = 0
        Int g = 0
        While g < guests.Length
            If guests[g] != None && placed.Length > 0 && placed.Find(guests[g]) >= 0
                came += 1
            ElseIf guests[g] != None && guests[g].Is3DLoaded() && guests[g].GetDistance(player) < 4000.0
                StandToWatch(guests[g])
                came += 1
            ElseIf guests[g] != None && _dashNatives >= 31 && SNRom_Native.BringToWedding(guests[g], player)
                BringToWatch(guests[g])
                brought += 1
            EndIf
            g += 1
        EndWhile
        Diag(LOG_INFO(), "Ceremony: of " + guests.Length + " guests, " + came + " came and " + brought + " were brought.")
        Diag(LOG_INFO(), "Ceremony: " + officiant.GetDisplayName() + " begins the planned wedding of the player and " + \
            betrothed.GetDisplayName() + " (parts " + SNRom_Native.PlanParts(betrothed) + ").")
    EndIf
EndFunction

Event OnWeddingMissed(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_WeddingMissed: the day passed and the player never came. It
      costs them with the betrothed, who knows it; whether the engagement
      survives it is theirs to say, in conversation (MarriageEndEngagement).
      The rest of the plan is kept for another day. }
    Actor betrothed = akSender as Actor
    If betrothed == None
        Return
    EndIf
    Actor player = Game.GetPlayer()
    String who = betrothed.GetDisplayName()
    ApplyDepth(betrothed, -ScaleAward(150), player.GetDisplayName() + " never came to our wedding.", True, "missed")
    SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " did not come to their own wedding with " + who + \
        ". It did not happen.", betrothed, player)
    Debug.Notification(Tr("plan.missed", "You missed your wedding to {0}.", who))
    Diag(LOG_INFO(), "Wedding plan: the player missed the wedding with " + who + ".")
EndEvent

Event OnWeddingLapsed(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_WeddingLapsed: the day came with the plan unfinished. Put off,
      with no blame; the betrothed's prompt says so. }
    Actor betrothed = akSender as Actor
    If betrothed != None
        Diag(LOG_INFO(), "Wedding plan: " + betrothed.GetDisplayName() + "'s wedding day came with the plan unfinished " + \
            "(" + SNRom_Native.PlanOpen(betrothed) + "); put off.")
        ApiTouch(betrothed)
    EndIf
EndEvent

Function ReleaseWeddingHold()
    ReleaseWatchers()
    If _weddingHeldA != None
        SkyrimNetApi.ReleaseHeldPackages(_weddingHeldA, WeddingHolder())
        WeddingUnholdSA(_weddingHeldA, 4)
    EndIf
    If _weddingHeldB != None
        SkyrimNetApi.ReleaseHeldPackages(_weddingHeldB, WeddingHolder())
        WeddingUnholdSA(_weddingHeldB, 4)
    EndIf
    _weddingHeldA = None
    _weddingHeldB = None
EndFunction

Event OnCeremonyKiss(String asEventName, String asUnused, Float afToken, Form akSender)
    { SNRom_CeremonyKiss: the kiss was said and nothing plays it (Ceremony.cpp,
      wpm100). Each kind the player lists (weddingKissActions) is tried in
      turn - "OStim" is OStimNet's own kiss, anything else a SkyrimNet action
      by name, with the player as its akTarget - until a scene begins. }
    Actor betrothed = akSender as Actor
    Actor player = Game.GetPlayer()
    If betrothed == None || _dashNatives < 41
        Return
    EndIf
    String list = SkyrimNetApi.GetConfigString(CFG(), "weddingKissActions", "OStim, KissLove")
    String[] kinds = StringUtil.Split(list, ", ")
    Int i = 0
    While i < kinds.Length
        String kind = kinds[i]
        If kind != ""
            Bool tried = False
            Int rc = 0
            If kind == "OStim"
                tried = SNRom_Native.KissOStim(betrothed, player)
            ElseIf SkyrimNetApi.IsActionRegistered(kind)
                rc = SkyrimNetApi.ExecuteAction(kind, betrothed, "{\"akTarget\":\"" + player.GetDisplayName() + "\"}")
                tried = True
            EndIf
            If tried
                Int w = 0
                While w < 10 && !SNRom_Native.CeremonyKissPlaying()
                    Utility.Wait(0.5)
                    w += 1
                EndWhile
            EndIf
            If tried && SNRom_Native.CeremonyKissPlaying()
                Diag(LOG_INFO(), "Ceremony: the kiss plays (" + kind + ").")
                Return
            EndIf
            If tried
                Diag(LOG_INFO(), "Ceremony: the kiss by " + kind + " never began (rc " + rc + "); trying the next.")
            Else
                Diag(LOG_INFO(), "Ceremony: no kiss by " + kind + " here (not installed); trying the next.")
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Ceremony: no kiss could be played (tried: " + list + ").")
EndEvent

Event OnCeremonyCue(String asEventName, String asText, Float afToken, Form akSender)
    { SNRom_CeremonyCue: the DLL's script says whose turn it is (Ceremony.cpp).
      Sent at once: SkyrimNet beta 28 holds a DirectNarration until the floor
      is free (up to 15 s), so the DLL holds back only a cue after a line
      longer than that (CeremonyCueDelay). asText is a FACT
      ("Haruk has spoken their vows to Hroki"), since DirectNarration keeps it
      as an event everyone reads back; what to say now is in the speaker's own
      prompt. Empty for a cue repeated after silence, which keeps nothing. }
    Actor speaker = akSender as Actor
    Int token = afToken as Int
    If speaker == None || _dashNatives < 21
        Return
    EndIf
    Float delay = SNRom_Native.CeremonyCueDelay(token)
    If delay > 0.0
        Utility.Wait(delay)
    EndIf
    If !SNRom_Native.CeremonyCueWanted(token)
        Return    ; they spoke on their own, or the step has passed
    EndIf
    SkyrimNetApi.DirectNarration(asText, speaker, SNRom_Native.CeremonyCueTarget(token))
    SNRom_Native.CeremonyCueSent(token)
EndEvent

Event OnCeremonyYourTurn(String asEventName, String asWhat, Float afUnused, Form akSender)
    { SNRom_CeremonyYourTurn: the wedding waits on the player, for their vows
      or their answer. Said on screen, briefly: in wpm19 the officiant's
      call for vows went by unnoticed and "We are ready" stood for them
      (2026-10-20). Our own notice view replaces the toast later (M8c).
      WHOM TO LOOK AT (SkyrimNet 29.1: the NPC in the crosshair answers the
      player, unless they name someone else): facing the betrothed, their
      answer to the vows is their own vows; facing the officiant, their answer
      to "I do" is the next question. Facing the other, it still goes on
      (Ceremony.cpp, g_holdCue), a line later. }
    Actor betrothed = SNRom_Native.CeremonyBetrothed()
    Actor officiant = SNRom_Native.CeremonyOfficiant()
    If betrothed == None || officiant == None
        Return
    EndIf
    If asWhat == "answer"
        Debug.Notification(Tr("ceremony.yourAnswer", "The wedding: look at {0} and answer: do you take {1}?", \
            officiant.GetDisplayName(), betrothed.GetDisplayName()))
    Else
        Debug.Notification(Tr("ceremony.yourVows", "The wedding: look at {0} and speak your vows.", betrothed.GetDisplayName()))
    EndIf
EndEvent

; ---- THE APPLAUSE (the author, 2026-10-31) ---------------------------------
;
; PlayIdle (wpm74) was accepted for 12 guests and nobody clapped: a package's
; own idles win over it. The game's audiences applaud by package
; (BardAudienceStayInLocationAndApplaud), and so do ours: SNRom_WeddingApplaud
; is the same with all four applause idles, over the walk to their place, for
; twelve seconds before the reception.
Actor[] _weddingApplauding

Package Function WeddingApplaudPackage()
    Return Game.GetFormFromFile(0x00000D8F, OurPlugin()) as Package
EndFunction

Int Function Applaud(Actor[] akGuests)
    { Every guest standing near enough to see applauds, where they stand. How
      many do. StopApplause ends it. }
    Package clap = WeddingApplaudPackage()
    If clap == None
        Return 0
    EndIf
    _weddingApplauding = new Actor[64]
    Actor player = Game.GetPlayer()
    Int clapping = 0
    Int i = 0
    While i < akGuests.Length && clapping < _weddingApplauding.Length
        Actor guest = akGuests[i]
        If guest != None && guest != player && guest.Is3DLoaded() && !guest.IsDead() && !guest.IsInCombat() && \
                guest.GetSitState() == 0 && guest.GetDistance(player) < 3000.0
            ActorUtil.AddPackageOverride(guest, clap, 101, 1)
            guest.SetDontMove(False)
            guest.EvaluatePackage()
            _weddingApplauding[clapping] = guest
            clapping += 1
        EndIf
        i += 1
    EndWhile
    Return clapping
EndFunction

Function StopApplause()
    Package clap = WeddingApplaudPackage()
    Int i = 0
    While i < _weddingApplauding.Length
        If _weddingApplauding[i] != None
            If clap != None
                ActorUtil.RemovePackageOverride(_weddingApplauding[i], clap)
            EndIf
            _weddingApplauding[i].EvaluatePackage()
            _weddingApplauding[i] = None
        EndIf
        i += 1
    EndWhile
EndFunction

Event OnCeremonyMarried(String asEventName, String asUnused, Float afUnused, Form akSender)
    { SNRom_CeremonyMarried: the officiant has pronounced them married, the
      last step of the script. THE ONE PLACE A WEDDING IS RECORDED: married,
      the rings become wedding rings (ChangeMarriage), and everyone here
      knows. }
    Actor betrothed = akSender as Actor
    ; THE APPLAUSE (the author, 2026-10-31): the guests applaud the officiant
    ; presenting the couple, after the kiss and any scene it became (wpm77),
    ; still in their places, before the reception sets them mingling.
    Int clapping = 0
    If asUnused == "planned" && betrothed != None && _dashNatives >= 28 && \
            SkyrimNetApi.GetConfigBool(CFG(), "weddingApplause", True)
        clapping = Applaud(SNRom_Native.PlanGuests(betrothed))
        Diag(LOG_INFO(), "Wedding: " + clapping + " guests applaud.")
        If clapping > 0
            Utility.Wait(12.0)   ; long enough to be heard (the author, wpm75)
        EndIf
    EndIf
    ReleaseWeddingHold()
    ; THE RECEPTION (wpm68; the author, 2026-10-31): after a planned wedding
    ; everyone who came stays a while, mingling where the couple can talk to
    ; them, and goes their way two hours later (OnWeddingRecall). Otherwise,
    ; or with no one to stay, everyone is free to go now (wpm61): after the
    ; hold, whose release would set their packages going again.
    Int staying = 0
    If asUnused == "planned" && _dashNatives >= 35 && betrothed != None
        staying = SNRom_Native.WeddingReception(betrothed)
    EndIf
    If staying > 0
        String place = SNRom_Native.PlanPlace(betrothed)
        If place == ""
            place = "the wedding"
        EndIf
        String cheered = ""
        If clapping > 0
            cheered = "the guests applaud the newlyweds, and "
        EndIf
        SkyrimNetApi.RegisterPersistentEvent("After the wedding of " + Game.GetPlayer().GetDisplayName() + " and " + \
            betrothed.GetDisplayName() + ", " + cheered + "everyone stays on at " + place + " for a while to celebrate.", \
            betrothed, Game.GetPlayer())
        Diag(LOG_INFO(), "Wedding: the reception begins; " + staying + " stay for two hours.")
    Else
        ReleaseWeddingGoers()
    EndIf
    Actor officiant = SNRom_Native.CeremonyLastOfficiant()
    If betrothed == None || officiant == None
        Return
    EndIf
    String priest = officiant.GetDisplayName()
    ; PLANNED OR ELOPED (Build B): asUnused is "planned" for a planned
    ; wedding, whose rings the planner chose (read now, before the record
    ; changes and the plan goes with the engagement).
    Bool planned = asUnused == "planned"
    String why = "married by " + priest + ", unplanned"
    ; Never another wedding's choices (wpm51): these were set for a planned
    ; wedding and kept, so an elopement after one wore that couple's rings.
    _planRingMetal = -1
    _planBandMetal = -1
    _planBandWide = -1
    _planTheirStyle = -1
    If planned && _dashNatives >= 28
        _planRingMetal = SNRom_Native.PlanRing(betrothed, 0)
        _planBandMetal = SNRom_Native.PlanRing(betrothed, 1)
        _planBandWide = SNRom_Native.PlanRing(betrothed, 2)
        If _dashNatives >= 29
            _planTheirStyle = SNRom_Native.PlanRing(betrothed, 3)
        EndIf
        String place = SNRom_Native.PlanPlace(betrothed)
        why = "married by " + priest
        If place != ""
            why = why + " at " + place
        EndIf
    EndIf
    If ChangeMarriage(betrothed, MARRIAGE_MARRIED(), why, False, officiant, !planned)
        Actor player = Game.GetPlayer()
        SkyrimNetApi.RegisterPersistentEvent(priest + " married " + player.GetDisplayName() + " and " + \
            betrothed.GetDisplayName() + ". Both spoke their vows and said yes.", officiant, player)
    EndIf
    _planRingMetal = -1
    _planBandMetal = -1
    _planBandWide = -1
    If _dashNatives >= 28
        SNRom_Native.PlanClear(betrothed)
    EndIf
EndEvent

Event OnCeremonyRings(String asEventName, String asPlanned, Float afUnused, Form akSender)
    { SNRom_CeremonyRings: the betrothed has put the ring on the player's
      finger, at the wedding's own step (Ceremony.cpp, wpm82). Both wedding
      rings go on now, the planner's choices as at the record, which then
      finds them on and keeps them (WeddingRingFor, once per marriage). In
      wpm81 they went on only at the record, a minute later, and Olfina's
      words "this ring" became SeverActions' GiveItem of a plain Silver Ring. }
    Actor betrothed = akSender as Actor
    If betrothed == None || _dashNatives < 22
        Return
    EndIf
    _planRingMetal = -1
    _planBandMetal = -1
    _planBandWide = -1
    _planTheirStyle = -1
    If asPlanned == "planned" && _dashNatives >= 28
        _planRingMetal = SNRom_Native.PlanRing(betrothed, 0)
        _planBandMetal = SNRom_Native.PlanRing(betrothed, 1)
        _planBandWide = SNRom_Native.PlanRing(betrothed, 2)
        If _dashNatives >= 29
            _planTheirStyle = SNRom_Native.PlanRing(betrothed, 3)
        EndIf
    EndIf
    RingsBecomeWeddingRings(betrothed)
    _planRingMetal = -1
    _planBandMetal = -1
    _planBandWide = -1
    _planTheirStyle = -1
    Diag(LOG_INFO(), "Wedding: the rings exchanged at their step.")
EndEvent

Function CeremonyColdFeet(Actor akActor, String asWhy)
    { Action MarriageColdFeet: the betrothed stops the wedding themselves. They
      stay engaged, and can begin again another day. }
    If akActor == None || !_ready || _dashNatives < 21 || SNRom_Native.CeremonyBetrothed() != akActor
        Return
    EndIf
    ; Everyone who was there remembers this, so it says who, and whose words.
    SNRom_Native.CeremonyStop(akActor.GetDisplayName() + " could not go through with it." + InTheirWords(akActor, asWhy))
EndFunction

Event OnCeremonyEnded(String asEventName, String asWhy, Float afUnused, Form akSender)
    { SNRom_CeremonyEnded: a wedding stopped short (Ceremony.h): a no, cold
      feet, someone leaving, or nobody going on. They stay engaged; everyone
      who saw it knows. }
    ReleaseWeddingHold()
    Actor betrothed = akSender as Actor
    Actor player = Game.GetPlayer()
    ; Married all the same (wpm68): a stray second wedding that stalls tells
    ; no one the couple are not married.
    If betrothed != None && OurMarriage(betrothed) == MARRIAGE_MARRIED()
        Diag(LOG_INFO(), "Ceremony: a wedding for " + betrothed.GetDisplayName() + ", already married, went no further; " + \
            "nothing said of it.")
        Return
    EndIf
    String who = "their betrothed"
    If betrothed != None
        who = betrothed.GetDisplayName()
    EndIf
    String what = player.GetDisplayName() + " and " + who + " were not married after all"
    If asWhy == "left"
        what = what + ": one of them left before it was done"
    ElseIf asWhy == "stalled"
        what = what + ": the wedding went no further"
    ElseIf asWhy != ""
        what = what + ": " + asWhy
    EndIf
    ; Cold feet end in someone's own sentence, which has its own full stop.
    String last = StringUtil.GetNthChar(what, StringUtil.GetLength(what) - 1)
    If last != "." && last != "!" && last != "?"
        what = what + "."
    EndIf
    SkyrimNetApi.RegisterPersistentEvent(what + " They are still engaged.", betrothed, player)
    Diag(LOG_INFO(), "Ceremony: " + what)
EndEvent

; ---- the dashboard's marriage operations -----------------------------------

String Function DivorceByHand(Actor akActor)
    { The dashboard's Divorce: for a marriage in our record that ended where
      nothing saw it. M6 makes divorce a conversation. }
    Int current = OurMarriage(akActor)
    If current != MARRIAGE_MARRIED() && current != MARRIAGE_SEPARATED()
        Return Tr("act.divorce.notMarried", "{0} is not married to you in Relationships' record. A MARAS marriage must be imported first.", akActor.GetDisplayName())
    EndIf
    ; A marriage their own mod made is theirs to end (2.6).
    If _dashNatives >= 39 && SNRom_Native.MarriageElsewhere(akActor)
        Return Tr("act.divorce.elsewhere", "Their marriage is their own mod's. End it there.")
    EndIf
    ChangeMarriage(akActor, MARRIAGE_DIVORCED(), "divorced, by hand from the dashboard")
    Return Tr("act.divorce.done", "You and {0} are divorced.", akActor.GetDisplayName())
EndFunction

String Function SetMarriageElsewhereByHand(Actor akActor, Int aiOn)
    { The card's "Leave marriage to their own mod" (2.6; the author,
      2026-11-04): for a follower whose own mod has a marriage of its own.
      None of ours is offered them - no proposal answered, no engagement, no
      ring, wedding or elopement - and the rest of the bond goes on. A
      marriage their mod makes is recorded once the game's
      PlayerMarriedFaction says so (Marriage::NoteOutsideMarriages). Refused
      for someone engaged or married in Relationships already. }
    If akActor == None || _dashNatives < 39
        Return Tr("act.needsDll", "That needs the Relationships DLL from the same release.")
    EndIf
    String who = akActor.GetDisplayName()
    String why = SNRom_Native.SetMarriageElsewhere(akActor, aiOn != 0)
    If why == "engaged"
        Return Tr("act.elsewhere.engaged", "{0} is engaged to you in Relationships. Call that off first, and their own mod can take it from there.", who)
    ElseIf why == "married"
        Return Tr("act.elsewhere.married", "You and {0} were married by Relationships, so their marriage stays here.", who)
    ElseIf why != ""
        Return Tr("act.elsewhere.failed", "That could not be changed for {0}.", who)
    EndIf
    ApiTouch(akActor)
    If aiOn != 0
        Diag(LOG_INFO(), "Marriage: " + who + "'s marriage is left to their own mod.")
        Return Tr("act.elsewhere.on", "{0}'s marriage is left to their own mod. Relationships will recognise it once it happens.", who)
    EndIf
    Diag(LOG_INFO(), "Marriage: " + who + "'s marriage is Relationships' again.")
    Return Tr("act.elsewhere.off", "Relationships handles {0}'s marriage again.", who)
EndFunction

String Function SetMarriageStateByHand(Actor akActor, Int aiState)
    { Developer: any state, forced. }
    If aiState < 0 || aiState > MARRIAGE_SEPARATED()
        Return "No marriage state " + aiState + "."
    EndIf
    If OurMarriage(akActor) == aiState
        Return akActor.GetDisplayName() + " is already in that state."
    EndIf
    ChangeMarriage(akActor, aiState, "set by hand (developer view)", True)
    Return akActor.GetDisplayName() + " set to state " + aiState + "."
EndFunction

String Function ImportMarasMarriages()
    { Moving from MARAS (M9): what MARAS records - engaged, married, divorced,
      jilted - into our record, forced, once per person. A record we already
      hold is left alone. Every marriage brought over stands; marrying again
      while married is the plugin setting's (marriagePolygamy, 2.5), and a
      household with more than one spouse is told so if it is off. Run with
      MARAS installed. }
    If !MarasPresent()
        Return Tr("act.import.noMaras", "MARAS is not installed, so there is nothing to bring over.")
    EndIf
    ; Safe to run again: anyone already in our record is skipped, so a second
    ; run brings over only what MARAS recorded since the first.
    Bool before = StorageUtil.GetIntValue(None, "SNRom_MarasImported", 0) == 1
    Int married = ImportMarasStatus("married", MARRIAGE_MARRIED())
    Int engaged = ImportMarasStatus("engaged", MARRIAGE_ENGAGED())
    Int divorced = ImportMarasStatus("divorced", MARRIAGE_DIVORCED())
    Int jilted = ImportMarasStatus("jilted", MARRIAGE_BROKEN_OFF())
    StorageUtil.SetIntValue(None, "SNRom_MarasImported", 1)
    ApiFactsChanged()
    String summary = Tr("act.import.done", "Brought over from MARAS: {0} married, {1} engaged.", married, engaged)
    If divorced + jilted > 0
        summary += " " + Tr("act.import.ended", "Also {0} divorced and {1} broken engagements.", divorced, jilted)
    EndIf
    If SpouseCount() > 1 && !SNRom_Native.MaraException()
        Diag(LOG_INFO(), "Import: more than one spouse, and marrying again while married is off in the settings.")
        summary += " " + Tr("act.import.polygamyOff", "Every marriage stands. To marry again while married, turn on Marry More Than One Spouse in the plugin settings.")
    EndIf
    If before && married + engaged + divorced + jilted == 0
        summary = Tr("act.import.again", "Already brought over; MARAS has recorded nothing new since.")
    EndIf
    Diag(LOG_INFO(), "Import from MARAS: " + married + " married, " + engaged + " engaged, " + divorced + \
        " divorced, " + jilted + " jilted (run before: " + before + ").")
    ; From now on Relationships runs marriage. This session's action library
    ; still lacks ours and still has MARAS's: a restart sets both right.
    If _dashNatives >= 28
        SNRom_Native.SetMarasOwns(False)
    EndIf
    SilenceMaras()
    If !before
        summary += " " + Tr("act.import.next", "Relationships runs marriage now. Restart the game to have its marriage actions back; removing MARAS afterwards is the clean finish.")
    EndIf
    Return summary
EndFunction

Int Function ImportMarasStatus(String asStatus, Int aiState)
    Actor[] people = MARAS.GetNPCsByStatus(asStatus)
    Int brought = 0
    Int i = 0
    While i < people.Length
        Actor a = people[i]
        If a != None && OurMarriage(a) == MARRIAGE_NONE()
            If ChangeMarriage(a, aiState, "imported from MARAS (" + asStatus + ")", True)
                brought += 1
            EndIf
        EndIf
        i += 1
    EndWhile
    Return brought
EndFunction

String Function WeddingPrototypeReport()
    { Developer, prototypes P1 and P2: the vanilla wedding quests and
      Destination Weddings as they stand now, written to snrom.log. Reads
      only; it starts and changes nothing. }
    String report = "Wedding report:"
    report += QuestLine("RelationshipMarriage", 0x00074793)
    report += QuestLine("RelationshipMarriageWedding", 0x0007404E)
    report += QuestLine("RelationshipMarriageFIN", 0x00021382)
    report += QuestLine("RelationshipMarriageBreakUp", 0x0007431B)
    report += " | DestinationWeddings.esp " + Game.IsPluginInstalled("DestinationWeddings.esp")
    report += " | MARAS " + MarasPresent() + " | spouses " + SpouseCount() + \
        " | Mara's exception " + SNRom_Native.MaraException()
    Actor[] ours = SNRom_Native.MarriageWithState(MARRIAGE_MARRIED())
    report += " | ours married " + ours.Length
    Diag(LOG_INFO(), report)
    Return report
EndFunction

String Function QuestLine(String asName, Int aiFormId)
    Quest q = Game.GetFormFromFile(aiFormId, "Skyrim.esm") as Quest
    If q == None
        Return " | " + asName + " missing"
    EndIf
    String line = " | " + asName + " running " + q.IsRunning() + " stage " + q.GetStage() + \
        " done " + q.IsCompleted()
    ReferenceAlias love = q.GetAliasByName("LoveInterest") as ReferenceAlias
    If love != None
        Actor who = love.GetActorReference()
        If who != None
            line += " LoveInterest " + who.GetDisplayName()
        Else
            line += " LoveInterest empty"
        EndIf
    EndIf
    Return line
EndFunction

Bool Function SeedRomanticEvidence(Actor akActor)
    { EXPLICIT DECLARATIONS ONLY. Not points, not tier, not rapport, not
      affection - none of those say two people are together, they say the
      relationship has depth, and depth is exactly what a close platonic
      companion of many years also has.

      NOT RELATIONSHIP RANK 4 EITHER, which this used to accept.

      That was the same conflation the seeding table exists to undo. Vanilla has
      exactly one axis and calls its top of it "Lover", so rank 4 has to carry
      both "we are extremely close" and "we are together" at once. This mod
      splits those deliberately - THE SAPPHIRE CASE IS THE WHOLE POINT: a
      Confidant, or even a Friend, may well go to bed with the player for its
      own sake while wanting none of the commitment that Lover implies. Vanilla
      cannot express that; we can, through the authored INTIMACY axis and the
      attraction bypass, and rank 4 must not quietly overrule it.

      So rank 4 seeds DEPTH (1500, Confidant - see SeedTarget) and says nothing
      here. What counts is an actual ceremony: PlayerMarriedFaction, or MARAS
      reporting married/engaged. Those are declarations; a rank is a summary.

      This gates nothing on its own; it only lets the spark assessor look early.
      Someone at rank 4 who really is in love simply reaches that verdict the
      ordinary way, on evidence, after the tenure gate - which costs two game
      days and is exactly the wait the gate was built to impose. }
    Faction married = Game.GetFormFromFile(0x000C6472, "Skyrim.esm") as Faction   ; PlayerMarriedFaction
    If married != None && akActor.IsInFaction(married)
        Return True
    EndIf
    Int ours = OurMarriage(akActor)            ; 2.5: our record, engaged or married
    If ours == MARRIAGE_ENGAGED() || ours == MARRIAGE_MARRIED() || ours == MARRIAGE_SEPARATED()
        Return True
    EndIf
    If MarriageStandsAside()
        If MARAS.IsNPCStatus(akActor, "married") || MARAS.IsNPCStatus(akActor, "engaged")
            Return True
        EndIf
    EndIf
    Return False
EndFunction

Bool Function SeedActor(Actor akActor)
    { Seed ONE follower, once ever. Safe to call repeatedly - it is a no-op
      after it succeeds, and a rejected attempt changes nothing at all.

      RETURNS whether the seed is now SETTLED for this actor, which is not the
      same as "points were awarded": needing none is just as settled as being
      given some. Only a REJECTION is unsettled. SeedNextActor spends its
      one-per-tick budget on that distinction. }
    If akActor == None || !_ready
        Return False
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "seedEnabled", True) == False
        Return False
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_Seeded", 0) == 1
        Return True
    EndIf

    Int target = SeedTarget(akActor)
    Int cap = SkyrimNetApi.GetConfigInt(CFG(), "seedMaxPoints", 2000)
    ; MARRIAGE IS EXEMPT FROM THE CAP, not merely valued highly by it.
    ;
    ; The cap exists so that no amount of accumulated HISTORY can hand out the
    ; top of the ladder. A completed marriage is not accumulated history - it is
    ; a stated fact, and it is the single case the ladder's top rung describes.
    ; Left capped at the default 2000 this whole change would have been inert:
    ; the 2500 would have been clipped straight back to Lover.
    If IsMarriedToPlayer(akActor)
        cap = 2500
    EndIf
    If target > cap
        Diag(LOG_INFO(), "Seeding: " + akActor.GetDisplayName() + " computed " + target + \
            " but the cap is " + cap + " - seeding must never hand out the top of the ladder")
        target = cap
    EndIf

    ; SEED TO A FLOOR, never add on top. Two reasons, and the second is the one
    ; that actually bites: the attempt below is normally REJECTED the first few
    ; times (see the note in ApplyTalkAward - Romantasy snapshots its roster at
    ; load, so an NPC enrolled this session is invisible to it until the next
    ; one), and we retry every tick until it lands. Between the first attempt
    ; and the successful one they may have earned real points from conversation.
    ; Adding a fixed delta would then count that history twice.
    ;
    ; It also makes backfilling the existing roster safe: someone who has
    ; already earned MORE than their history justifies gets nothing rather than
    ; a windfall.
    Int current = PointsOf(akActor)
    Int delta = target - current
    If delta <= 0
        StorageUtil.SetIntValue(akActor, "SNRom_Seeded", 1)
        Diag(LOG_INFO(), "Seeding: " + akActor.GetDisplayName() + " needs none - history justifies " + \
            target + " and they already have " + current)
        SeedRomanticFlag(akActor)
        Return True
    EndIf

    ; NOT ScaleAward: seeding describes a relationship that existed before this mod
    ; was installed. A slow setting must not retroactively shrink someone's past.
    ; From 1.9 the points are ours and this is not refused for being newly
    ; enrolled; the branch below is left for the one refusal that remains
    ; (their points could not be brought over from Romantasy yet).
    Bool applied = ApplyDepth(akActor, delta, "Prior history together", True, "seed") > 0
    If !applied
        ; Not stamped, so the next tick tries again: never seeding someone at
        ; all, silently, is the worse failure.
        Diag(LOG_DEBUG(), "Seeding: the seed for " + akActor.GetDisplayName() + \
            " did not land - will retry on the next check.")
        Return False
    EndIf

    StorageUtil.SetIntValue(akActor, "SNRom_Seeded", 1)
    Diag(LOG_INFO(), "Seeding: " + akActor.GetDisplayName() + " granted " + delta + \
        " pts of prior history, now at " + target + ". Deliberately not pace-scaled.")
    ; Record the rapport this seed CONSUMED. The SeverActions rapport bridge was
    ; designed but never built; if it ever is, it must convert deltas measured
    ; from here rather than from zero, or every point of rapport already spent
    ; on this seed gets paid out a second time.
    Float rapportNow = 0.0
    If SeverActionsPresent()
        rapportNow = SeverActionsNative.Native_GetRapport(akActor)
    EndIf
    StorageUtil.SetFloatValue(akActor, "SNRom_SeedRapportAt", rapportNow)
    Ledger(akActor, "seed", "", delta, 1, "Prior history together")

    ; READ BACK the tier rather than computing it. "500 per tier" is inference
    ; from "2500 to Spouse" and has never been confirmed against Romantasy's
    ; native code. Logging what actually landed is how that finally gets
    ; verified, from real saves, without hardcoding the guess anywhere.
    ; MARAS's affection was logged here for calibration and never used; it
    ; went with MARAS's other reads (2026-11-02).
    Diag(LOG_INFO(), "Seeded " + akActor.GetDisplayName() + " +" + delta + " -> " + \
        PointsOf(akActor) + " pts, tier " + TierOf(akActor) + \
        " (" + TierName(TierOf(akActor)) + "). rapport=" + rapportNow + \
        " rank=" + akActor.GetRelationshipRank(Game.GetPlayer()) + MarasStateLine(akActor))

    SeedRomanticFlag(akActor)
    Return True
EndFunction

Function SeedRomanticFlag(Actor akActor)
    { Separate from the points seed because it must survive the points seed
      being rejected, capped, or already satisfied - none of which say anything
      about whether the game records these two as together. }
    If SeedRomanticEvidence(akActor)
        If StorageUtil.GetIntValue(akActor, "SNRom_SeedRomantic", 0) != 1
            StorageUtil.SetIntValue(akActor, "SNRom_SeedRomantic", 1)
            Diag(LOG_INFO(), "Seeding: the game already records " + akActor.GetDisplayName() + \
                " and the player as together, so they skip the wait before romance can be judged. " + \
                "This does NOT set the spark - the assessor still decides.")
        EndIf
    EndIf

    ; A MARRIAGE SETS THE SPARK DIRECTLY. Everything else leaves it to the
    ; assessor, and that distinction is the whole point of the rule.
    ;
    ; This is NOT the LLM-judged spark seeding the design forbids. That rule
    ; exists because SNRom_Sparked was once-per-NPC-ever and a wrong YES could
    ; not be undone; the evidence here is a completed ceremony the game records,
    ; not a model's reading of a diary. UnsparkActor also exists now, so it is
    ; no longer irreversible.
    ;
    ; And without it the seed is INCOHERENT. Seeding a spouse to 2500 puts them
    ; on tier 5 - which on the platonic ladder reads "some bonds are not
    ; romances and are no smaller for it". That is a fine line for a lifelong
    ; friend and an absurd one for the person you are married to.
    ;
    ; Stance is ACCEPTED for the same reason: the top of the romantic ladder is
    ; gated on the player having agreed, and a wedding is that agreement. Left
    ; UNANSWERED, a spouse would have rendered "what you feel has outgrown
    ; anything you have said aloud, and you have not said it."
    If IsMarriedToPlayer(akActor)
        Bool changed = StorageUtil.GetIntValue(akActor, "SNRom_Sparked", 0) != 1 || \
                       StorageUtil.GetIntValue(akActor, "SNRom_PlayerStance", 0) != STANCE_ACCEPTED()
        StorageUtil.SetIntValue(akActor, "SNRom_Sparked", 1)
        ApiTouch(akActor)
        If StorageUtil.GetFloatValue(akActor, "SNRom_SparkedAt", 0.0) <= 0.0
            StorageUtil.SetFloatValue(akActor, "SNRom_SparkedAt", Utility.GetCurrentGameTime())
            ApiTouch(akActor)
        EndIf
        StorageUtil.SetIntValue(akActor, "SNRom_PlayerStance", STANCE_ACCEPTED())
        ApiTouch(akActor)
        If changed
            Diag(LOG_INFO(), "Seeding: " + akActor.GetDisplayName() + " is MARRIED to the player - " + \
                "romantic ladder and player stance set directly from the ceremony, not judged. " + \
                "No spark assessment needed; there is nothing left to decide.")
        EndIf
    EndIf
EndFunction

Int Function SPOUSE_MIN() Global
    { Points at which Romantasy called someone "Spouse" - Beloved since wpm50,
      which says depth and not a wedding - and the rung the author's ladder
      makes a formal marriage proposal eligible at.

      Stranger to Confidant is free. Crossing into Lover pops the consent
      question. Lover to Spouse is free. Crossing Spouse is what earns the right
      to be asked - and the proposal and its acceptance ARE the consent to marry,
      which is why there is no second question here. }
    Return 2500
EndFunction

Keyword Function IgnoreProposalKeyword() Global
    { MARAS's own exclusion keyword, resolved by editor ID.

      LOGS LOUDLY ON None RATHER THAN RETURNING QUIETLY. MARAS resolves this
      through its own getter (GetIgnoreProposeKeyword), so if they ever rename the
      record our hardcoded string stops matching, Keyword.GetKeyword returns None,
      and a gate that silently stops gating is worse than no gate at all. }
    Return Keyword.GetKeyword("TTM_IgnoreProposal")
EndFunction

Function MaintainProposalGate(Actor akActor)
    { MARAS's own proposals (TTM_IgnoreProposal), by who runs marriage
      (MarriageStandsAside): closed once its marriages are imported, open
      while MARAS runs marriage. Without MARAS there is nothing to do. One
      HasKeyword per call, and a write only when it changes. }
    If akActor == None || !_ready || !MarasPresent()
        Return
    EndIf
    Keyword kw = IgnoreProposalKeyword()
    If kw == None
        Return
    EndIf
    ; Closed once MARAS's marriages are ours; open while MARAS runs marriage.
    Bool closeIt = !MarriageStandsAside()
    If closeIt == akActor.HasKeyword(kw)
        Return
    EndIf
    If closeIt
        PO3_SKSEFunctions.AddKeywordToRef(akActor, kw)
        Diag(LOG_INFO(), "MARAS proposals closed for " + akActor.GetDisplayName() + " - Relationships runs marriage.")
    Else
        PO3_SKSEFunctions.RemoveKeywordFromRef(akActor, kw)
        Diag(LOG_INFO(), "MARAS proposals open for " + akActor.GetDisplayName() + " - MARAS runs marriage until imported.")
    EndIf
EndFunction

Event OnMarasStatusChanged(String asEventName, String asStatus, Float afStatusEnum, Form akSender)
    { MARAS announced a relationship change. TWO statuses matter, and the second
      one was added later - this docstring said "other statuses are ignored:
      engagement is already read at seed time" while the code below had stopped
      ignoring it, which is the sort of comment that gets believed.

      ENGAGED is reversed, always, for anyone (2.5, M2: Relationships owns
      marriage). It is the gate that actually holds; see the note at the branch
      for why enforcement has to happen on an event rather than through
      eligibility, and why engagement rather than marriage is the intercept.

      After the import, everything but that reversal is ignored; what
      follows is the time before it.

      MARRIED re-seeds rather than topping up, because ReseedActor clears the
      stamp and re-runs the whole computation, which will now see the marriage and
      land on Spouse. That re-seed is ASYNCHRONOUS since it became a record read,
      so it can be deferred behind a pending one - which is why ReconcileMarriages
      and not this is what guarantees a spouse reaches the Spouse floor.

      A DIVORCE MUST NOT CLAW POINTS BACK - those were earned, and Romantasy owns
      what a break-up costs. Candidate and jilted are genuinely ignored. }
    ApiFactsChanged()           ; commitment, for the read API
    Actor who = akSender as Actor
    If who == None || !_ready
        Return
    EndIf
    String st = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asStatus))

    ; ONCE ITS MARRIAGES ARE OURS, an engagement MARAS makes anyway is
    ; reversed (the gate that holds; see SilenceMaras). Before the import,
    ; MARAS runs marriage and its engagements stand. The call is MARAS 0.x's
    ; two-argument form; on 2.0 it does not bind, its actions are already
    ; gone, and removing MARAS is the answer.
    If st == "ENGAGED" && !MarriageStandsAside()
        If MARAS.PromoteNPCToStatus(who, "candidate")
            Diag(LOG_INFO(), "Engagement reversed for " + who.GetDisplayName() + \
                " - Relationships runs marriage, so a MARAS engagement does not stand." + MarasStateLine(who))
        Else
            Diag(LOG_ERROR(), "MARAS refused to undo " + who.GetDisplayName() + "'s engagement." + MarasStateLine(who))
        EndIf
        Return
    EndIf
    ; Once its marriages are ours, nothing else MARAS announces is a fact of
    ; ours (2026-11-02).
    If !MarriageStandsAside()
        Return
    EndIf
    If !IsEnrolled(who)
        Return
    EndIf

    If st != "MARRIED"
        Return
    EndIf
    ; A marriage below Spouse means the gate was bypassed - almost certainly a
    ; proposal accepted during paused dialogue, where eligibility never ran.
    ; SAID LOUDLY AND NOT UNDONE: see the note above on what unpicking a
    ; marriage would cost. ReconcileMarriages will still put them at Spouse,
    ; because a recorded marriage outranks the ladder once it exists.
    If PointsOf(who) < SPOUSE_MIN()
        Diag(LOG_ERROR(), "MARRIED BELOW SPOUSE: " + who.GetDisplayName() + " holds " + \
            PointsOf(who) + " pts against a floor of " + SPOUSE_MIN() + \
            ". The proposal gate was bypassed - most likely accepted during paused " + \
            "dialogue, where SkyrimNet skips Papyrus eligibility. Not undone: a " + \
            "recorded marriage is left standing." + MarasStateLine(who))
    EndIf
    Diag(LOG_INFO(), "MARAS reports " + who.GetDisplayName() + \
        " is now married - re-seeding so the Spouse ceiling applies." + MarasStateLine(who))
    ReseedActor(who)
EndEvent

Function RefreshPartnerCount()
    { How many people the player has an ACKNOWLEDGED romance with, cached for
      the bio prompt.

      WHY THE BOND PROMPT NEEDS THIS. The exclusivity block describes what
      another partner WOULD cost - "if they take another partner that is not a
      disappointment to absorb, it is the end of what you have". For a player who
      already has two, that is not a hypothetical, it is a description of the
      present, and the character is being told to defend a line that was crossed
      long ago and survived. Observed 2026-09-06 on Iddra: she agreed to bear the
      player's child knowing there were others, then refused to share him on the
      grounds of a rule she had already been living under.

      ACKNOWLEDGED, NOT MERELY DEEP. Sparked AND the player answered yes. A
      companion nobody has said anything to is not a rival, and counting depth
      alone would make every close friend one.

      ON THE HOUSEKEEPING TICK, NOT PER RENDER. GetRomance is called on every bio
      render; walking a 71-entry roster there would be a per-prompt cost for a
      number that changes a handful of times per playthrough. }
    If !_ready
        Return
    EndIf
    Int n = 0
    Int i = 0
    Int total = StorageUtil.FormListCount(None, "SNRom_Roster")
    While i < total
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && !a.IsDead() && SNRom_Decorators.IsSparked(a) && \
           StorageUtil.GetIntValue(a, "SNRom_PlayerStance", 0) == STANCE_ACCEPTED()
            n += 1
        EndIf
        i += 1
    EndWhile
    If StorageUtil.GetIntValue(None, "SNRom_PartnerCount", -1) != n
        Diag(LOG_INFO(), "Acknowledged partners: " + n + ". The bond prompt uses this " + \
            "so an exclusivity boundary is not described as hypothetical to someone " + \
            "already living with the answer.")
        ApiFactsChanged()
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_PartnerCount", n)
EndFunction

Int Function EXCL_MIGRATION_VERSION() Global
    { Bump this ONLY to run a NEW migration. Changing it re-runs the sweep on
      every existing save, which is a data mutation - so it is a deliberate act,
      not a version number that tracks the mod's. }
    Return 1
EndFunction

Int Function POSSESSIVE_MIN() Global
    { Where the bond prompt's POSSESSIVE band begins ("you need to be the only
      one"). Duplicated from the prompt like CONSUMING_MIN; if the boundary
      moves, both move. }
    Return 63
EndFunction

Int Function CONSUMING_MIN() Global
    { Where the bond prompt's "you cannot share them" band begins. Duplicated
      from the prompt on purpose and flagged here: if that boundary moves, this
      constant and the migration below both have to move with it, and a silent
      divergence would sweep the wrong people. }
    Return 88
EndFunction

Function MigrateLegacyExclusivity()
    { ONE-SHOT. Pulls every roster member at CONSUMING down into POSSESSIVE,
      because values written at that extreme predate the scale being anchored and
      are not trustworthy.

      WHY THIS IS NOT COSMETIC, and it is the whole reason it exists. 1.5.0 gives
      the >= 88 band an "and there are already N others" continuation, and that
      text says the relationship ENDS rather than gets negotiated. Correct for
      someone deliberately authored that way. But measured 2026-09-06: 29 roster
      members sat at 88+, 27 of them at exactly 100, and every single one was
      authored before the calibration landed - while the block that would justify
      it, `Attachment: Cannot Share at All`, had never been applied to anybody.
      Shipping the continuation without this sweep would hand 29 relationships a
      script for ending, on the strength of a number nobody chose. That is worse
      than the version it replaces, which stated the condition abstractly and let
      it lie.

      UNCONDITIONAL, AND THAT IS THE HONEST FORM. The tempting version exempts
      anyone carrying the Cannot-Share block - but Papyrus cannot see bio blocks
      at all (`custom_bio_blocks` is a prompt decorator, not a native), and it
      does not need to: re-authoring reads that block correctly now and restores
      100 for anyone who genuinely holds it. So this claims only what it can
      support - "the old scale's extreme is not evidence" - and leaves the actual
      judgment to a re-author.

      75 IS THE TARGET because it is mid-POSSESSIVE, so it cannot be mistaken for
      a boundary value, and because that band's own others-continuation is the
      MOVABLE one - a real refusal that can still be brought round at a cost.
      Verified in play on Jora at 75 on 2026-09-06, which is the arc these
      characters should have been getting all along.

      RUNS FROM HOUSEKEEPING, NOT BOOTSTRAP, so SweepFollowers has already had a
      pass and the roster is settled before anything is rewritten. Once the stamp
      is set the steady cost is one Int read per housekeeping tick.

      EVERY CHANGE IS LOGGED WITH ITS OLD VALUE, quietly. Quietly because 29
      notifications would be a toast storm that buries the one line worth reading
      - and with the old numbers in the log, a character who should have stayed at
      100 is restored with SetCharacterField rather than guessed at. }
    If StorageUtil.GetIntValue(None, "SNRom_ExclMigration", 0) >= EXCL_MIGRATION_VERSION()
        Return
    EndIf
    ; STAMPED BEFORE THE WORK, not after. A mid-sweep interruption - a load, a
    ; crash, a script lag spike - must not leave this eligible to run again on a
    ; roster it has already half-rewritten, because the second pass would read
    ; the values the first pass wrote and could not tell them apart from
    ; originals. Missing a few actors is recoverable by hand; a partial re-run is
    ; not distinguishable from a correct one.
    StorageUtil.SetIntValue(None, "SNRom_ExclMigration", EXCL_MIGRATION_VERSION())
    Int moved = 0
    Int i = 0
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None
            ; NO IsDead OR IsFollowing FILTER, deliberately, unlike the other
            ; roster sweeps. Those gate live behaviour; this repairs stored data,
            ; and a dismissed companion is exactly who this is for - they are the
            ; ones nobody has got around to re-authoring. A dead one costs a
            ; single Int read.
            ; DEFAULT -1, A SENTINEL, NOT 50. Elsewhere in this script 50 is
            ; the right default to READ for an unauthored actor - it is the
            ; sensible middle. Here it would be a value this function COMPARES,
            ; and a migration that cannot tell "never authored" from "authored
            ; to the middle" is one bump away from rewriting people who have no
            ; stored opinion at all. Read a sentinel, write nothing.
            Int had = StorageUtil.GetIntValue(a, "SNRom_Exclusivity", -1)
            If had >= CONSUMING_MIN()
                StorageUtil.SetIntValue(a, "SNRom_Exclusivity", 75)
                moved += 1
                Diag(LOG_WARN(), "Recalibrated " + a.GetDisplayName() + \
                    " exclusivity " + had + " -> 75. Written under the old " + \
                    "unanchored scale; re-author to restore " + had + \
                    " if it was genuinely meant.", True)
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Exclusivity migration " + EXCL_MIGRATION_VERSION() + \
        " complete: " + moved + " of " + n + " roster members recalibrated.")
    If moved > 0
        Say(moved + " companions had their limits on sharing you re-read - the old readings were unreliable at the extreme.")
    EndIf
EndFunction

Function CheckContentLoaded(Bool abSettled = False)
    { Did SkyrimNet actually load this mod's prompts, triggers and actions?

      THE FAILURE THIS EXISTS FOR IS COMPLETELY SILENT. SkyrimNet Beta 25 stopped
      reading `prompts/`, `config/triggers/` and `config/actions/` and reads a
      plugin library instead - old files are "ignored, not deleted". Install it
      over a mod that only ships the old layout and every line of Papyrus here
      still runs: decorators register, the tick fires, the roster sweeps, the
      hotkeys arm. What is gone is every prompt, so SendCustomPromptToLLM returns
      rc=1 - ACCEPTED, never executed - the callbacks never land, the assessors
      hold their slots until the 90-second timeout, and the bond submodule renders
      nothing at all. Nothing throws. The log looks healthy.

      IsActionRegistered TESTS THE OUTCOME, NOT A PROXY FOR IT, which is why this
      does not sniff the build version. A version test only catches the one cause
      we predicted. Asking whether the action is actually registered catches all
      of them: the wrong layout, a plugin folder rejected because its name does
      not match the manifest id, a single file skipped for a bad extension, a
      manifest that failed validation, a player who deleted something. If the
      answer is no, nothing this mod does will work, whatever the reason.

      ONE ACTION STANDS FOR THE LAYER. RomanceMarkMoment is the workhorse and
      ships in the same folder as the rest; if the layer loaded at all it is
      registered. This is deliberately a coarse test - it answers "is our content
      there", not "is every file there", and the log warns about the latter.

      ASKED AT BOOTSTRAP AND AGAIN ON THE TICK, and only YES latches. The first
      two attempts at this got the cadence wrong in the same direction:
      housekeeping is gated on two GAME HOURS, and even the fast tick needs the
      game unpaused for half a game hour. Both left a player who had just
      installed staring at a log that said nothing at all - which is the silence
      this check exists to end, reproduced faithfully. Measured twice on
      2026-09-11.

      So Bootstrap asks immediately, because the answer is almost always
      available: SKSE plugins load their content long before a quest script
      bootstraps on a game load. The remaining worry was a race against
      SkyrimNet still building its action registry - and the fix for that is not
      to delay the question, it is to not believe a NO. A yes is conclusive and
      latches. A no leaves the state unknown so the next tick asks again, and
      only the tick announces a failure to the player.

      That way the common case reports instantly and the rare race costs one
      extra call, instead of every player paying for a hazard almost none of
      them have.

      PLAYER-FACING, NOT JUST LOGGED. Every other diagnostic here can wait for
      someone to open a file. This one means the mod they installed is doing
      nothing, and they would otherwise play for hours before suspecting it. }
    If _contentSeen != 0
        Return
    EndIf
    If SkyrimNetApi.IsActionRegistered("RomanceMarkMoment")
        _contentSeen = 1
        Diag(LOG_INFO(), "Content layer loaded - RomanceMarkMoment is registered. " + \
            "SkyrimNet build " + SkyrimNetApi.GetBuildVersion() + ".")
        Return
    EndIf
    If !abSettled
        ; NOT AN ANSWER YET. Bootstrap may simply have asked before SkyrimNet
        ; finished registering. Say nothing, change nothing, let the tick decide.
        Return
    EndIf
    _contentSeen = 2
    Diag(LOG_ERROR(), "CONTENT NOT LOADED. SkyrimNet has not registered " + \
        "RomanceMarkMoment, so this mod's prompts, triggers and actions are not " + \
        "reaching it. Everything else will appear to run and nothing will work: " + \
        "LLM calls are accepted and never answered, and companion bios lose their " + \
        "relationship section entirely. SkyrimNet build " + \
        SkyrimNetApi.GetBuildVersion() + ". Relationships 2.0 needs SkyrimNet 0.25.0 " + \
        "(Beta 25) or newer, which reads it from SkyrimNet's external plugin folder; " + \
        "older builds cannot see it at all. On 0.25.0 or newer, reinstalling this mod " + \
        "is the usual fix.")
    Say(Tr("say.contentMissing", "SkyrimNet is not loading Relationships' content - it needs SkyrimNet Beta 25 or newer. See the log."))
EndFunction

Function SweepLoverCeiling()
    { The consent question across the whole roster, not just on whoever
      earned something recently: CheckRomanceQuestion is level-triggered, and
      a romance held short of Lover earns nothing while it waits, so the one
      state the question exists to resolve never reaches Ledger by itself.

      1.x also pulled back here anyone Romantasy's own scoring had carried
      over the line (EnforceLoverCeiling). From 2.0 nothing can carry them
      over - ApplyDepth withholds - so only the question is left. }
    Int i = 0
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && !a.IsDead()
            ; NO IsFollowing OR Is3DLoaded FILTER: the question can be owed to
            ; someone nobody is looking at, and that is who this exists for.
            ;
            ; THIRD TIME THIS EXACT GAP HAS APPEARED IN THIS FILE, which is what
            ; makes it worth stating rather than just fixing. CheckRomanceQuestion
            ; is called only from Ledger, Ledger fires only on a POINT CHANGE, and
            ; a romance held at the rest point earns nothing while it waits - so
            ; the one state the question exists to resolve is the one state that
            ; never re-evaluates it. MaintainProposalGate had it and got
            ; SweepProposalGates; the 1.x Lover ceiling had it and got this
            ; sweep; its neighbour had it all along and I did not look.
            ;
            ; Sybille Stentor, 2026-09-15: 1749 held, 483 banked, 2232 earned,
            ; idle. The corrected test was installed and could not run for her.
            ;
            ; THE RULE, for anything added here later: a gate reached only from
            ; Ledger is a gate that only fires for whoever recently earned
            ; something. If the state it judges can be REACHED BY STANDING STILL,
            ; it needs a place in this walk too.
            CheckRomanceQuestion(a)
        EndIf
        i += 1
    EndWhile
EndFunction

Function SweepProposalGates()
    { Establish the marriage gate across the whole roster, not just on whoever
      happened to earn points recently.

      WHY THIS IS NEEDED. MaintainProposalGate is called from Ledger, which fires
      only on a POINT CHANGE. So the gate was lazily established: measured
      2026-09-01, only one of five tested followers had ever had it evaluated, and
      Camilla Valerius was sitting as a MARAS candidate at 1999 pts with an
      acceptance chance of 0.993 and no keyword on her at all. A gate that exists
      only for whoever recently earned something is not a gate.

      This runs on the housekeeping tick and closes that hole. It also covers the
      case Ledger structurally cannot: a follower who is simply idle, and anyone
      enrolled before this feature existed.

      CHEAP, AND DELIBERATELY SO. MaintainProposalGate reads HasKeyword and
      returns immediately when the state is already correct, so the steady cost is
      one native read per roster entry per housekeeping tick - no writes, no
      GetPoints beyond the one comparison, and nothing at all once every follower
      is settled. The keyword is resolved ONCE here rather than per actor, because
      Keyword.GetKeyword is the only part of this that is not trivially cheap.

      NOT GATED ON FOLLOWING. Unlike ReconcileMarriages, which needs Romantasy to
      accept a point change, this only adds or removes a keyword - so it works for
      anyone on the roster whether or not they are travelling. A spouse waiting at
      home should still not be proposable at 900 points. }
    If !_ready
        Return
    EndIf
    If IgnoreProposalKeyword() == None
        Return                                  ; MaintainProposalGate logs this once
    EndIf
    ; And MARAS's actions, should anything have registered them again.
    If MarasPresent() && !MarriageStandsAside()
        SilenceMaras()
    EndIf
    Int i = 0
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && !a.IsDead()
            MaintainProposalGate(a)
        EndIf
        i += 1
    EndWhile
EndFunction

Function ReconcileMarriages()
    { Heal a spouse who was seeded before MARAS could say they were married.
      ONE CHECK PER CHARACTER PER SAVE LOAD.

      THIS IS THE ONE THAT FIXES AN ALREADY-BROKEN SAVE, and the obvious
      alternative does not. Declining to stamp SNRom_Seeded when a marriage is
      missed cannot work: in the race IsMarriedToPlayer returns FALSE at seed
      time, so there is no fact for such a guard to notice. It cannot detect
      what it cannot see. Only a later re-read can.

      WHY NOT IN Bootstrap. MARAS initialises on load exactly as we do, and
      IsNPCStatus reads its native state. Checking at load would race the same
      way the original seed did and reach the same wrong answer. This runs on the
      housekeeping tick, after the sweep has refreshed follower states.

      THE MARKER IS PER ACTOR AND PER SESSION, not one flag for the whole pass.
      A single flag meant a spouse recruited later in the same session waited for
      the next load. Keyed this way, someone who becomes a follower mid-session
      is checked on the next tick instead.

      AND IT IS CHEAP, because the ordering does the work. An actor already
      checked this session costs one StorageUtil Int read and nothing else - no
      faction lookup, no MARAS call, no GetPoints. Only an unchecked FOLLOWER
      pays for those, at most once per load each.

      FROM 2.0, ANYONE NEAR THE PLAYER (Observers), following or not. The
      follower test was Romantasy's: it refused points to anyone not
      following. Ours land, so a spouse waiting at home is checked when the
      player is home. }
    If !_ready
        Return
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "seedEnabled", True) == False
        Return
    EndIf
    Int session      = StorageUtil.GetIntValue(None, "SNRom_SessionId", 0)
    Int spouseFloor  = 2500
    Int i = 0
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    While i < n
        Actor a = _observers[i]
        ; Cheapest test first: everyone settled this session stops here.
        ; Alive and near the player already (Observers): following stopped
        ; mattering with Romantasy, which refused points to anyone not following.
        If a != None && StorageUtil.GetIntValue(a, "SNRom_MarriageChecked", -1) != session
            StorageUtil.SetIntValue(a, "SNRom_MarriageChecked", session)
            If IsMarriedToPlayer(a)
                Int have = PointsOf(a)
                If have < spouseFloor
                    ; NOT ScaleAward: a correction to prior history, the same
                    ; exemption seeding has. Bond Pace must not shrink a
                    ; marriage that already happened.
                    If ApplyDepth(a, spouseFloor - have, "Married to you", True, "married") > 0
                        Diag(LOG_INFO(), "Marriage reconcile: " + a.GetDisplayName() + \
                            " is married but held only " + have + " pts - raised to " + \
                            spouseFloor + "." + MarasStateLine(a))
                    Else
                        ; Unstamp so the next tick tries again.
                        StorageUtil.SetIntValue(a, "SNRom_MarriageChecked", -1)
                        Diag(LOG_WARN(), "Marriage reconcile: the top-up for " + \
                            a.GetDisplayName() + " did not land. Will retry.")
                    EndIf
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
EndFunction
Actor  _seedActor
String _seedName
; WP-T (2.4): the time-known bucket Papyrus decided at dispatch. The callback
; uses this, not the judge's copy of it.
String _seedKnown
; WP-T: the longest span any source supported, in game days, from the last
; TimeKnown call (BeginSpark's tenure check reads it).
Float _knownDays
; WHEN THE PENDING READ WAS DISPATCHED, in real seconds, so a callback that
; never arrives cannot wedge seeding for the rest of the session. See
; SeedReadInFlight.
Float  _seedSentAt
; HAND-REQUESTED, so the answer is announced on screen instead of only in the
; log. An automatic seed is silent by design - it fires on a housekeeping tick
; the player did not ask for and must not interrupt them. A seed they pressed a
; key for is the opposite: they are standing there waiting for it.
Bool   _seedByHand

Int Function StandingToPoints(String asWord) Global
    { A tier WORD, not a number, for the same reason ArdorWord exists: a judge
      calibrates far better against "confidant" than against 1750.

      FIVE WORDS, NOT FOUR, AND `DEVOTED` IS WHY. The first version stopped at
      CONFIDANT and mapped it to the ceiling, so every strong read landed on the
      same 1999 - "deep and mutual" and "married in all but name" collapsed into
      one answer. That is the bimodal failure this project has already measured
      twice: EXCLUSIVITY offered only endpoints and came back 22-of-55 at the
      top, and INTIMACY skipped its middle value entirely, 1 in 55. A word doing
      double duty is how a scale loses its middle.

      So the top of the range is split. `CONFIDANT` sits mid-rung and `DEVOTED`
      takes the ceiling, which means the judge has to actually decide whether
      this is a deep bond or a love affair in everything but the saying of it.

      THE CEILING IS UNANSWERED_MAX BY DESIGN. The author asked for the seeding
      ceiling to sit just under the Lover floor, so overwhelming evidence lands
      one conversation away from the consent question rather than through it.
      Seeding must never answer, on the player behalf, a question the player is
      supposed to be asked. }
    String w = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asWord))
    If w == "DEVOTED"
        Return UNANSWERED_MAX()                 ; 1999 - one point short of Lover
    ElseIf w == "CONFIDANT"
        Return 1650                             ; mid Confidant (1500-1999)
    ElseIf w == "FRIEND"
        Return 1250                             ; mid Friend (1000-1499)
    ElseIf w == "ACQUAINTANCE"
        Return 750                              ; mid Acquaintance (500-999)
    ElseIf w == "STRANGER"
        Return 200
    EndIf
    Return 0                                    ; unreadable - contributes nothing
EndFunction

Int Function KnownCap(String asKnown) Global
    { The most a seed may credit for how long two people have known each other.

      THE SEED HAD NO CLOCK. Live play does: talk moves a bond at most
      talkDailyCap (200) a game day, one landmark per talkLandmarkDays. The seed
      read what had happened and never when, so an eventful first day scored as
      a deep bond - Sosia Tremellia, 2026-09-21, seeded 1250 (mid Friend) about
      five game hours after she first followed the player, and Daighre 750 a day
      in. The author's rule: someone met less than a day ago is a stranger
      however much happened, and time known has to be a factor at every stage.

      The prompt computes the span from the oldest OWN memory on record and has
      the judge copy it back; this caps only the READ. The rank/rapport floor is
      never capped (it is the game's own record of history), nor is a marriage.
      Each cap is the top of its tier, so a stronger read still lands higher in
      the band than a weaker one instead of both collapsing to the same floor.

      0 means no time limit: MONTHS_OR_MORE, UNKNOWN, or anything unreadable.
      Unreadable must not mean strict - that would under-seed long-known
      characters whenever a response is malformed. The caller logs it. }
    String k = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asKnown))
    If k == "NO_RECORD"
        ; NOTHING RECORDED BETWEEN THEM AT ALL - not even a first meeting. The
        ; author's call, 2026-09-22: take the smallest value rather than the top
        ; of the band, because there is no evidence to place them anywhere
        ; inside it, and the re-read hotkey can lift them later once there is.
        Return 200                              ; the Stranger seed value itself
    ElseIf k == "TODAY_OR_YESTERDAY"
        Return 499                              ; top of Stranger
    ElseIf k == "DAYS"
        Return 999                              ; top of Acquaintance
    ElseIf k == "WEEKS"
        Return 1499                             ; top of Friend
    EndIf
    Return 0
EndFunction

String Function KnownPhrase(String asKnown) Global
    { Why the read was held back, as a clause a player reads in a toast. }
    String k = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asKnown))
    If k == "NO_RECORD"
        Return "nothing is recorded between you yet"
    ElseIf k == "TODAY_OR_YESTERDAY"
        Return "you met today or yesterday"
    ElseIf k == "DAYS"
        Return "you have known each other a few days"
    ElseIf k == "WEEKS"
        Return "you have known each other a few weeks"
    EndIf
    Return "you have not known each other long"
EndFunction

; ---------------------------------------------------------------------------
; TIME KNOWN (2.4, WP-T). A player's companion of a week and a half was capped
; as met-yesterday: the seed dated a relationship from the oldest surviving
; memory, which can be days or months after the first meeting (short meetings
; never become memories; memories get deleted). Measured 2026-10-13 on the
; development save: Silana's first shared event 240 game days ago, her oldest
; memory 123. SkyrimNet gives a template no way to read the full event record -
; the live feed is a few game days deep - so a short cap is now applied only
; when it is PROVEN, and the only proof a template has is that nothing at all
; is recorded (see TimeKnown for why the feed proves nothing more). Everything
; else errs loose, as UNKNOWN always has: a dead clock must not under-seed
; someone long known.
; ---------------------------------------------------------------------------

Float Function KNOWN_EDGE_HOURS() Global
    { How far after the feed's own oldest event a person's oldest shared event
      must be for the meeting to count as inside the window. }
    Return 1.0
EndFunction

String Function KnownScan(Actor akActor)
    { Renders snrom_known_scan for one person: "KNOWNSCAN now feed shared
      nshared mem nmem", in game seconds. "" if the render failed. }
    String out = SkyrimNetApi.RenderTemplate("snrom_known_scan", "npc_formid", akActor.GetFormID() as String)
    Int at = StringUtil.Find(out, "KNOWNSCAN ")
    If at < 0
        Diag(LOG_WARN(), "Time known for " + akActor.GetDisplayName() + ": snrom_known_scan did not render (" + \
            StringUtil.Substring(out, 0, 120) + "). Falling back to memories alone.")
        Return ""
    EndIf
    Return SNRom_Decorators.Trim(StringUtil.Substring(out, at, 200))
EndFunction

Function SetPlayerHistory(Actor akActor, String asText)
    { THE PLAYER'S OWN WORD (2.4, WP-T, the author's idea): their history with
      this person before anything was recorded - "Sapphire and Haruk have been
      off-and-on lovers for years". Kept in the store beside WHY, LIMIT and
      ADDRESS. A seed read takes it as fact, including how long they have known
      each other (PLAYER_STATED lifts the time limit); it never seeds above
      DEVOTED, never skips the consent question, never sets a marriage. Empty
      clears it. Setting it re-reads their record at once, which is the point
      of writing it. }
    If akActor == None
        Return
    EndIf
    String text = SNRom_Decorators.Trim(asText)
    ; NO BRACES: it is rendered into the bond section of their bio, and
    ; SkyrimNet reads any bio section holding "{" as JSON, warning on every
    ; render when it cannot (SeverActions' Bio API guide).
    text = SNRom_Decorators.ReplaceAll(SNRom_Decorators.ReplaceAll(text, "{", "("), "}", ")")
    If StringUtil.GetLength(text) > 400
        text = StringUtil.Substring(text, 0, 400)
    EndIf
    If text == ""
        JsonUtil.UnsetStringValue(StoreFile(), StoreKey(akActor, "History"))
        JsonUtil.Save(StoreFile())
        Diag(LOG_INFO(), "History with you cleared for " + akActor.GetDisplayName() + ".")
    Else
        StoreSetText(akActor, "History", text)
        Diag(LOG_INFO(), "History with you set for " + akActor.GetDisplayName() + ": " + text)
    EndIf
    PushBondText(akActor)
    If text != "" && IsEnrolled(akActor) && !SeedReadInFlight()
        ReseedActor(akActor)
    EndIf
EndFunction

String Function TimeKnown(Actor akActor, String asWhy)
    { The time-known bucket for this person, from every source, logged with
      what each said and which decided. Returns NO_RECORD (the one short cap),
      MONTHS_OR_MORE, or UNPROVEN and PLAYER_STATED, which apply no time limit.
      TODAY_OR_YESTERDAY, DAYS and WEEKS only on SkyrimNet's database's proof
      (natives 13); _knownDays is then the proven upper bound. }
    String who = akActor.GetDisplayName()
    If StoreGetText(akActor, "History") != ""
        Diag(LOG_INFO(), "Time known for " + who + " (" + asWhy + "): PLAYER_STATED - you wrote their history " + \
            "with you, so no time limit applies.")
        Return "PLAYER_STATED"
    EndIf
    Float nowDays = Utility.GetCurrentGameTime()
    Float enrolled = StorageUtil.GetFloatValue(akActor, "SNRom_EnrolledAt", 0.0)
    Float firstLine = StorageUtil.GetFloatValue(akActor, "SNRom_FirstLineAt", 0.0)
    Float recDays = 0.0
    If firstLine > 0.0
        recDays = nowDays - firstLine
    EndIf
    If enrolled > 0.0 && (nowDays - enrolled) > recDays
        recDays = nowDays - enrolled
    EndIf

    Float feedDays = 0.0
    Float memDays = 0.0
    Float sharedDays = 0.0
    Int shared = 0
    Int mems = 0
    Bool inside = False
    Bool scanned = False
    String[] f = StringUtil.Split(KnownScan(akActor), " ")
    If f.Length >= 7 && f[0] == "KNOWNSCAN"
        scanned = True
        Float now = f[1] as Float
        Float feed = f[2] as Float
        Float sharedAt = f[3] as Float
        shared = f[4] as Int
        Float memAt = f[5] as Float
        mems = f[6] as Int
        If now > 0.0
            If feed > 0.0
                feedDays = (now - feed) / 86400.0
            EndIf
            If sharedAt > 0.0
                sharedDays = (now - sharedAt) / 86400.0
                inside = (sharedAt - feed) > KNOWN_EDGE_HOURS() * 3600.0
            EndIf
            If memAt > 0.0
                memDays = (now - memAt) / 86400.0
            EndIf
        EndIf
    EndIf

    ; The longest span any source supports: every one of them is a lower bound.
    Float longest = memDays
    If sharedDays > longest
        longest = sharedDays
    EndIf
    If recDays > longest
        longest = recDays
    EndIf
    _knownDays = longest

    ; NOTHING HERE PROVES A SHORT ACQUAINTANCE. "First seen inside the live
    ; feed" was meant to: measured 2026-10-14, the feed reached 2.2 game days,
    ; and Gwendolyn - recruited 166 days before - was first seen in it 0.13 d
    ; ago, because she had not been near the player for the rest of it. Storjar,
    ; a business partner of 240 days by his journal, was capped as met today by
    ; that rule. And the memories are ranked by relevance to the current scene:
    ; at his seed read they returned one, from the day before; an hour later,
    ; dozens. Every source is a lower bound, so only the absence of all of them
    ; caps anything; the rest erring loose is the rule this section began with.
    ;
    ; SKYRIMNET'S DATABASE (natives 13, SkyrimNetLink.h). Two answers, one of
    ; them usable. Their OLDEST MEMORY, read in date order across every row, is
    ; exact where the template's is not - measured 2026-10-15, Storjar 120.5 d
    ; and Gwendolyn 234 d, against a template reading of none for Storjar - so
    ; it joins the lower bounds above, and a month of it is MONTHS_OR_MORE.
    ; The SHARED-EVENT WINDOWS would make an upper bound - when the all-time
    ; count equals a window's, everything is inside it - but they do not count
    ; what they say: Storjar's 2-day window read 0 with 20 shared events in the
    ; feed's last 0.7 d, and Jala's all-time total read 1 against 8 in the
    ; feed. Until DB_WINDOWS_TRUSTED, they are logged and decide nothing. A
    ; first build read their mismatch as "over a month" and told the seed read
    ; Jala had known the player that long after one meeting.
    String bucket
    String decided
    String db = "not read"
    Float upper = -1.0
    Bool dbRead = False
    If _dashNatives >= 13
        String[] p = StringUtil.Split(SNRom_Native.KnownProof(akActor), " ")
        If p.Length >= 7 && p[0] == "KNOWNPROOF"
            dbRead = True
            Int total = p[2] as Int
            Int in2 = p[3] as Int
            Int in7 = p[4] as Int
            Int in30 = p[5] as Int
            Float oldMem = p[6] as Float
            Float dbMemDays = 0.0
            If oldMem > 0.0
                dbMemDays = (nowDays * 86400.0 - oldMem) / 86400.0
            EndIf
            If dbMemDays > longest
                longest = dbMemDays
                _knownDays = longest
            EndIf
            db = total + " shared events (" + in2 + " in 2 d, " + in7 + " in 7 d, " + in30 + " in 30 d, windows " +                 "trusted: " + DB_WINDOWS_TRUSTED() + "); oldest memory " + Days1(dbMemDays) + " d (API " + p[1] + ")"
            Float evBound = -1.0
            If DB_WINDOWS_TRUSTED() && total > 0
                If total == in2
                    evBound = 2.0
                ElseIf total == in7
                    evBound = 7.0
                ElseIf total == in30
                    evBound = 30.0
                EndIf
            EndIf
            If total == 0 && oldMem <= 0.0 && firstLine == 0.0 && shared == 0 && memDays == 0.0
                bucket = "NO_RECORD"
                decided = "SkyrimNet's database and the live feed hold nothing between you"
            ElseIf longest > 30.0
                bucket = "MONTHS_OR_MORE"
                decided = "the oldest memory or our own record reaches back over a month"
            ElseIf evBound > 0.0
                upper = evBound
                If longest > upper
                    upper = longest
                EndIf
                bucket = KnownBucket(upper)
                decided = "SkyrimNet's database proves it: everything between you is that recent"
            EndIf
        Else
            db = "unavailable (SkyrimNet missing, older than API 10, or not ready)"
        EndIf
    EndIf
    If bucket != ""
        If upper >= 0.0
            _knownDays = upper
        EndIf
    ElseIf !dbRead && scanned && memDays == 0.0 && shared == 0 && firstLine == 0.0
        ; The template's "nothing" only when the database was not read: it can
        ; hold events and memories the template cannot see.
        bucket = "NO_RECORD"
        decided = "nothing recorded between you"
    ElseIf longest > 30.0
        bucket = "MONTHS_OR_MORE"
        decided = "a source reaches back over a month"
    ElseIf !scanned
        bucket = "UNPROVEN"
        decided = "the scan failed, so nothing shows when you first met - no time limit"
    Else
        bucket = "UNPROVEN"
        decided = "every source is a lower bound and none reaches a month, so no time limit"
    EndIf
    Diag(LOG_INFO(), "Time known for " + who + " (" + asWhy + "): " + bucket + " - " + decided + \
        ". Feed: " + shared + " shared events, oldest " + Days1(sharedDays) + " d ago (feed reaches " + \
        Days1(feedDays) + " d, first seen inside it: " + inside + "); oldest memory " + Days1(memDays) + \
        " d (" + mems + "); our record " + Days1(recDays) + " d. Database: " + db + ".")
    Return bucket
EndFunction

Function ClearAddress(Actor akActor)
    { WHAT THEY CALL THE PLAYER, BACK TO NOTHING (2.4). Reported by a player: an
      enrolled character's ADDRESS came back garbled, a model's artifact, and
      the store pins it into every bio render until a conversation changes it -
      which a garbled name makes unlikely. Clearing returns them to how they
      were enrolled: no saved name, nothing rendered. A talk check that hears a
      name set explicitly writes one again (the ADDRESS block in the talk
      path). }
    If akActor == None
        Return
    EndIf
    String was = StoreGetText(akActor, "Address")
    JsonUtil.UnsetStringValue(StoreFile(), StoreKey(akActor, "Address"))
    ; REMEMBERED, SO IT CAN BE UNSAID (measured 2026-10-16). Clearing ours took
    ; "my bear" out of Fridrika's bond section, and she said it again at once:
    ; SkyrimNet's own bio for her says she calls him that, and five of her
    ; recent lines do. 0330 now tells her she no longer does, until a new name
    ; is set (TakeAddress forgets this).
    If was != ""
        JsonUtil.SetStringValue(StoreFile(), StoreKey(akActor, "AddressDropped"), was)
    EndIf
    JsonUtil.Save(StoreFile())
    Diag(LOG_INFO(), akActor.GetDisplayName() + " no longer has a saved name for " +         Game.GetPlayer().GetDisplayName() + " (was: " + was + ").")
    PushBondText(akActor)
EndFunction

String Function ReauthorReplacingBlocks(Actor akActor)
    { THE OVERRIDE (2.4, the author's request). Everywhere else a block the
      player chose is theirs: our own categories leave it alone, one of ours
      they took off is never put back, and authoring offers no pack tab that
      holds one of theirs. This takes off every block in the tabs we pick from
      - Relationships' own, and, while authoring picks others, the pack and
      Arousal tabs it ranks (OtherTabRank) - forgets those records, and
      re-authors, so everything there is chosen fresh. Other tabs are not
      touched (the author's call: only the tabs we pick from).

      SeverActions takes a block off only by its key, and only one applied to
      the person: a block the player wrote themselves has no key, and one given
      through a faction is not theirs alone. Those stay, are named in the
      answer, and keep their tab the player's. What came off is logged, and the
      pack ones go to OthersLifted, so an authoring answer that picks nothing
      puts them back rather than leaving the tabs bare. Returns the answer.

      NOT OUR OWN TABS WHILE THE LIBRARY IS INCOMPLETE. With any of our blocks
      hidden in SeverActions, BioRun applies none of ours to anyone (2.1.1), so
      the first build took Taarie's Expression and Attachment off and nothing
      could put new ones on (2026-10-15). Relationships' tabs, and our records
      of them, are then left exactly as they are, and the answer says why. }
    String whoName = akActor.GetDisplayName()
    If akActor.IsChild()
        AuthorDisposition(akActor)
        Return whoName + " is a child. Their character is written once they are grown."
    EndIf
    If _bioApiVer < 2 || !BioAssignOn()
        ReauthorCharacter(akActor)
        Return Tr("act.replaceNoBlocks", "Writing {0}'s character again. Bio blocks are not managed in this game, so none were replaced.", whoName)
    EndIf
    Bool others = OtherBlocksOn()
    Bool ours = _bioLibraryWhole
    String[] recs = SNRom_SABio.ListApplied(akActor)
    Int n = 0
    If recs
        n = recs.Length
    EndIf
    Int removed = 0
    String removedKeys = ""
    String left = ""
    Int i = 0
    While i < n
        String[] f = StringUtil.Split(recs[i], "	")
        If f.Length >= 3
            String tab = SNRom_Decorators.Upper(f[1])
            Int rank = OtherTabRank(f[1])
            If (ours && StringUtil.Find(tab, "RELATIONSHIPS:") == 0) || (others && rank > 0)
                If f[0] == "direct" && f.Length >= 4 && f[3] != "" && SNRom_SABio.UnapplyKey(akActor, f[3])
                    removed += 1
                    removedKeys += " " + f[3]
                    If rank > 0
                        OthersRemember(akActor, "OthersLifted", f[3])
                    EndIf
                Else
                    If left != ""
                        left += ", "
                    EndIf
                    left += f[2]
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile
    Int c = 0
    While ours && c < 4
        BioRecSet(akActor, c, "")
        c += 1
    EndWhile
    OthersClear(akActor, "OthersOurs")
    OthersClear(akActor, "OthersTaken")
    Diag(LOG_INFO(), "Replacing " + whoName + "'s bio blocks at your request: took off " + removed + ":" +         removedKeys + ". Left on (no key, or given through a faction): " + left + ".")
    ReauthorCharacter(akActor)
    String answer = Tr("act.replaceBlocks", "Took {0} bio blocks off {1}. Their character is being written again, and new blocks follow when the answer comes back.", removed as String, whoName)
    If left != ""
        answer += " " + Tr("act.replaceLeft", "Still on, to take off in SeverActions if you want them gone: {0}.", left)
    EndIf
    If !ours
        answer += " " + Tr("act.replaceOursHeld", "Relationships' own tabs were left as they are: some of our blocks are hidden in SeverActions, and none of ours can be put on anyone until they are restored from its Hidden list.")
        Diag(LOG_WARN(), "Replacing " + whoName + "'s bio blocks: Relationships' own tabs left alone - our library is incomplete in SeverActions, so none of ours could be put back.")
    EndIf
    Return answer
EndFunction

Function TakeAddress(Actor akActor, String asName, String asValue)
    { ADDRESS MAY BE RE-ESTABLISHED IN CONVERSATION. The author's case: the
      player told Sybille, explicitly, to call him "Daddy" from then on. That
      is a real event in the fiction and it should stick without anyone editing
      a file - which SeverActions' custom bio blocks cannot do, since they are
      writable only from PrismaUI. The prompt answers NONE unless one was set
      or changed, so absent or NONE means "unchanged", never "cleared".

      BEFORE THE WEIGHT GATES, AS ALWAYS INTENDED (fixed 2.4). "Call me Daddy"
      may well score NOTHING, and a NOTHING verdict returned before this block
      was reached, so a name given in an otherwise quiet exchange was dropped.

      ONLY WHAT WAS SAID (2.4). A player found an NPC calling them "mommy" from
      a two-month-old memory - the talk check also shows four memories of any
      age - and another found a garbled name. AddressRefusal keeps a name only
      if it is plausibly a name and was said in the conversation judged. }
    String v = AddressClean(asValue)
    If v == "" || SNRom_Decorators.Upper(v) == "NONE"
        Return
    EndIf
    String oldAddress = StoreGetText(akActor, "Address")
    If oldAddress == v
        Return
    EndIf
    String refused = AddressRefusal(akActor, v, _talkSinceSec)
    If refused != ""
        Diag(LOG_WARN(), "Not taken as what " + asName + " calls " + Game.GetPlayer().GetDisplayName() + \
            ": '" + v + "' - " + refused + ". Kept: '" + oldAddress + "'.")
        Return
    EndIf
    StoreSetText(akActor, "Address", v)
    JsonUtil.UnsetStringValue(StoreFile(), StoreKey(akActor, "AddressDropped"))
    ; The dashboard holds ADDRESS too; see PushBondText.
    If _dashText || _dashNatives >= 14
        PushBondText(akActor)
    EndIf
    Diag(LOG_INFO(), asName + " now calls " + Game.GetPlayer().GetDisplayName() + \
        ": " + v + " (was: " + oldAddress + ")")
EndFunction

String Function AddressClean(String asValue) Global
    { Trimmed, without the quotes or end punctuation a model wraps a name in. }
    String v = SNRom_Decorators.Trim(asValue)
    Bool changed = True
    While changed && StringUtil.GetLength(v) > 0
        changed = False
        String c = StringUtil.GetNthChar(v, 0)
        If c == "\"" || c == "'" || c == "*"
            v = SNRom_Decorators.Trim(StringUtil.Substring(v, 1))
            changed = True
        EndIf
        Int n = StringUtil.GetLength(v)
        If n > 0
            c = StringUtil.GetNthChar(v, n - 1)
            If c == "\"" || c == "'" || c == "*" || c == "." || c == ","
                v = SNRom_Decorators.Trim(StringUtil.Substring(v, 0, n - 1))
                changed = True
            EndIf
        EndIf
    EndWhile
    Return v
EndFunction

Int Function ADDRESS_MAX_CHARS() Global
    { A name, or a short contextual one ("Haruk, or Thane in public"). }
    Return 60
EndFunction

String Function ADDRESS_FILLER() Global
    { Words that say nothing about the name itself, upper-case: a contextual
      form's connectives, which also turn up in almost any conversation. }
    Return "|THE|AND|YOU|YOUR|FOR|BUT|NOT|HIS|HER|HIM|THEM|THEY|WITH|WHEN|WHILE|FROM|THAT|THIS|ARE|WAS|ONE|" + \
        "PUBLIC|PRIVATE|ALONE|OTHERS|AROUND|FRONT|COMPANY|SOMETIMES|USUALLY|ONLY|JUST|ALSO|CALL|CALLS|NAME|"
EndFunction

String Function AddressRefusal(Actor akActor, String asValue, Float afSinceSec)
    { "" if asValue may be kept as what akActor calls the player; otherwise
      why not, for the log. Plausibly a name - short, not a sentence - and
      SAID: at least one of its meaningful words, or the whole of it when it
      has none, appears in a line akActor and the player spoke to each other
      since afSinceSec (snrom_address_check, the talk check's own window). A
      check that cannot run refuses: a name nobody can show was said is the
      failure this exists to stop. }
    Int len = StringUtil.GetLength(asValue)
    If len > ADDRESS_MAX_CHARS()
        Return "too long to be a name (" + len + " characters)"
    EndIf
    If StringUtil.Find(asValue, "!") >= 0 || StringUtil.Find(asValue, "?") >= 0 || \
       StringUtil.Find(asValue, ":") >= 0 || StringUtil.Find(asValue, ";") >= 0 || \
       StringUtil.Find(asValue, "{") >= 0 || StringUtil.Find(asValue, ". ") >= 0
        Return "it reads as a sentence, not a name"
    EndIf
    String[] words = StringUtil.Split(asValue, " ")
    If words.Length > 8
        Return "too many words to be a name (" + words.Length + ")"
    EndIf

    ; The meaningful words, upper-cased, each kept raw as well: upper() in
    ; the template folds ASCII only, so a name in another script is matched
    ; as written.
    String filler = ADDRESS_FILLER()
    String[] wantUp = Utility.CreateStringArray(words.Length + 1)
    String[] wantRaw = Utility.CreateStringArray(words.Length + 1)
    Int nWant = 0
    Int i = 0
    While i < words.Length
        String w = AddressClean(words[i])
        String up = SNRom_Decorators.Upper(w)
        If StringUtil.GetLength(w) >= 3 && StringUtil.Find(filler, "|" + up + "|") < 0
            wantUp[nWant] = up
            wantRaw[nWant] = w
            nWant += 1
        EndIf
        i += 1
    EndWhile
    If nWant == 0
        wantUp[0] = SNRom_Decorators.Upper(asValue)
        wantRaw[0] = asValue
        nWant = 1
    EndIf

    String out = SkyrimNetApi.RenderTemplate("snrom_address_check", "npc_formid", akActor.GetFormID() as String)
    If StringUtil.Find(out, "ADDRCHECK") < 0 || StringUtil.Find(out, "NOFORMID") >= 0
        Return "the check of what was said could not run (snrom_address_check: " + \
            StringUtil.Substring(out, 0, 80) + ")"
    EndIf
    String[] lines = StringUtil.Split(out, "\n")
    out = ""                                    ; never live past here: see SAVE_STRING_MAX
    Int seen = 0
    i = 0
    While i < lines.Length
        String line = lines[i]
        Int at = StringUtil.Find(line, "ADDRLINE ")
        If at >= 0
            String rest = StringUtil.Substring(line, at + 9)
            Int sp = StringUtil.Find(rest, " ")
            If sp > 0 && (StringUtil.Substring(rest, 0, sp) as Float) >= afSinceSec
                seen += 1
                String text = StringUtil.Substring(rest, sp + 1)
                Int k = 0
                While k < nWant
                    If StringUtil.Find(text, wantUp[k]) >= 0 || StringUtil.Find(text, wantRaw[k]) >= 0
                        Return ""
                    EndIf
                    k += 1
                EndWhile
            EndIf
        EndIf
        i += 1
    EndWhile
    Return "never said in the conversation judged (" + seen + " lines between you since the last check)"
EndFunction

Bool Function DB_WINDOWS_TRUSTED() Global
    { Whether SkyrimNet's recent shared-event windows (PublicGetRelatedActors)
      count what they say. False: measured 2026-10-15 they read 0 for events
      hours old. See TimeKnown. }
    Return False
EndFunction

String Function KnownBucket(Float afDays) Global
    If afDays <= 2.0
        Return "TODAY_OR_YESTERDAY"
    ElseIf afDays <= 7.0
        Return "DAYS"
    ElseIf afDays <= 30.0
        Return "WEEKS"
    EndIf
    Return "MONTHS_OR_MORE"
EndFunction

String Function Days1(Float afDays) Global
    Return ((((afDays * 10.0) as Int) as Float) / 10.0) as String
EndFunction

Function AssessSeed(Actor akActor)
    { Read the record and say where this relationship already stands.

      WHY THIS EXISTS. Measured 2026-09-01 across 63 seeded followers: rapport
      was exactly 5.0 for 57% of them and rank was 3 for 61 of 63, so SeedTarget
      returned about 200 for almost everyone whatever had happened between them.
      Its docstring called rapport "a persisted number expressing how she
      actually feels, earned in real play" - it was not being earned at all.

      The original design wanted an LLM read of the diary and was talked out of
      it on the grounds that deterministic beats judged WHEN THE DETERMINISTIC
      THING MEASURES THE RIGHT QUANTITY. It did not. This is that read restored,
      against a far richer store than existed when it was dropped.

      ONE PENDING AT A TIME, same discipline as the other three assessors. }
    If akActor == None || !_ready
        Return
    EndIf
    ; SeedReadInFlight, NOT a bare `_seedActor != None`. The slot is released by
    ; the callback, so a read that never came back held it for the whole session
    ; and this - the AUTOMATIC path - would have declined every follower forever
    ; while logging one line per tick. The timeout lives in that function.
    If SeedReadInFlight()
        ; SAY SO. Lisbet was requested while Silana was still pending and this
        ; returned in silence, so the test looked like a failed call rather than
        ; a queue doing its job. One line is the difference.
        Diag(LOG_WARN(), "Seed assessment for " + akActor.GetDisplayName() + \
            " skipped - a read for " + _seedName + " is still pending. Ask again.")
        Return
    EndIf
    _seedActor  = akActor
    _seedName   = akActor.GetDisplayName()
    _seedSentAt = Utility.GetCurrentRealTime()
    String prior = "vanilla relationship rank " + akActor.GetRelationshipRank(Game.GetPlayer())
    If SeverActionsPresent()
        prior = prior + ", SeverActions rapport " + SeverActionsNative.Native_GetRapport(akActor)
    EndIf
    ; WP-T: Papyrus decides how long they have known each other and the prompt
    ; is told, so the prose and KnownCap agree. The player's own word goes in
    ; too, as evidence.
    _seedKnown = TimeKnown(akActor, "seed read")
    String history = StoreGetText(akActor, "History")
    String ctx = "{\"npc_name\":\"" + _seedName + "\"" + \
        ",\"npc_formid\":" + akActor.GetFormID() + \
        ",\"npc_bio\":\"" + Escape(akActor.GetActorBase().GetRace().GetName()) + ", known to the Dragonborn\"" + \
        ",\"npc_prior\":\"" + Escape(prior) + "\"" + \
        ",\"known_bucket\":\"" + _seedKnown + "\"" + \
        ",\"player_history\":\"" + Escape(history) + "\"" + MarasContext(akActor) + LanguageContext() + "}"
    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_seed_assess", VariantName(), ctx, \
        Self, "SNRom_Bridge", "OnSeedAssessed")
    Diag(LOG_INFO(), "Seed assessment sent for " + _seedName + " (rc=" + rc + ")")
    If rc != 1
        ; SAY SO WHEN SOMEONE IS WAITING ON IT. On the housekeeping path a
        ; refused dispatch is a log line and the next tick tries again. On the
        ; hotkey path the player pressed a key and would otherwise be told
        ; nothing at all, which is indistinguishable from a dead keybind.
        If _seedByHand
            Say(Tr("say.rereadNoModel", "Could not reach the model to re-read {0}.", _seedName))
            _seedByHand = False
        EndIf
        _seedActor = None
    EndIf
EndFunction

Bool Function SeedReadInFlight()
    { Is a seed read already out?

      Checked BEFORE dispatching a hand-requested one, because AssessSeed holds
      a single pending slot and declines a second request with nothing but a log
      line - and a hotkey that silently does nothing reads as a broken hotkey
      rather than as a queue doing its job.

      TIMES THE SLOT OUT, and that is not defensive noise. The slot is released
      by the callback, so a response that never arrives - a dropped LLM call, a
      backend that died mid-request - held it for the rest of the session, and
      SeedNextActor would then never seed anyone again. Nothing surfaced that,
      because the automatic path fails quietly by design. The hotkey would have
      turned it into "still reading the record for Lydia" forever.

      NINETY REAL SECONDS is far longer than a read takes and far shorter than a
      play session. Releasing the slot early costs at worst one duplicate read,
      which is harmless: seeding tops up and cannot pay twice. }
    If _seedActor == None
        Return False
    EndIf
    Float waited = Utility.GetCurrentRealTime() - _seedSentAt
    ; Negative means the save was made in a previous launch, since real time
    ; counts from game start - so the pending actor is a stale save value and
    ; there is no read out at all. Same trap as Bootstrap's debounce.
    If waited < 0.0 || waited > 90.0
        Diag(LOG_WARN(), "Seed read for " + _seedName + " never came back (" + waited + \
            "s) - releasing the slot so seeding is not stuck for the session.")
        _seedActor = None
        _seedByHand = False
        Return False
    EndIf
    Return True
EndFunction

Event OnSeedAssessed(String asResponse, Int aiSuccess)
    { SkyrimNet's callback for AssessSeed, named in its dispatch. A thin
      wrapper since WP2: the read itself is SeedAssessed, below, which has many
      exits, and an open dashboard wants the row pushed after whichever one
      runs - a re-read started from the dashboard ends here. }
    Actor who = _seedActor
    SeedAssessed(asResponse, aiSuccess)
    If _dashText || _dashNatives >= 14
        PushBond(who, 0)
    EndIf
EndEvent

Function SeedAssessed(String asResponse, Int aiSuccess)
    { The read comes back as a tier word. Papyrus decides what it is worth.

      TOPS UP, NEVER CLAWS BACK. The author's call, and it is the rule seeding has
      had: if the read lands at or below what they already hold, do nothing.
      Taking points off an established relationship on the strength of one LLM
      call is the one direction that cannot be justified.

      RANK AND RAPPORT SURVIVE AS A FLOOR. SeedTarget still runs and still wins
      where it is higher, so a cautious read cannot lower a Hroki whose rapport
      of 65 already justifies 975. They were only ever meant to be one input
      among several rather than the signal. }
    Actor  who   = _seedActor
    String asked = _seedName
    ; CAPTURED AND CLEARED TOGETHER with the pending actor. Every return path
    ; below reads `announce` rather than the member, so a read that lands while
    ; a second one is being dispatched cannot announce against the wrong name.
    Bool   announce = _seedByHand
    _seedActor = None
    _seedByHand = False
    If who == None || aiSuccess != 1
        ; FALL BACK TO THE DETERMINISTIC SEED rather than leaving them at zero.
        ; Without this, a player whose LLM endpoint is down or rate-limited gets
        ; no seeding at all and every follower sits at Stranger - worse than the
        ; rank-and-rapport table this replaced, which at least answered something.
        Diag(LOG_WARN(), "Seed assessment for " + asked + " failed or returned " + \
            "nothing - falling back to rank and rapport alone.")
        If announce
            Say(Tr("say.rereadEmpty", "The re-read of {0} came back empty. Fell back to rank and rapport.", asked))
        EndIf
        If who != None
            SeedActor(who)
        EndIf
        Return
    EndIf
    String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
    If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
        Diag(LOG_ERROR(), "Seed echo mismatch: asked about " + asked + ", answered as " + \
            echoed + ". Discarded.")
        If announce
            Say(Tr("say.rereadWrongName", "The answer for {0} came back about {1} - discarded.", asked, echoed))
        EndIf
        Return
    EndIf
    String standing = SNRom_Decorators.FieldValue(asResponse, "STANDING:")
    String because  = SNRom_Decorators.FieldValue(asResponse, "BECAUSE:")
    Int byRead = StandingToPoints(standing)
    If byRead == 0
        Diag(LOG_WARN(), "Seed read for " + asked + " returned an unreadable standing: '" + \
            standing + "'. Falling back to rank and rapport alone.")
    EndIf
    ; TIME KNOWN CAPS THE READ - see KnownCap. Before the floor comparison on
    ; purpose: the rank/rapport floor records history the game itself kept and
    ; must stay able to lift someone past a cautious or time-limited read.
    Int readRaw = byRead
    ; WP-T: the bucket Papyrus decided at dispatch wins; the judge's copy is
    ; the fallback for a read sent before 2.4 loaded.
    String known = _seedKnown
    _seedKnown = ""
    If known == ""
        known = SNRom_Decorators.Upper(SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "KNOWN:")))
    EndIf
    Bool married = IsMarriedToPlayer(who)
    Int timeCap = 0
    If !married && SkyrimNetApi.GetConfigBool(CFG(), "seedTimeLimit", True)
        timeCap = KnownCap(known)
        If timeCap == 0 && known != "MONTHS_OR_MORE" && known != "UNPROVEN" && known != "PLAYER_STATED"
            Diag(LOG_WARN(), "Seed read for " + asked + " carried no usable time known (KNOWN: '" + \
                known + "') - no time limit applied.")
        EndIf
    EndIf
    If timeCap > 0 && byRead > timeCap
        byRead = timeCap
    EndIf
    ; What a toast calls the standing. A limited read still names the judge's
    ; word, so "reads as FRIEND" arriving with a Stranger's points is explained
    ; rather than looking like the read was ignored.
    String shown = standing
    If byRead < readRaw
        shown = standing + ", held back - " + KnownPhrase(known)
    EndIf
    Int byOld  = SeedTarget(who)
    Int target = byRead
    If byOld > target
        target = byOld
    EndIf
    Int cap = UNANSWERED_MAX()
    If married
        cap = 2500
    EndIf
    If target > cap
        target = cap
    EndIf
    Int held = PointsOf(who)
    String timeNote = ", known " + known
    If byRead < readRaw
        timeNote = timeNote + " - read " + readRaw + " held to " + byRead + " by time known"
    EndIf
    Diag(LOG_INFO(), "Seed read for " + asked + ": " + standing + " -> " + byRead + \
        " pts" + timeNote + " (rank/rapport floor " + byOld + ", cap " + cap + ", holds " + held + \
        "). Because: " + because)
    If target <= held
        Diag(LOG_INFO(), "Seed read for " + asked + " is at or below what they hold - nothing " + \
            "added. Seeding tops up and never claws back.")
        ; NAMES THE STANDING ANYWAY. "Nothing changed" on its own reads as a
        ; failed keypress; "read as CONFIDANT, already at or above that" is the
        ; same outcome and is obviously an answer.
        If announce
            Say(asked + " reads as " + shown + " - already at or above that, so nothing added.")
        EndIf
        StorageUtil.SetIntValue(who, "SNRom_Seeded", 1)
        SeedRomanticFlag(who)
        Return
    EndIf
    ; NOT ScaleAward: prior history predates this mod, and Bond Pace has no
    ; business retroactively shrinking someone's past. Same exemption SeedActor
    ; carries for the same reason.
    ;
    ; FROM 1.9 NOT REFUSED FOR SOMEONE WHO ISN'T FOLLOWING. Romantasy dropped
    ; these ("skipped Prior history together point adjustment ... not actively
    ; following"): a dashboard re-read of Erdi read DEVOTED three times and
    ; changed nothing. Ours lands wherever they are.
    ; THE JUDGE'S OWN REASON for the history, where it gave one: "Prior
    ; history together" says nothing a dashboard reader could not guess. It
    ; can name feelings nobody has said aloud, so the page shows it in the
    ; developer view only (labels.js, CHANGE.seed).
    String seedWhy = because
    If seedWhy == ""
        seedWhy = "Prior history together"
    EndIf
    If ApplyDepth(who, target - held, seedWhy, True, "seed") > 0
        StorageUtil.SetIntValue(who, "SNRom_Seeded", 1)
        SeedRomanticFlag(who)
        Diag(LOG_INFO(), "Seeded " + asked + " from the record: " + held + " -> " + \
            PointsOf(who) + " pts." + MarasStateLine(who))
        If announce
            Say(asked + " reads as " + shown + ".")
        EndIf
        ; SEEDING DEEP AND SAYING NOTHING ABOUT THE SPARK IS THE HOLE LAILA FELL
        ; THROUGH. A seed of CONFIDANT or above puts someone within one ordinary
        ; award of the Lover floor, and the tick will not look at their spark for
        ; two game days. Ask now.
        ;
        ; The threshold is the Confidant floor rather than the exact exposure
        ; (UNANSWERED_MAX minus awardMaxPoints), because the cost of asking early
        ; is one LLM call and the cost of asking late is a crossing nobody was
        ; offered. Generous on purpose.
        ;
        ; NOT the same as setting SNRom_SeedRomantic. That flag waives the
        ; probation permanently and is reserved for a romance the game records;
        ; this only changes WHEN the question is put. The assessor still decides,
        ; and it is free to answer no.
        If PointsOf(who) >= CONFIDANT_MIN()
            RequestSparkNow(who)
        EndIf
    Else
        Diag(LOG_WARN(), "The seed read for " + asked + " could not be written yet - their " + \
            "Romantasy points did not verify while being brought over (see the line above). " + \
            "It will be reapplied.")
        ; THE ONE OUTCOME A PLAYER CANNOT DIAGNOSE, so it is named rather than
        ; left as silence - the read was correct, it simply could not be written.
        ; From 2.0 the only way here is ImportPoints failing to verify a copy
        ; from Romantasy. What happens is a retry: SNRom_Seeded is still unset,
        ; so the housekeeping tick picks them up again on its own.
        If announce
            Say(asked + " reads as " + standing + ", but it could not be written yet. " + \
                "It will be retried automatically.")
        EndIf
    EndIf
EndFunction

Function ReseedActor(Actor akActor)
    { Clear the once-ever stamp and seed again. ONE argument, so it dispatches
      from the web API.

      Safe by construction rather than by care: SeedActor seeds to a FLOOR, so a
      re-seed can only ever raise someone to what their history justifies. It
      cannot take points away, and it cannot pay twice for the same history -
      whatever they already have is subtracted first.

      Written for the Kayla case. She was seeded on 2026-08-03 by a build whose
      rapport read was against a dead SeverActions key, so her entire target came
      from relationship rank and the rapport half of the estimate was silently
      zero. Anyone seeded by that build deserves the same second look.

      GOES THROUGH THE RECORD READ, not SeedTarget, and that correction is the
      whole point of the function now. This called SeedActor directly, which is
      the rank-and-rapport path - so the one repair a player reaches for after
      fixing someone's bio was the one path that could not see the fix. Rapport
      was 5.0 for 57% of 63 followers and rank was 3 for 61 of them, so a
      re-seed would have recomputed about 200, found it below what they held,
      and reported success having read nothing that was written.

      AssessSeed keeps SeedActor as its own failure fallback, so an endpoint
      that is down still answers something rather than nothing. }
    If akActor == None || !_ready
        Return
    EndIf
    Int had = PointsOf(akActor)
    StorageUtil.UnsetIntValue(akActor, "SNRom_Seeded")
    Diag(LOG_INFO(), "Re-seeding " + akActor.GetDisplayName() + " (currently " + had +         " pts) - reading the record again")
    AssessSeed(akActor)
EndFunction

; ===========================================================================
; The crosshair hotkeys - re-read, re-author, enroll - live in the DLL from 2.0
;
; RegisterForKey takes a SCAN code and SkyrimNet's hotkey widget stores a
; VIRTUAL key, so the re-read key set to End (VK 35) armed H (scan 35). The
; DLL converts, takes a modifier for each key, and follows the settings within
; seconds (native/src/Hotkey.h, WP8). On a press it sends SNRom_Hotkey with the
; key's name and the actor under the crosshair; OnHotkey routes it here.
;
; The re-read needs no confirmation: a seed only ever raises someone to what
; their history justifies. The re-author rewrites who someone is and discards
; their drift, and its confirmation is moved to BIND time: reauthorKey ships
; unbound, so a destructive press needs a key bound on purpose. Enrolling is
; what the player asked for, and is undone from the dashboard.
; ===========================================================================

Event OnHotkey(String asEventName, String asKey, Float afNumArg, Form akSender)
    { The DLL's crosshair keys. akSender is whoever was under the crosshair at
      the press, or None. }
    Actor who = akSender as Actor
    If asKey == "reread"
        ReseedUnderCrosshair(who)
    ElseIf asKey == "reauthor"
        ; ONE A MINUTE PER CHARACTER. A press re-rolls a whole character, and a
        ; key shared with something else - a scene menu, once - repeats it at
        ; every press. A second press inside the minute is refused, out loud.
        If who != None && Utility.GetCurrentRealTime() - StorageUtil.GetFloatValue(who, "SNRom_ReauthorKeyAt", -1000.0) < 60.0 && \
           Utility.GetCurrentRealTime() >= StorageUtil.GetFloatValue(who, "SNRom_ReauthorKeyAt", -1000.0)
            Say(Tr("say.reauthorTooSoon", "{0} was re-authored less than a minute ago. Press again later if you mean it.", who.GetDisplayName()))
            Return
        EndIf
        If who != None
            StorageUtil.SetFloatValue(who, "SNRom_ReauthorKeyAt", Utility.GetCurrentRealTime())
        EndIf
        ReauthorUnderCrosshair(who)
    ElseIf asKey == "enroll"
        String refused = EnrollByHand(who)
        If refused != ""
            Say(refused)
        Else
            Say(Tr("say.enrolled", "{0} is enrolled. Their character is being written.", who.GetDisplayName()))
        EndIf
    EndIf
EndEvent

; ===========================================================================
; The dashboard - SkyrimNetRelationships.dll, optional
;
; The DLL hosts the dashboard page in Meridian UI and owns its hotkey (design
; 6.5, 7.1). Papyrus only hands it the dashboard settings, once per bootstrap;
; the DLL keeps them current itself by watching the settings file SkyrimNet
; saves (native/src/Settings.cpp), so nothing here polls for them. Nothing else
; here calls it, and nothing here may come to need it.
; ===========================================================================

Bool Function DashboardDllPresent() Global
    { PAPYRUS CANNOT TEST WHETHER A NATIVE EXISTS. Calling SNRom_Native without
      the DLL logs a Papyrus error and returns 0 or False, which looks exactly
      like a real refusal - so every call is gated on this first.

      Global, uncached, like SeverActionsPresent: it runs once per bootstrap,
      never per actor. }
    Return SKSE.GetPluginVersion("SkyrimNetRelationships") > 0
EndFunction

Int Function DashboardKeyWanted() Global
    { A VIRTUAL-KEY code, unlike the two keys above: the setting is SkyrimNet's
      hotkey widget, which captures a keypress and stores it as VK, and the DLL
      converts it natively - the job HotkeyCode's note says Papyrus should never
      attempt. 0, the shipped value, is unbound: the author's call, because the
      keys free in vanilla are the ones other mods have already taken. }
    Return SkyrimNetApi.GetConfigInt(CFG(), "dashboardHotkey", 0)
EndFunction

Bool Function DeveloperViewWanted() Global
    { The dashboard's developer view (design 7.6): off, the page shows only what
      the player could know. }
    Return SkyrimNetApi.GetConfigBool(CFG(), "dashboardDeveloperView", False)
EndFunction

String Function DashboardScaleWanted() Global
    { The dashboard's scale as the settings panel names it: Auto, or 75% to
      200%. Handed to the DLL by name; see SNRom_Native.SetDisplaySettings. }
    Return SkyrimNetApi.GetConfigString(CFG(), "dashboardScale", "Auto")
EndFunction

String Function DashboardTextSizeWanted() Global
    { The dashboard's text size as the settings panel names it: Normal, Large or
      Larger. On top of the scale. }
    Return SkyrimNetApi.GetConfigString(CFG(), "dashboardTextSize", "Normal")
EndFunction

String Function DashboardModifierWanted() Global
    { The dashboard key's modifier as the settings panel names it: None, Left
      Shift, Right Shift, Left Ctrl, Right Ctrl, Left Alt or Right Alt. A select,
      so it arrives as the option's name; DashboardModifierVK turns it into what
      the DLL takes. }
    Return SkyrimNetApi.GetConfigString(CFG(), "dashboardHotkeyModifier", "None")
EndFunction

Int Function DashboardModifierVK(String asName) Global
    { A dashboardHotkeyModifier option as the VIRTUAL KEY of that side of the
      keyboard, which is what SNRom_Native.SetDashboardHotkey takes: 0 for None,
      160 to 165 for the six others. The same table as kModifiers in the DLL's
      Hotkey.cpp, which the DLL's settings watcher uses; the two and the
      manifest's options must agree.

      -1 for anything else, which the DLL refuses rather than binding the bare
      key: a key that opens without the modifier the player chose is a guess.
      Papyrus string comparison ignores case, and so does the DLL's. }
    If asName == "" || asName == "None"
        Return 0
    ElseIf asName == "Left Shift"
        Return 160
    ElseIf asName == "Right Shift"
        Return 161
    ElseIf asName == "Left Ctrl"
        Return 162
    ElseIf asName == "Right Ctrl"
        Return 163
    ElseIf asName == "Left Alt"
        Return 164
    ElseIf asName == "Right Alt"
        Return 165
    EndIf
    Return -1
EndFunction

Function ArmDashboard()
    { Hands the dashboard settings to the DLL, once per bootstrap, so they hold
      from the first load even if the DLL cannot read the settings file.

      NOT FROM THE TICK. The DLL watches the file SkyrimNet rewrites whenever
      its panel saves, and applies a change within seconds - see Settings.cpp
      in native/src. Re-arming from OnUpdateGameTime took minutes to notice a
      change, and put more Papyrus on the tick, where the aim is less. The
      re-read and re-author keys are different, because Papyrus registers
      those itself - see OnHotkey. }
    ; Zeroed first, so every call site's gate reads "no" until the checks below
    ; say otherwise - including in a save made with a DLL that is gone now.
    _dashNatives = 0
    StorageUtil.SetIntValue(None, "SNRom_NativesV", 0)
    ; THE DLL IS REQUIRED FROM 2.0 (design 6.7): the dashboard, the hotkeys,
    ; the held tier notices, the bond history and who-is-near all live in it.
    ; Without it the mod still scores and gates - every native has a Papyrus
    ; fallback or is skipped - but the player must be told, once a load, in
    ; words that say what to check.
    If !DashboardDllPresent()
        Diag(LOG_ERROR(), "SkyrimNetRelationships.dll did not load. Relationships 2.0 needs it: " + \
            "check that it is installed, with SKSE and Address Library for this game version.", True)
        Say("SkyrimNetRelationships.dll did not load - no dashboard, hotkeys or bond history. " + \
            "Check SKSE and Address Library for this game version.")   ; no DLL, so no table to read
        Return
    EndIf
    ; OLDER DLL, NEWER SCRIPTS. Version 1's SetDashboardHotkey took the key
    ; alone and these scripts pass two; version 2 has no read model, so the
    ; dashboard would open on an empty roster forever; version 3 has no
    ; SetDisplaySettings, so the dashboard's size could not be set. Each failure
    ; would read like something else. The gates below that ask for 3 still
    ; hold: _dashNatives is 0 or at least 4.
    Int natives = SNRom_Native.Version()
    If natives < 28
        Diag(LOG_ERROR(), "SkyrimNetRelationships.dll is older than these scripts (natives v" + natives + \
            ", these need v28). Install the DLL from the same release.", True)
        Say(Tr("say.dllOlder", "SkyrimNetRelationships.dll is older than the scripts - install both from the same release."))
    EndIf
    If natives < 5
        Return
    EndIf
    _dashNatives = natives
    StorageUtil.SetIntValue(None, "SNRom_NativesV", natives)   ; for Tr, which is Global
    ; READ NOW, WHILE SKYRIMNET ANSWERS. The refresh runs while the dashboard
    ; has the game paused and may not ask it anything; see OnDashboardRefresh.
    ; A kin-guard setting changed mid-session reaches the dashboard's
    ; foreclosure at the next load - display only, the gate itself reads it live.
    DashboardCacheStore()
    _dashKinGuard = SNRom_Decorators.KinGuardOn() as Int
    ; Plugin presence cannot change mid-session, and asking per refresh is a
    ; frame each (Game.IsPluginInstalled).
    _dashMaras = MarasPresent()
    _dashSever = SeverActionsPresent()
    Int vk = DashboardKeyWanted()
    String modName = DashboardModifierWanted()
    Int modVK = DashboardModifierVK(modName)
    Bool dev = DeveloperViewWanted()
    SNRom_Native.SetDeveloperView(dev)
    ; The dashboard's size, by the options' names. A name the DLL
    ; does not know leaves that setting as it was, and the DLL logs which.
    String scaleName = DashboardScaleWanted()
    String textName = DashboardTextSizeWanted()
    If !SNRom_Native.SetDisplaySettings(scaleName, textName)
        Diag(LOG_WARN(), "Dashboard scale '" + scaleName + "' or text size '" + textName + \
            "' is not one of the options; see SkyrimNetRelationships.log.")
    EndIf
    If SNRom_Native.SetDashboardHotkey(vk, modVK)
        If vk > 0
            Diag(LOG_INFO(), "Dashboard hotkey armed on virtual key " + vk + ", modifier " + modName + \
                " (natives v" + natives + ", developer view " + dev + ").")
        Else
            Diag(LOG_INFO(), "Dashboard hotkey not set (dashboardHotkey = 0) - choose one under " + \
                "Dashboard in the settings panel.")
        EndIf
    ElseIf modVK < 0
        ; REFUSED, NOT GUESSED, the modifier this time: binding the bare key
        ; would open the dashboard without the modifier the player chose.
        Diag(LOG_WARN(), "Dashboard hotkey NOT bound: modifier '" + modName + "' is not one of the " + \
            "options. Choose one under Dashboard in the settings panel.")
        Say(Tr("say.badModifier", "That dashboard modifier can't be used - choose another in the settings."))
    Else
        ; REFUSED, NOT GUESSED. The DLL found no keyboard scan code for this key
        ; and bound nothing; binding the nearest number is how End became H.
        Diag(LOG_WARN(), "Dashboard hotkey NOT bound: virtual key " + vk + " has no keyboard " + \
            "scan code. Choose another key under Dashboard in the settings panel.")
        ; AND SAID ON SCREEN, because the player chose that key and is about to
        ; press it; a refusal only in the log reads as a key that does nothing.
        ; Every bootstrap while it stays set, which is the same as saying it
        ; still does not work.
        Say(Tr("say.badKey", "That dashboard key can't be used - choose another in the settings."))
    EndIf
EndFunction

Function DashboardCacheStore()
    { The live store and the playthrough id, as the dashboard's refresh reads
      them. Both come from SkyrimNet, which the refresh may not ask (see
      OnDashboardRefresh), so they are read here: at every bootstrap, and by
      StartFreshStore and AdoptLegacyStore, the only things that move the store
      mid-session. EnsureSaveId decides the store once per bootstrap, before
      ArmDashboard runs. }
    _dashPlaythrough = PlaythroughId()
    _dashStore = StoreFile()
EndFunction

Int[] Function DashboardPoints(Actor akActor) Global
    { THE ONE PLACE THE DASHBOARD READS POINTS: [0] points held, [1] the tier
      -3 to 5 (DashboardTier), [2] points banked by the consent gate while the
      question waits.

      OURS FROM 1.9 (WP4): PointsOf is a StorageUtil read, so a refresh no
      longer makes Romantasy's frame-waiting GetPoints call once per bond -
      that call was nearly all of the 2.5-3 s a refresh took. An actor the
      one-time import has not reached yet still reads Romantasy's number
      through PointsOf. It only reads: nothing on the dashboard's path writes
      a point. }
    Int[] pts = new Int[3]
    pts[0] = PointsOf(akActor)
    pts[1] = DashboardTier(pts[0])
    pts[2] = StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0)
    Return pts
EndFunction

Int Function DashboardTier(Int aiPoints) Global
    { The tier the dashboard shows: TierForPoints, signed (2.2, WP-N), so the
      page and the game can never disagree about which rung someone is on -
      Disliked, Resentful and Enemy included. No frame-waiting call (design
      7.3, "Measured in play"). }
    Return TierForPoints(aiPoints)
EndFunction

Int Function DashMinutes(Float afGameTime) Global
    { A game time as whole game minutes, for the dashboard's Int array; -1 for
      never, which is how every one of these keys reads when unset (0.0). }
    If afGameTime <= 0.0
        Return -1
    EndIf
    Return (afGameTime * 1440.0) as Int
EndFunction

Int[] Function DashboardNumbers(Actor akActor) Global
    { ONE ACTOR'S NUMBERS, as SNRom_Native.PutBondNumbers takes them.

      THE ORDER IS enum Number IN native/src/Model.h, which cites this function.
      Change one, change both: the DLL refuses an array of the wrong length, and
      a reordering it cannot see would put one value in another's place.

      STORAGEUTIL READS ONLY - points included, since WP4 made them ours
      (PointsOf; until the import reaches someone, their number is still read
      from Romantasy). The first
      version asked the engine, MARAS and SeverActions here too, about twenty
      calls per bond that each waited a frame: 55 seconds for 122 bonds
      (design 7.3, "Measured in play"). Now the DLL reads the engine itself, and
      OnDashboardRefresh fetches MARAS and SeverActions once per refresh.
      Following, commitment and foreclosure are worked out by display copies in
      the DLL (native/src/Display.cpp); the gates keep calling Papyrus.

      NO SKYRIMNET CALL, NO DIAG, NO JSONUTIL: it runs inside
      OnDashboardRefresh, while the dashboard has the game paused. }
    Int[] n = new Int[27]
    Int[] pts = DashboardPoints(akActor)
    n[0] = pts[0]                                                                       ; kPoints
    n[1] = pts[1]                                                                       ; kTier
    n[2] = pts[2]                                                                       ; kBanked
    n[3] = DashMinutes(StorageUtil.GetFloatValue(akActor, "SNRom_LastFollowingAt", 0.0)) ; kLastFollowingAt
    n[4] = StorageUtil.GetIntValue(akActor, "SNRom_AutoEnrolled", 0)                    ; kAutoEnrolled
    n[5] = StorageUtil.GetIntValue(akActor, "SNRom_Enrolled", 0)                        ; kEnrolledFlag
    n[6] = StorageUtil.GetIntValue(akActor, "SNRom_PlayerStance", 0)                    ; kStance
    n[7] = StorageUtil.GetIntValue(akActor, "SNRom_AskPending", 0)                      ; kAskPending
    n[8] = StorageUtil.GetIntValue(akActor, "SNRom_Sparked", 0)                         ; kSparked
    n[9] = SparkDecided(akActor) as Int                                                 ; kSparkDecided
    n[10] = DashMinutes(StorageUtil.GetFloatValue(akActor, "SNRom_SparkedAt", 0.0))     ; kSparkedAt
    n[11] = DashMinutes(StorageUtil.GetFloatValue(akActor, "SNRom_LastSparkCheck", 0.0)) ; kLastSparkCheck
    n[12] = DashMinutes(StorageUtil.GetFloatValue(akActor, "SNRom_EndedAt", 0.0))       ; kEndedAt
    n[13] = StorageUtil.GetIntValue(akActor, "SNRom_Seeded", 0)                         ; kSeeded
    n[14] = StorageUtil.GetIntValue(akActor, "SNRom_DispositionAuthored", 0)            ; kAuthored
    n[15] = SNRom_Decorators.IntimacyRank(StorageUtil.GetIntValue(akActor, "SNRom_PhysMinTier", 4)) ; kIntimacy
    n[16] = StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2)                          ; kArdor
    n[17] = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50)                   ; kExclusivity
    n[18] = StorageUtil.GetIntValue(akActor, "SNRom_Orientation", 3)                    ; kOrientation
    n[19] = StorageUtil.GetIntValue(akActor, "SNRom_OrientationKnown", 0)               ; kOrientationBasis
    n[20] = SNRom_Decorators.IsPlayerKin(akActor) as Int                                ; kPlayerKin
    ; 2.1 (WP-A), for the read API (native/src/Api.cpp). DLL natives v10.
    n[21] = DashMinutes(StorageUtil.GetFloatValue(akActor, "SNRom_FirstSeenFollowing", 0.0)) ; kFirstSeenFollowing
    n[22] = StorageUtil.GetIntValue(akActor, "SNRom_PhysMinTier", 4)                    ; kPhysMinTier
    n[23] = StorageUtil.GetIntValue(akActor, "SNRom_PhysAttrBypass", 0)                 ; kAttrBypass
    n[24] = (StorageUtil.GetFloatValue(akActor, "SNRom_AttractionRatio", 0.0) * 1000.0) as Int ; kAttractionMilli
    ; 2.2 (WP-N): the highest tier they ever held, for Estranged.
    n[25] = StorageUtil.GetIntValue(akActor, "SNRom_PeakTier", -9)                      ; kPeakTier
    n[26] = StorageUtil.GetIntValue(akActor, "SNRom_BioHasBits", 0)                     ; kBioHasBits (2.4)
    Return n
EndFunction

String[] Function DashboardText(Actor akActor, String asStoreName) Global
    { ONE ACTOR'S TEXT, as SNRom_Native.PutBondText takes it: [0] WHY, [1] LIMIT,
      [2] ADDRESS. THE ORDER IS enum Text IN native/src/Model.h, which cites
      this function. No name: GetDisplayName waits a frame, and the DLL reads
      the name from the engine itself.

      asStoreName is the store ArmDashboard cached, because StoreFile() asks
      SkyrimNet for the playthrough id and this runs while the game is paused.

      The form id comes from SNRom_Native.FormIdOf, which answers without
      waiting for a frame, rather than akActor.GetFormID(), which StoreKey
      would otherwise call once per field: a full refresh reads 122 bonds.

      NO LIKES OR DISLIKES. Romantasy's name game statistics and do not carry
      into Relationships (the author, 2026-09-30); phase 5's own preferences,
      against our vocabulary, are the ones the dashboard will show. }
    Int id = SNRom_Native.FormIdOf(akActor)
    String[] t = new String[5]
    t[0] = StoreGetText(akActor, "Why", asStoreName, id)
    t[1] = StoreGetText(akActor, "Limit", asStoreName, id)
    t[2] = StoreGetText(akActor, "Address", asStoreName, id)
    t[3] = StoreGetText(akActor, "History", asStoreName, id)   ; 2.4, WP-T
    t[4] = StoreGetText(akActor, "AddressDropped", asStoreName, id)   ; 2.4, ClearAddress
    Return t
EndFunction

Function PushBondText(Actor akActor)
    { A TEXT WRITER'S PUSH. Once a full refresh has answered this session
      (_dashText), the DLL holds everyone's name, WHY, LIMIT and ADDRESS, and it
      never asks for them again until the next load - every later open refreshes
      only the numbers. So each function that writes that text pushes the actor
      it wrote, here: one native call, as generation 0, which the DLL shows at
      once if the dashboard is open.

      CALLERS CHECK _dashText FIRST, so the only cost when nobody opens the
      dashboard is that Bool (kickoff WP2, e). This checks the version gate as
      well, like every native call site.

      The writers, and the grep that finds them, are listed in the WP2 pull
      request: every StoreSetText of Why, Limit or Address, and the two store
      repairs, which change which store all of it is read from. }
    If _dashNatives >= 3 && akActor != None
        SNRom_Native.PutBondText(0, akActor, DashboardText(akActor, _dashStore))
    EndIf
EndFunction

Function DashboardPutFacts(Int aiGeneration)
    { What the DLL's display copies need from other mods, fetched ONCE per
      refresh with their batch calls and handed over in one native
      (SNRom_Native.PutRefreshFacts). Asking per bond was IsNPCStatus three
      times and Native_GetIsFollower once, each waiting a frame.

      - MARAS.GetNPCsByStatus for "married", "engaged" and "candidate". Each is
        exactly the set its IsNPCStatus tests (both read the same set in MARAS's
        NPCRelationshipManager), less forms that are not loaded, which a
        roster member always is.
      - SeverActions' Native_GetActiveFollowerRoster, and whether it leads
        followers (SeverLeadsFollowers). Native_GetIsFollower, which
        FollowingBy asks, reads isFollower in SeverActions' store; the active
        roster is that minus the dead (its own docstring), and FollowingBy
        never counts the dead (2.7), so the dead need not be sent.
      - The kin guard ArmDashboard read. }
    Actor[] married
    Actor[] engaged
    Actor[] candidates
    ; Only while MARAS runs marriage; an import mid-session takes effect at
    ; the next refresh, not the next load.
    Bool marasFacts = _dashMaras && MarriageStandsAside()
    If marasFacts
        married = MARAS.GetNPCsByStatus("married")
        engaged = MARAS.GetNPCsByStatus("engaged")
        candidates = MARAS.GetNPCsByStatus("candidate")
    EndIf
    Actor[] severActive
    Bool severLeads = False
    If _dashSever
        severActive = SeverActionsNativeExt.Native_GetActiveFollowerRoster()
        ; Read per refresh, not per load: the player can change it in
        ; SeverActions' settings mid-session.
        severLeads = SNRom_SABio.FollowerFrameworkMode() == 0
    EndIf
    SNRom_Native.PutRefreshFacts(aiGeneration, _dashKinGuard > 0, marasFacts, married, engaged, candidates, \
        _dashSever, severActive, severLeads)
EndFunction

Function PushAllBondText()
    { Everyone's text again, and the playthrough: for StartFreshStore and
      AdoptLegacyStore, which switch the store every line is read from. One call
      per roster member, like a full refresh, but only when a player runs one of
      those repairs with the dashboard live. }
    If _dashNatives < 3
        Return
    EndIf
    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None
            SNRom_Native.PutBondText(0, a, DashboardText(a, _dashStore))
        EndIf
        i += 1
    EndWhile
    SNRom_Native.PutPlaythrough(0, _dashPlaythrough, _dashStore, StorageUtil.GetIntValue(None, "SNRom_SaveId", 0))
EndFunction

Function PushBond(Actor akActor, Int aiGeneration)
    { One actor's whole row, numbers and text. For a page action (generation
      -1, answered by ActionDone, which sends the snapshot) and for the LLM
      callbacks a long-running action ends in (generation 0, shown at once if
      the dashboard is open). Not for the refresh, which pushes its own. }
    If _dashNatives < 3 || akActor == None
        Return
    EndIf
    SNRom_Native.PutBondNumbers(aiGeneration, akActor, DashboardNumbers(akActor))
    SNRom_Native.PutBondText(aiGeneration, akActor, DashboardText(akActor, _dashStore))
EndFunction

Bool Function DashboardDeveloperOp(String asOp) Global
    { The developer tools in ui/relationships/actions.js (developer: true), and
      in the DLL's op table. Each bypasses a gate that is the design, so both
      sides refuse them unless the developer view is on. }
    Return asOp == "RequestSparkNow" || asOp == "UnsparkActor" || asOp == "ForceDriftReview" || \
        asOp == "CheckDisplay" || asOp == "SetMarriageState" || \
        asOp == "WeddingReport"
EndFunction

String Function CheckDashboardDisplay()
    { DEVELOPER TOOL: "Check the display against the rules". Runs the REAL
      IsFollowing, CommitmentState and RomanceApplicability for every bond and
      hands each answer to the DLL, which works out its display copy of the same
      three (native/src/Display.cpp) at the same moment and logs every
      disagreement to SkyrimNetRelationships.log, with the name, the field and
      both values. Returns the line the page shows.

      WHY IT EXISTS. The dashboard draws following, commitment and foreclosure
      from those copies, because asking Papyrus per bond cost 55 seconds for
      122 bonds (design 7.3, "Measured in play"). The author wants to see in
      play that the copies agree before trusting them; this is that evidence.

      LIKE FOR LIKE. The batch sets are fetched fresh first, as a refresh
      fetches them, and each bond's StorageUtil values are pushed just before
      its answer, so the copy and the rules see the same facts. The kin guard
      is read once and handed to both.

      SLOW ON PURPOSE: it pays the old per-bond cost, about a minute with 120
      bonds. It runs only when asked from the dashboard; nothing runs it
      automatically. }
    _dashKinGuard = SNRom_Decorators.KinGuardOn() as Int
    DashboardPutFacts(-1)
    Int checked = 0
    Int disagreements = 0
    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None
            SNRom_Native.PutBondNumbers(-1, a, DashboardNumbers(a))
            disagreements += SNRom_Native.CheckBond(a, IsFollowing(a), CommitmentState(a), \
                SNRom_Decorators.RomanceApplicability(a, _dashKinGuard))
            ; THE NATIVE DECORATORS AGAINST PAPYRUS'S (2.4), field by field.
            If _dashNatives >= 14
                SNRom_Native.PutBondText(-1, a, DashboardText(a, ""))
                disagreements += SNRom_Native.CheckDecorators(a, SNRom_Decorators.GetRomance(a), \
                    SNRom_Decorators.PhysicalOk(a))
            EndIf
            checked += 1
        EndIf
        i += 1
    EndWhile
    ; A String on the left, so the rest concatenates rather than adds.
    Return (checked as String) + " bonds checked, " + disagreements + \
        " disagreements (see SkyrimNetRelationships.log)."
EndFunction

Event OnDashboardAction(String asEventName, String asOp, Float afRequestId, Form akSender)
    { A page action, from SkyrimNetRelationships.dll (kickoff WP2, d). The DLL
      has already checked asOp against its own fixed table; this maps it again,
      through this one, to the function actions.js names beside it. The page
      is data and never names a function.

      akSender is the actor, as a form: never a form id in a string. The Int
      arguments come from SNRom_Native.ActionArgs, never parsed from text.

      THE ROW, THEN THE ANSWER. The actor's row is pushed first (generation -1)
      and ActionDone second, because ActionDone is what makes the DLL send the
      page its result and a fresh snapshot.

      LONG-RUNNING ACTIONS SAY "STARTED". The re-read, re-author and preference
      repair finish in an LLM callback; their wrappers push the row when it
      lands (OnSeedAssessed, OnDispositionAuthored), and the DLL tells the page.

      Calls each function as it is. None of them changes the consent gate, and
      none is changed here (brief 2; design 13.4). }
    If _dashNatives < 3
        Return
    EndIf
    Int requestId = afRequestId as Int
    Actor who = akSender as Actor
    If !_ready
        SNRom_Native.ActionDone(requestId, False, "Relationships has not started, so nothing was done.")
        Return
    EndIf
    ; THE SECOND LOCK on the developer tools. The DLL refused them already
    ; unless the developer view is on; this reads the setting itself, because a
    ; page can be edited.
    If DashboardDeveloperOp(asOp) && !DeveloperViewWanted()
        SNRom_Native.ActionDone(requestId, False, "That is a developer tool, and the developer view is off.")
        Return
    EndIf
    Bool forPlaythrough = asOp == "StartFreshStore" || asOp == "AdoptLegacyStore" || asOp == "CheckDisplay" || \
        asOp == "RestoreOurBioBlocks" || asOp == "ImportMaras" || \
        asOp == "WeddingReport"
    If !forPlaythrough && who == None
        SNRom_Native.ActionDone(requestId, False, "They could not be found in the game right now.")
        Return
    EndIf
    String whoName = ""
    If who != None
        whoName = who.GetDisplayName()
    EndIf
    String answer = ""
    If asOp == "ReseedActor"
        ; NO FOLLOW REQUIREMENT FROM 1.9. Until WP4 this was refused for anyone
        ; not following: Romantasy moved points only for an active follower, so
        ; a re-read of Erdi (2026-09-29) read DEVOTED three times and changed
        ; nothing. The points are ours now and land wherever they are.
        ;
        ; AssessSeed holds one read at a time and turns a second away with only
        ; a log line; say so here instead of "started".
        If SeedReadInFlight()
            SNRom_Native.ActionDone(requestId, False, "A read for " + _seedName + \
                " is still out. Try again when it comes back.")
            Return
        EndIf
        ReseedActor(who)
        answer = "Reading " + whoName + "'s record again. This updates when the answer comes back."
    ElseIf asOp == "ReauthorCharacter"
        Int[] reArgs = SNRom_Native.ActionArgs(requestId)
        If reArgs.Length >= 1 && reArgs[0] == 1
            answer = ReauthorReplacingBlocks(who)
        Else
            ReauthorCharacter(who)
            answer = "Writing " + whoName + "'s character again. This updates when the answer comes back."
            If who.IsChild()
                answer = whoName + " is a child. Their character is written once they are grown."
            EndIf
        EndIf
    ElseIf asOp == "SetCharacterField"
        Int[] fieldArgs = SNRom_Native.ActionArgs(requestId)
        If fieldArgs.Length < 2
            SNRom_Native.ActionDone(requestId, False, "Correct one trait needs a trait and a value.")
            Return
        EndIf
        SetCharacterField(who, fieldArgs[0], fieldArgs[1])
        answer = "Corrected one of " + whoName + "'s traits."
    ElseIf asOp == "SetPlayerHistory"
        String history = SNRom_Native.ActionText(requestId)
        SetPlayerHistory(who, history)
        If SNRom_Decorators.Trim(history) == ""
            answer = Tr("act.historyCleared", "Cleared your history with {0}.", whoName)
        Else
            answer = Tr("act.historySaved", "Saved your history with {0}. Their record is being read again with it.", whoName)
        EndIf
    ElseIf asOp == "UndoChange"
        Int[] undoArgs = SNRom_Native.ActionArgs(requestId)
        If undoArgs.Length < 3
            SNRom_Native.ActionDone(requestId, False, "Undo needs the change: where it is, its points and its total.")
            Return
        EndIf
        answer = UndoChange(who, undoArgs[0], undoArgs[1], undoArgs[2])
    ElseIf asOp == "ClearAddress"
        ClearAddress(who)
        answer = Tr("act.addressCleared", "{0} no longer has a saved name for you.", whoName)
    ElseIf asOp == "EnrollActor"
        String refused = EnrollByHand(who)
        If refused != ""
            SNRom_Native.ActionDone(requestId, False, refused)
            Return
        EndIf
        answer = whoName + " is enrolled. Their character is being written, and their record read, " + \
            "in the next few minutes."
    ElseIf asOp == "UnenrollActor"
        UnenrollActor(who)
        SNRom_Native.DropBond(who)
        SNRom_Native.ActionDone(requestId, True, whoName + " is off the roster and no longer observed.")
        Return
    ElseIf asOp == "StartFreshStore"
        StartFreshStore()
        answer = "This playthrough now has its own store. Nothing was deleted."
    ElseIf asOp == "AdoptLegacyStore"
        AdoptLegacyStore()
        answer = "This playthrough is back on the main store."
    ElseIf asOp == "RestoreOurBioBlocks"
        answer = RestoreOurBioBlocks()
    ElseIf asOp == "RequestSparkNow"
        RequestSparkNow(who)
        answer = "Asked the spark assessor about " + whoName + ". It declines on its own if they " + \
            "already have a verdict or are not loaded; the next open shows the result."
    ElseIf asOp == "UnsparkActor"
        UnsparkActor(who)
        answer = whoName + " is back on the platonic ladder, with every point kept."
    ElseIf asOp == "ForceDriftReview"
        ; No field from the page keeps the rotation, as ForceDriftReview documents.
        Int[] driftArgs = SNRom_Native.ActionArgs(requestId)
        Int field = -1
        If driftArgs.Length > 0
            field = driftArgs[0]
        EndIf
        ForceDriftReview(who, field)
        answer = "Asked for a drift review of " + whoName + ". The next open shows the result."
    ElseIf asOp == "CheckDisplay"
        answer = CheckDashboardDisplay()
    ElseIf asOp == "EndWalk"
        answer = EndWalkByHand(who)
    ElseIf asOp == "Divorce"
        answer = DivorceByHand(who)
    ElseIf asOp == "SetMarriageElsewhere"
        Int[] elsewhereArgs = SNRom_Native.ActionArgs(requestId)
        Int elsewhereOn = 0
        If elsewhereArgs.Length > 0
            elsewhereOn = elsewhereArgs[0]
        EndIf
        answer = SetMarriageElsewhereByHand(who, elsewhereOn)
    ElseIf asOp == "ImportMaras"
        answer = ImportMarasMarriages()
    ElseIf asOp == "SetMarriageState"
        Int[] stateArgs = SNRom_Native.ActionArgs(requestId)
        If stateArgs.Length < 1
            SNRom_Native.ActionDone(requestId, False, "Set marriage state needs a state.")
            Return
        EndIf
        answer = SetMarriageStateByHand(who, stateArgs[0])
    ElseIf asOp == "WeddingReport"
        answer = WeddingPrototypeReport()
    ElseIf asOp == "EditWeddingPlan"
        Int[] planArgs = SNRom_Native.ActionArgs(requestId)
        If planArgs.Length < 1
            SNRom_Native.ActionDone(requestId, False, "Changing the wedding plan needs what to change.")
            Return
        EndIf
        answer = EditWeddingPlanByHand(who, planArgs, SNRom_Native.ActionText(requestId))
    Else
        SNRom_Native.ActionDone(requestId, False, "This version of the scripts has no operation " + asOp + ".")
        Return
    EndIf
    If who != None
        PushBond(who, -1)
    EndIf
    SNRom_Native.ActionDone(requestId, True, answer)
EndEvent

Event OnDashboardRefresh(String asEventName, String asScope, Float afGeneration, Form akSender)
    { SkyrimNetRelationships.dll asks for the roster: every time the dashboard
      opens (design 7.3, the WP2 transport). The page is already showing what
      the DLL held; this pushes one call per roster member into its read model,
      then says RefreshDone, and the DLL sends the page the result.

      asScope "full" (the first open after a load) also pushes everyone's text
      and the playthrough; "numbers" pushes only the numbers, which every open
      refreshes. afGeneration numbers this refresh, so the DLL can drop an
      answer to one it has stopped waiting for.

      THREE THINGS IT MUST NOT DO, because the dashboard has the game paused:
      - Utility.Wait, which does not return while the game is paused;
      - write to JsonUtil;
      - call SkyrimNet's API, which SkyrimNet has been seen refusing while the
        game is paused. That rules out Diag too, since every Diag line reads the
        log level from SkyrimNet. The DLL logs the outcome and how long it took.

      "NOT READY" IS AN ANSWER. Said instead of an empty roster, so the page
      can tell the player the mod has not started rather than that nobody is
      on it. }
    ; Not armed this session (no DLL, or too old): nothing to answer. The DLL
    ; tells the page it heard nothing.
    If _dashNatives < 3
        Return
    EndIf
    ; NEVER A VARIABLE CALLED "generation". The game keeps one spelling of a word,
    ; whichever it meets first, and lightning looks up "Generation" by exact
    ; spelling: our lower-case one left Sparks and its like without their bolts
    ; (2.0.0 to 2.6.1; reported on Nexus, 2026-12). package.ps1 checks for it.
    Int refreshNo = afGeneration as Int
    If !_ready
        SNRom_Native.RefreshDone(refreshNo, 0, "not ready: Relationships has not started. " + \
            "SNRom_Integration.esl (or .esp) is missing or out of date (see snrom.log).")
        Return
    EndIf
    Bool withText = asScope == "full"
    String fromStore = _dashStore
    ; ONCE PER REFRESH, NOT PER BOND: what MARAS and SeverActions know, with
    ; their batch calls, for the DLL's display copies.
    DashboardPutFacts(refreshNo)
    Int pushed = 0
    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None
            SNRom_Native.PutBondNumbers(refreshNo, a, DashboardNumbers(a))
            If withText
                SNRom_Native.PutBondText(refreshNo, a, DashboardText(a, fromStore))
            EndIf
            pushed += 1
        EndIf
        i += 1
    EndWhile
    If withText
        SNRom_Native.PutPlaythrough(refreshNo, _dashPlaythrough, fromStore, \
            StorageUtil.GetIntValue(None, "SNRom_SaveId", 0))
        _dashText = True
    EndIf
    SNRom_Native.RefreshDone(refreshNo, pushed, "ok")
EndEvent

String Function EnrollmentPendingReason(Actor akActor)
    { Why this person is not being observed YET, in words that match what the
      player can see. Returns "" when they are fully enrolled and scoreable.

      WHY THIS EXISTS. Both hotkeys said "X is not being observed - only
      followers are" for every unenrolled actor, which is true of the mod and
      false to the player: they are pointing at a companion who is plainly
      following them, so the sentence reads as a bug. Reported 2026-09-07 on
      Irgnir, who was genuinely not enrolled - noticed following at gd 153.45,
      stopped following at gd 163.10 which reset her waiting period, and never
      noticed again in the 44 game days since. The refusal was correct. The
      explanation was not, and there was nothing in it to act on.

      FOUR STATES, NOT ONE, and this is the same mistake this project keeps
      making: a gate that cannot tell "no" from "not yet" tells the player
      neither. Enrolled-and-scoreable; enrolled but invisible to Romantasy until
      a reload; following and serving the waiting period; not noticed at all.
      Every one of them has a different thing for the player to do, and three of
      the four are just waiting.

      ONE HELPER FOR BOTH KEYS so the wording cannot drift apart, and the tenure
      numbers are read live from the same config the gate itself reads - a
      hardcoded "2 hours" here would quietly lie the moment anyone tuned it. }
    If akActor == None
        Return "Point at someone first."
    EndIf
    If IsEnrolled(akActor)
        Return ""
    EndIf
    Bool ours = StorageUtil.GetIntValue(akActor, "SNRom_Enrolled", 0) == 1
    If ours
        ; ENROLLED BY US, INVISIBLE TO ROMANTASY. Documented at the enrollment
        ; site: a runtime AddToFaction is not seen until the next load, so
        ; GetLevel stays 0 for the rest of the session. Nothing is wrong and
        ; nothing needs fixing - it needs a reload, which is worth saying rather
        ; than leaving as an apparent refusal.
        Return akActor.GetDisplayName() + " was enrolled this session - reload before their standing can be scored."
    EndIf
    If !IsFollowing(akActor)
        Return akActor.GetDisplayName() + " is not enrolled - only followers are enrolled, once they have followed you a while."
    EndIf
    Float firstSeen = StorageUtil.GetFloatValue(akActor, "SNRom_FirstSeenFollowing", 0.0)
    Float wait = SkyrimNetApi.GetConfigFloat(CFG(), "enrollmentDelayHours", 2.0)
    If firstSeen <= 0.0
        Return akActor.GetDisplayName() + " has not been noticed following yet - they are picked up on the next check."
    EndIf
    Float left = wait - ((Utility.GetCurrentGameTime() - firstSeen) * 24.0)
    If left < 0.0
        ; A NEGATIVE REMAINDER means the clock ran backwards - an older save
        ; loaded - and the sweep will settle it on its own pass. Do not report a
        ; negative wait, and do not claim they are ready either.
        Return akActor.GetDisplayName() + " is waiting to be enrolled - the next check will settle it."
    EndIf
    Return akActor.GetDisplayName() + " is still new - enrolled once they have been with you " + wait + " game hours, about " + left + " to go."
EndFunction

Function Say(String asText)
    { One player-facing line. Distinct from Diag's optional notification, which
      mirrors the LOG and is off by default: these are answers to a keypress and
      must appear whatever the log settings say. }
    Debug.Notification("[Relationships] " + asText)
EndFunction

Function ReseedUnderCrosshair(Actor akTarget)
    { Point at anyone enrolled, press the key, and their standing is read again from
      the record as it now stands.

      WHY THIS EXISTS. Fixing the material is the advice this mod gives - correct
      the bio, write the missing diary entry, apply a block - and none of it
      moves a standing that was already written down. The re-read was reachable
      only by hand-assembling a POST to SkyrimNet's web API with the actor's
      FormID, which is not a repair a player will perform.

      EVERY REFUSAL BELOW SAYS WHY. A hotkey that declines in silence is
      indistinguishable from one that is not bound, and the player has no log
      open. The asynchronous answer arrives in OnSeedAssessed, which announces
      all four of its outcomes when the request came from here. }
    If !_ready
        Say(Tr("say.notReady", "Not ready - Relationships has not started this session."))
        Return
    EndIf
    Actor who = akTarget
    If who == None
        Say(Tr("say.pointFirst", "Point at someone first."))
        Return
    EndIf
    If who == Game.GetPlayer()
        Say(Tr("say.thatIsYou", "That is you."))
        Return
    EndIf
    If who.IsDead()
        Say(Tr("say.dead", "{0} is dead.", who.GetDisplayName()))
        Return
    EndIf
    If !IsEnrolled(who)
        ; NOT ENROLLED IS NOT AN ERROR, and saying "no" without saying "yet"
        ; invites a second and third press. The reason is deferred to
        ; EnrollmentPendingReason because there are four of them and the flat
        ; version contradicted what the player could see.
        ;
        ; THIS KEY KEEPS THE STRICT TEST. A re-read writes POINTS, and Romantasy
        ; cannot receive them for someone it has not seen since the last load -
        ; so "enrolled by us this session" is genuinely not good enough here,
        ; and the reason string says so in those words.
        Say(EnrollmentPendingReason(who))
        Return
    EndIf
    If SeedReadInFlight()
        Say(Tr("say.rereadBusy", "Still reading the record for {0} - try again in a moment.", _seedName))
        Return
    EndIf
    ; SET BEFORE THE DISPATCH, because AssessSeed reports its own refusal and
    ; reads this to decide whether to announce it. Cleared on every path out of
    ; OnSeedAssessed and on a refused dispatch, so it cannot leak into the next
    ; automatic seed and make it noisy.
    _seedByHand = True
    Say(Tr("say.rereading", "Re-reading the record for {0}...", who.GetDisplayName()))
    ReseedActor(who)
EndFunction

Function ReauthorUnderCrosshair(Actor akTarget)
    { Point at someone, press the OTHER key, and their character is written
      again from scratch - orientation, intimacy, ardor, exclusivity, WHY, LIMIT
      and ADDRESS.

      WHY THIS EXISTS, and it is a different need from the re-read. The re-read
      fixes a STANDING that was scored before the material improved. This fixes
      a CHARACTER that was authored before the material improved - and no amount
      of re-reading touches it, because points and personality are written by
      two different calls. Measured 2026-09-05: 45 of 136 authored characters
      hold exclusivity 100, nearly all of them from before the axis was
      anchored to named bands, and every one of them will keep refusing to share
      the player forever unless something rewrites the number. Reaching that
      repair meant hand-assembling a POST with a hex FormID, which is not
      something a player does.

      ROUTES TO ReauthorCharacter, NOT ReauthorDisposition, and that choice is
      load-bearing rather than incidental. ReauthorDisposition ADDS preferences
      on every run and they cannot be removed across a reload, so a player who
      pressed this a few times on the same companion would inflate what she
      cares about until nothing about her stood out - the tool would degrade
      exactly the characters it was reached for. Character-only re-authoring is
      idempotent in the way that matters: press it twice and you get one
      character, not one character and six new hobbies.

      NO IsFollowing GUARD, unlike ReseedUnderCrosshair, and the difference is
      real rather than an oversight. The re-read must refuse a dismissed
      follower because Romantasy scores active followers only and will reject
      the points write. Authoring writes this mod's own fields plus preference
      factions, and enrollment - not travelling - is what those need. A roster of
      companions waiting at home is the population this exists for, so refusing
      them would refuse the actual case.

      IT LOGS WHAT IT IS ABOUT TO OVERWRITE. There is no undo, and a mistaken
      press with the crosshair a few degrees off would otherwise be silent and
      permanent - the wrong companion quietly rerolled, discovered weeks later
      as "she has not felt like herself". The old values in the log will not
      restore her, but they name what was lost and they can be typed back in by
      hand, which is the difference between a bad afternoon and a lost
      character. }
    If !_ready
        Say(Tr("say.notReady", "Not ready - Relationships has not started this session."))
        Return
    EndIf
    Actor who = akTarget
    If who == None
        Say(Tr("say.pointFirst", "Point at someone first."))
        Return
    EndIf
    If who == Game.GetPlayer()
        Say(Tr("say.thatIsYou", "That is you."))
        Return
    EndIf
    If who.IsDead()
        Say(Tr("say.dead", "{0} is dead.", who.GetDisplayName()))
        Return
    EndIf
    ; ACCEPTS OURS-THIS-SESSION, unlike the re-read above, and the asymmetry is
    ; the same one as the IsFollowing difference: this writes THIS MOD's fields
    ; and preference factions, none of which route through Romantasy's scoring,
    ; so an enrollment Romantasy cannot see yet is no obstacle at all. Refusing
    ; here would block re-authoring a companion for a whole session over a
    ; limitation that has nothing to do with authoring.
    If !IsEnrolled(who) && StorageUtil.GetIntValue(who, "SNRom_Enrolled", 0) != 1
        Say(EnrollmentPendingReason(who))
        Return
    EndIf
    ; ALREADY IN FLIGHT OR ALREADY QUEUED, and this refusal is about waste
    ; rather than safety. AuthorDisposition queues rather than drops, so a
    ; second press would not be lost - it would be honoured, spending a second
    ; LLM call to overwrite the answer the first one is still fetching. The
    ; player pressing twice means "did that work?", not "do it twice".
    If _pendingActor == who
        Say(Tr("say.reauthorBusy", "Already re-authoring {0} - the answer takes a few seconds.", who.GetDisplayName()))
        Return
    EndIf
    If StorageUtil.FormListFind(None, "SNRom_AuthorQueue", who) >= 0
        Say(Tr("say.reauthorQueued", "{0} is already queued for re-authoring.", who.GetDisplayName()))
        Return
    EndIf
    ; LLM AUTHORING TURNED OFF MAKES THIS KEY MEANINGLESS, and caught here
    ; rather than downstream for a specific reason: AuthorDisposition answers
    ; that setting by calling ApplyArchetype, which is also the failure funnel -
    ; so letting it through would announce "the read failed" for a read nobody
    ; ever attempted, and send the player looking for a network problem they do
    ; not have. Refusing up front names the actual cause, which is a setting
    ; they can change.
    If SkyrimNetApi.GetConfigBool(CFG(), "enrollmentLlmPreferences", True) == False
        Say(Tr("say.authoringOff", "LLM-authored personalities are switched off in the settings - there is nothing to re-author with."))
        Return
    EndIf
    If who.IsChild()
        Say(who.GetDisplayName() + " is a child. Their character is written once they are grown.")
        Return
    EndIf
    ; THE RECORD OF WHAT IS BEING DISCARDED, written before the dispatch so it
    ; is in the log even if the call fails or the game ends in the next second.
    Int minTier = StorageUtil.GetIntValue(who, "SNRom_PhysMinTier", 4)
    String orient = SNRom_Decorators.OrientationWord(who)
    If orient == ""
        orient = "unknown"
    EndIf
    ; FILE ONLY, both of these. The player already gets a short Say below; this
    ; is the record for afterwards, and pushing it through the notification
    ; mirror would clip it into uselessness and bury the Say behind it.
    Diag(LOG_WARN(), "Re-authoring " + who.GetDisplayName() + " BY HOTKEY. Overwriting" + \
        " orientation=" + orient + \
        ", intimacy=" + SNRom_Decorators.IntimacyWordFromTier(minTier) + \
        ", ardor=" + StorageUtil.GetIntValue(who, "SNRom_Ardor", 2) + \
        " (" + SNRom_Decorators.ArdorWord(StorageUtil.GetIntValue(who, "SNRom_Ardor", 2)) + ")" + \
        ", exclusivity=" + StorageUtil.GetIntValue(who, "SNRom_Exclusivity", 50) + \
        ". There is no undo.", True)
    ; The WHY on its own line - it is prose, it is the part with no numeric
    ; equivalent to type back in, and it is what identifies the character that
    ; was here if the press was a mistake.
    String oldWhy = StoreGetText(who, "Why")
    If oldWhy != ""
        Diag(LOG_WARN(), "Discarded WHY for " + who.GetDisplayName() + ": " + oldWhy, True)
    EndIf
    ; NEVER AUTHORED IS NOT A RE-AUTHOR, and saying so matters: nothing is being
    ; lost, so the player can press this freely on a companion the automatic
    ; pass never reached. The two cases are indistinguishable from the outside
    ; otherwise, and the destructive-sounding one is the one people hesitate on.
    If oldWhy == "" && StorageUtil.GetIntValue(who, "SNRom_DispositionAuthored", 0) != 1
        Say(Tr("say.authoringFirst", "Authoring {0} for the first time...", who.GetDisplayName()))
    Else
        Say(Tr("say.reauthoring", "Re-authoring {0} - old character discarded...", who.GetDisplayName()))
    EndIf
    ; PER-ACTOR, NOT A SCRIPT VARIABLE, for the reason ReauthorCharacter states
    ; about its own flag: authoring QUEUES, so a single Bool would be read by
    ; whichever response happened to come back next and announce the wrong
    ; person's answer. Consumed by AnnounceAuthored, on both the success and the
    ; failure path.
    StorageUtil.SetIntValue(who, "SNRom_AuthorByHand", 1)
    ReauthorCharacter(who)
EndFunction

Function AnnounceAuthored(Actor akActor, String asText)
    { Tells the player how a HAND-REQUESTED authoring turned out, once, and only
      if they asked for it.

      WITHOUT THIS THE KEY IS HALF A TOOL. The press says "re-authoring..." and
      then nothing ever says whether it landed - so the only way to find out is
      to open the log, which is the exact thing the hotkey exists to avoid. The
      re-read has had this from the start via _seedByHand; this is the same
      contract for the other key.

      CHECK-AND-CLEAR IN ONE PLACE, because OnDispositionAuthored has six early
      exits and anything that has to be remembered at each of them will be
      missed when a seventh is added. There are only two places a request can
      actually settle - ApplyCharacter when a character was written, and
      ApplyArchetype which every failure path already funnels through - so the
      announcement lives at those two and nowhere else.

      Clearing on ANY settle, success or fallback, is what stops a stale marker
      announcing an automatic authoring weeks later as though the player had
      just asked for it. }
    If akActor == None || StorageUtil.GetIntValue(akActor, "SNRom_AuthorByHand", 0) != 1
        Return
    EndIf
    StorageUtil.UnsetIntValue(akActor, "SNRom_AuthorByHand")
    Say(asText)
EndFunction

Function SeedNextActor()
    { One SETTLED seed per tick, walking the roster in order.

      Two things here are load-bearing and both are the same bug this project
      already fixed once in AssessNextTalk:

      1. Anyone enrolled, following or not, from 2.0: the follower test was
         Romantasy's rule, and the points are ours (design 3.2). The seed reads
         the record, which needs nobody nearby. The cheap seeded test first:
         IsDead waits for a frame.

      2. Do not stop on a rejection, only on a settled seed. Stopping on the
         first ATTEMPT means one permanently un-seedable actor at the front of
         the roster blocks everyone behind them forever, and the roster is in
         permanent first-enrollment order so "the front" never changes. A
         rejection costs a GetPoints and a native call that returns False, so
         walking past it is cheap; starving on it is not.

      No most-overdue ordering, unlike the assessors - this is once-per-NPC
      rather than recurring, so once the roster drains it costs a walk and
      nothing else.

      Backfills the EXISTING roster by design. Every follower enrolled before
      seeding existed is sitting at a tier their history does not match, which
      is the whole problem this was written to fix. The floor semantic in
      SeedActor is what makes that safe on an established save: it can only
      ever raise someone to what their history justifies, never lower anyone,
      and never pay someone who has already earned more. }
    If !_ready
        Return
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "seedEnabled", True) == False
        Return
    EndIf
    Int n = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int i = 0
    While i < n
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && StorageUtil.GetIntValue(a, "SNRom_Seeded", 0) != 1 && !a.IsDead()
            ; THE RECORD READ, not the old rank-and-rapport table. Measured
            ; 2026-09-01 across 63 seeded followers: rapport was exactly 5.0 for
            ; 57% and rank was 3 for 61 of 63, so SeedTarget returned about 200
            ; for almost everyone whatever had happened between them. AssessSeed
            ; reads the diary, the memories and the bio instead; SeedTarget
            ; survives inside it as a floor.
            ;
            ; ONE DISPATCH PER TICK, and the stamp is set by the callback rather
            ; than here - so a read that fails leaves the actor unseeded and they
            ; come round again next tick. AssessSeed holds a single pending slot,
            ; so a tick during an outstanding read simply does nothing.
            AssessSeed(a)
            Return
        EndIf
        i += 1
    EndWhile
EndFunction

; ===========================================================================
; Spark assessment - the platonic/romantic track selector
;
; Runs on GAME time, deliberately on a different event from the authoring
; queue's real-time OnUpdate. Papyrus gives one OnUpdate and one
; OnUpdateGameTime per script; using both is the only way to have two
; independent timers without them stepping on each other.
; ===========================================================================

Float Function AssessIntervalHours(Int aiNear = -1) Global
    { How long until the next ASSESSMENT tick. Housekeeping keeps its own,
      slower schedule - see OnUpdateGameTime.

      THE QUEUE WAS THE BOTTLENECK, NOT THE COOLDOWN. Each AssessNext* serves
      exactly one actor and holds a single pending slot until the answer lands,
      so a fixed two-hour tick meant a party of seven waited fourteen game hours
      between assessments each - while talkCooldownHours, the setting that is
      supposed to govern the rate, is 3.0 and never came close to binding.

      Dividing the window by the party size hands the cooldown back its job: the
      roster drains in roughly one window and each follower is then limited by
      their own cooldown, which is what it was written for.

      FLOORED AT HALF AN HOUR. Every tick is an LLM call for anyone eligible, and
      at a default timescale half a game hour is about ninety real seconds - fast
      enough that a large party still drains, slow enough not to hammer a local
      model. A party of eight drains in four hours, just past the cooldown, which
      is the right side of it.

      Count comes from the sweep rather than a fresh walk, so it can be one
      housekeeping period stale. That is fine: dismissing someone should not
      change the tick rate the instant it happens.

      BY WHO IS NEAR, NOT WHO IS FOLLOWING (2.2, 2026-10-10). The talk
      assessor has served whoever can observe the player since 2.0, so the
      count is the observers (aiNear), and following plays no part. Paced by
      the sweep's follower count, a load whose first sweep ran before
      SeverActions had restored its followers counted none, and the tick fell
      to two game hours while Silana's marriage came apart in front of her.
      Without aiNear (at load), the last tick's count. }
    Int followers = aiNear
    If followers < 0
        ; A save from before 2.2 has no count yet: the fast end, not the slow.
        followers = StorageUtil.GetIntValue(None, "SNRom_NearCount", 4)
    EndIf
    If followers < 1
        followers = 1
    EndIf
    Float every = 2.0 / (followers as Float)
    If every < 0.5
        every = 0.5
    ElseIf every > 2.0
        every = 2.0
    EndIf
    Return every
EndFunction

Float Function SparkIntervalHours() Global
    { THE HOUSEKEEPING WINDOW, despite the name - kept because it is referenced
      in comments and in the 0.9.2 crash notes, and renaming it would orphan
      those. It bounds the sweep, the attraction refresh and seeding.

      It is also the numerator AssessIntervalHours divides by party size, so the
      roster is meant to drain in about one of these. }
    Return 2.0
EndFunction

Event OnUpdateGameTime()
    { TWO CADENCES, ONE TIMER. Papyrus gives a script one game-time update, so
      the FAST one drives the event and the slow work is gated on elapsed time
      inside it rather than getting a registration of its own.

      WHY NOT SIMPLY TICK EVERYTHING FASTER. SweepFollowers calls
      MiscUtil.ScanCellNPCs, which is the call a VR user crashed inside on a
      heavily patched cell in 0.9.2. Running that scan four times as often to
      make conversation scoring keep up would be paying for the fix with the
      bug. RefreshNextAttraction and SeedNextActor are both once-per-actor work
      with nothing to gain from hurrying.

      The three assessors and the ask queue run every tick. Each assessor serves
      one actor, holds a single pending slot until the answer lands, and obeys
      its own per-actor cooldown - so a faster tick drains the roster without
      assessing anyone more often than their cooldown already allows. That was
      the whole problem: at a fixed two hours a party of seven waited fourteen
      game hours apiece while talkCooldownHours sat at 3.0 and never bound. }
    ; ON THE FAST TICK, NOT INSIDE HOUSEKEEPING. It was in the housekeeping block
    ; first, which is gated on two GAME HOURS - so a player whose content had not
    ; loaded would play most of an in-game morning before the mod admitted it,
    ; which is most of the silence this check exists to end. Measured 2026-09-11:
    ; bootstrap logged the build version and nothing else for the rest of the
    ; session, because housekeeping had not come round yet.
    ;
    ; Still not in Bootstrap, for the original reason - SkyrimNet builds its
    ; action registry while it loads content, and asking at quest-start would
    ; report a missing layer that arrives a second later. The first tick is late
    ; enough to be true and early enough to be useful.
    ;
    ; Costs one Int compare per tick once it has answered. True = by now the
    ; registry has certainly finished loading, so a NO is a real no.
    CheckContentLoaded(True)
    _observers = Observers()
    Float now = Utility.GetCurrentGameTime()
    Float sinceKeep = now - StorageUtil.GetFloatValue(None, "SNRom_LastHousekeep", 0.0)
    ; A negative delta means the clock moved backwards - a load of an older save.
    ; Run housekeeping rather than wait out a window that will never elapse.
    If sinceKeep >= (SparkIntervalHours() / 24.0) || sinceKeep < 0.0
        StorageUtil.SetFloatValue(None, "SNRom_LastHousekeep", now)
        ; Sweep FIRST. All three assessors iterate the roster, so a follower who
        ; is not on it is invisible to them - and the event we used to rely on
        ; never fires for anyone SeverActions already knows.
        SweepFollowers()
        ; Wherever they are: a follower told to wait out of range still enrolls.
        CheckPendingEnrollments()
        ; Attraction BEFORE the assessors. It is the cheap deterministic one and
        ; it feeds a gate the spark assessment's outcome is read against.
        RefreshNextAttraction()
        ; Seeding BEFORE the assessors, and before the spark one in particular:
        ; it sets SNRom_SeedRomantic, which is what lets an established spouse be
        ; spark-assessed without serving the tenure gate.
        SeedNextActor()
        ; AFTER the sweep, so follower states are current, and after seeding so a
        ; first-time seed is not immediately topped up twice. Runs on EVERY tick
        ; by design and costs one Int read per roster entry once everyone present
        ; has been checked - that is what lets a follower recruited mid-session be
        ; picked up on the next tick rather than on the next load.
        ReconcileMarriages()
        ; A spouse who has wanted a divorce three game days goes to the jarl
        ; themselves (2.7, D3). One a housekeeping, at most.
        PursueDivorces()
        ; The player's children: who they are, and what each part of their
        ; childhood did to them (2.8). The DLL knows what is due.
        If _dashNatives >= 47
            SNRom_Native.UpbringingTick(JudgeVariantName(), TextLanguageName())
        EndIf
        ; Alongside it, and for the same reason: Ledger only sees actors whose
        ; points moved, so the marriage gate has to be established here to exist
        ; for an idle follower at all. One HasKeyword read per roster entry once
        ; everyone is settled.
        SweepProposalGates()
        ; The Lover question, for anyone owed it whether or not they have earned
        ; anything lately.
        SweepLoverCeiling()
        ; AFTER SweepFollowers above, so the roster is settled, and BEFORE
        ; RefreshPartnerCount so the partner count is taken from post-migration
        ; values on the very first tick rather than one cycle later.
        MigrateLegacyExclusivity()
        RefreshPartnerCount()
        If _bioWalkPending
            BioBlocksOnLoad()       ; the load-time walk was held back; see BioStoreLooksLoaded
        EndIf
        ; After the walk, because both read whose blocks are whose.
        KeepChildrenOut()
        RedrawStrangers()
        ; Marriages and engagements made by other mods, and the kin guard,
        ; reach the read API here at the latest: the header's known limit.
        ApiFactsChanged()
    EndIf

    ; The outstanding question goes BEFORE the assessors. It is cheap, local and
    ; spends no LLM budget, and if a tick runs short of Papyrus time the thing
    ; the player is owed should not be what gets dropped. On the fast tick now,
    ; because a question waiting to be asked is the most latency-sensitive thing
    ; here and it was previously waiting up to two game hours for no reason.
    ScanConversations()
    ScanSignificantEvents()
    PumpAskQueue()
    AssessNextTalk()
    AssessNextSpark()
    ; Drift LAST of the three, deliberately. It is the rarest and least urgent -
    ; its own gates are measured in game weeks - so if a tick runs short of
    ; Papyrus budget this is the right thing to lose. It also reads values the
    ; other two write, and reading them one tick stale would mean judging her
    ; against who she was before tonight.
    AssessNextDrift()
    ; Re-arm unconditionally, including on every early return inside the
    ; assessors. A timer that stops when there is nothing to do never starts
    ; again when there is. Early again while anyone near is still waiting for
    ; a brought-forward check (AssessSoon), one check a tick.
    _tickEarly = AnyAssessSoonNear()
    If _tickEarly
        RegisterForSingleUpdateGameTime(ASSESS_SOON_HOURS())
    Else
        Int near = 0
        If _observers
            near = _observers.Length
        EndIf
        StorageUtil.SetIntValue(None, "SNRom_NearCount", near)
        RegisterForSingleUpdateGameTime(AssessIntervalHours(near))
    EndIf
EndEvent

; ===========================================================================
; Conversational scoring
;
; The core value-add, and it did not exist until 2026-07-30. The only
; dialogue->points path was MarkMoment, an action under the `romance`
; category, and the model never enters that category - zero `moment` rows
; were ever written. Talking to someone for an hour moved nothing.
;
; Same shape as the spark assessor because that shape works: background call,
; own pending slot, cheap local filters before any LLM spend, guards in
; Papyrus rather than in prose.
; ===========================================================================

Actor  _talkActor
String _talkName
Float _talkSinceSec      ; the judged window's start, game seconds (0 = all), for AddressRefusal
Float  _talkPendingAt

Function AssessNextTalk()
    If !_ready
        Return
    EndIf
    RetryHarmCheck()
    If SkyrimNetApi.GetConfigBool(CFG(), "talkEnabled", True) == False
        Return
    EndIf
    If _talkActor != None
        If SlotStale(_talkPendingAt)
            Diag(LOG_WARN(), "Talk slot held by " + _talkName + \
                " with no callback for " + PendingTimeoutSeconds() + \
                "s - releasing. Two causes look identical from here: the prompt failed to " + \
                    "render, or the LLM call timed out. SkyrimNet.log tells them apart - a " + \
                    "template error names the file, while Request timeout, Transferred a " + \
                    "partial file or a JSON parse error means the backend, not us.")
            _talkActor = None
        Else
            Return                              ; one assessment genuinely in flight
        EndIf
    EndIf

    ; MOST OVERDUE WINS, not first-eligible.
    ;
    ; This loop used to Return on the first candidate, which starved everyone
    ; past the front of the roster - and the roster is permanent first-enrollment
    ; order, never re-sorted. Work it through with the shipped 2h timer and 3h
    ; cooldown and it converges to indices 0 and 1 alternating FOREVER:
    ;
    ;   t=0  both eligible          -> 0   (0 blocked until t=3)
    ;   t=2  0 blocked, 1 eligible  -> 1   (1 blocked until t=5)
    ;   t=4  0 eligible again       -> 0
    ;   t=6  0 blocked, 1 eligible  -> 1
    ;
    ; Index 2 onward is never assessed at all - not late, NEVER. Observed in
    ; play 2026-07-31: Nicollette and Kayla (early enrollments) were scored
    ; repeatedly while Hermir, enrolled twelfth, was never picked once by the
    ; scheduled path. The only thing that ever let anyone else through was an
    ; early NPC failing Is3DLoaded/IsPlayerTeammate by being dismissed or out
    ; of cell.
    ;
    ; Picking the largest wait is self-balancing and needs no persisted cursor.
    ; A never-assessed NPC has lastCheck 0.0, so her wait is the whole game
    ; clock and she is picked first - correct, and it self-corrects the moment
    ; she is stamped. Ties break on the order the scan found them in, which
    ; then rotates on the next tick because the winner has just been stamped.
    ;
    ; FROM WHO CAN OBSERVE THE PLAYER, not the roster (Observers): following
    ; is not a qualifier (design 3.2).
    Float now = Utility.GetCurrentGameTime()
    Float cooldown = SkyrimNetApi.GetConfigFloat(CFG(), "talkCooldownHours", 3.0) / 24.0
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    Actor pick = None
    Float pickSince = 0.0
    Float bestWait = -1.0
    CooldownDayRollover(now)
    While i < n
        Actor a = _observers[i]
        If a != None && TalkCandidate(a, now, cooldown)
            Float last = StorageUtil.GetFloatValue(a, "SNRom_LastTalkCheck", 0.0)
            If (now - last) > bestWait
                bestWait  = now - last
                pick      = a
                pickSince = last
            EndIf
        ElseIf a != None
            NoteCooldownHold(a, now, cooldown)
        EndIf
        i += 1
    EndWhile

    ; WHOEVER WALKED OFF IS STILL JUDGED (2.2, 2026-10-10). Silana ended the
    ; scene by leaving the house, and the queue serves only who is near: the
    ; person a fight drove away was the one never judged for it. Anyone who
    ; spoke with the player within RECENT_TALK_HOURS and has lines no check
    ; has read stays a candidate wherever they are. Those near are judged
    ; first; this runs only when none of them is due.
    If pick == None
        pick = RecentTalkerDue(now, cooldown)
        If pick != None
            pickSince = StorageUtil.GetFloatValue(pick, "SNRom_LastTalkCheck", 0.0)
            Diag(LOG_INFO(), "Conversation check for " + pick.GetDisplayName() + \
                ", who is no longer near: they spoke with you recently and that has not been judged.")
        EndIf
    EndIf
    If pick == None
        Return
    EndIf
    ; Read the PRIOR watermark before overwriting it. The prompt window and this
    ; poll are two different clocks and nothing used to tie them together:
    ; Papyrus gated on "every talkCooldownHours" while the prompt showed "the
    ; last N events". A quiet stretch re-scored the same conversation; a busy
    ; one dropped it entirely.
    StorageUtil.SetFloatValue(pick, "SNRom_LastTalkCheck", now)
    Diag(LOG_DEBUG(), "Talk queue: picked " + pick.GetDisplayName() + \
        " after " + (bestWait * 24.0) + " game hours waiting")
    NoteCooldownRun(pick, now, pickSince)
    AssessTalk(pick, pickSince)
EndFunction

; ---------------------------------------------------------------------------
; COOLDOWN DIAGNOSTICS (2.4, WP-C). PRE-RELEASE. The author's call, 2026-10-11:
; leave talkCooldownHours (3) alone, play with it, revisit - and 2.4 adds what
; the revisit needs. Someone checked shortly before a scene is not judged until
; the cooldown runs out, unless a swing of 40 or more brings them forward; at
; timescale 10 three game hours are 18 real minutes. These lines say, per
; scene, who waited, why, and how long in game and real time, and once a game
; day how the day went. COOLDOWN_DIAG() turns the per-scene lines off before
; release; the daily summary stays.
; ---------------------------------------------------------------------------

Bool Function COOLDOWN_DIAG() Global
    { The per-scene [cooldown] lines: True through 2.4's pre-release testing,
      off for release. Two days of them (2026-10-14/15) showed no scene held
      by the cooldown, the long waits being time skips, so talkCooldownHours
      stays at 3. The daily summary is kept. }
    Return False
EndFunction

Float Function RealMinutes(Float afGameHours) Global
    { Game hours as real minutes at the player's timescale, read live. }
    GlobalVariable ts = Game.GetForm(0x0000003A) as GlobalVariable
    Float v = 20.0
    If ts != None && ts.GetValue() > 0.0
        v = ts.GetValue()
    EndIf
    Return afGameHours * 60.0 / v
EndFunction

String Function GameAndReal(Float afGameHours) Global
    Return (((afGameHours * 10.0) as Int) as Float / 10.0) + " game h (" + \
        (RealMinutes(afGameHours) as Int) + " real min)"
EndFunction

Function NoteCooldownHold(Actor akActor, Float afNow, Float afCooldown)
    { Someone near, with lines no check has read, whose scene is over, held only
      by the cooldown. Logged once per scene; counted for the daily summary. }
    Float line  = StorageUtil.GetFloatValue(akActor, "SNRom_LastTalkLine", 0.0)
    Float check = StorageUtil.GetFloatValue(akActor, "SNRom_LastTalkCheck", 0.0)
    If line <= check || TalkStillGoing(akActor, afNow)
        Return                                  ; nothing unread, or still talking
    EndIf
    Float sceneAt = StorageUtil.GetFloatValue(akActor, "SNRom_SceneStart", line)
    If StorageUtil.GetFloatValue(akActor, "SNRom_CoolNoted", -1.0) == sceneAt
        Return                                  ; this scene already logged
    EndIf
    StorageUtil.SetFloatValue(akActor, "SNRom_CoolNoted", sceneAt)
    StorageUtil.AdjustIntValue(None, "SNRom_CoolDeferredToday", 1)
    If !COOLDOWN_DIAG()
        Return
    EndIf
    Float since = (afNow - check) * 24.0
    Float freeIn = (afCooldown - (afNow - check)) * 24.0
    Diag(LOG_INFO(), "[cooldown] " + akActor.GetDisplayName() + "'s scene is over and unjudged, held by " + \
        "the cooldown: last check " + GameAndReal(since) + " ago, scene began " + \
        GameAndReal((afNow - sceneAt) * 24.0) + " ago, free in " + GameAndReal(freeIn) + ". Not brought " + \
        "forward (no moment of 40 or more, no breakup, no event).")
EndFunction

Function NoteCooldownRun(Actor akActor, Float afNow, Float afSince)
    { A check that is running: how long its scene waited to be judged. }
    StorageUtil.AdjustIntValue(None, "SNRom_CoolRunToday", 1)
    Float line  = StorageUtil.GetFloatValue(akActor, "SNRom_LastTalkLine", 0.0)
    If line <= afSince
        Return                                  ; nothing said since the last check
    EndIf
    Float sceneAt = StorageUtil.GetFloatValue(akActor, "SNRom_SceneStart", line)
    Float waited = (afNow - line) * 24.0
    If waited > StorageUtil.GetFloatValue(None, "SNRom_CoolLongestToday", 0.0)
        StorageUtil.SetFloatValue(None, "SNRom_CoolLongestToday", waited)
        StorageUtil.SetStringValue(None, "SNRom_CoolLongestWho", akActor.GetDisplayName())
    EndIf
    If COOLDOWN_DIAG()
        String why = "on the timer"
        If StorageUtil.GetIntValue(akActor, "SNRom_TalkSoon", 0) == 1
            why = "brought forward"
        EndIf
        Diag(LOG_INFO(), "[cooldown] Judging " + akActor.GetDisplayName() + " (" + why + "): the scene " + \
            "began " + GameAndReal((afNow - sceneAt) * 24.0) + " ago and its last line was " + \
            GameAndReal(waited) + " ago.")
    EndIf
EndFunction

Function CooldownDayRollover(Float afNow)
    { Once a game day: how the day's conversation checks went. Kept after
      release - it is one line a day and answers "do scenes wait?" at once. }
    Int day = afNow as Int
    Int was = StorageUtil.GetIntValue(None, "SNRom_CoolDay", -1)
    If was == day
        Return
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_CoolDay", day)
    If was >= 0
        Int ran = StorageUtil.GetIntValue(None, "SNRom_CoolRunToday", 0)
        Int held = StorageUtil.GetIntValue(None, "SNRom_CoolDeferredToday", 0)
        Float longest = StorageUtil.GetFloatValue(None, "SNRom_CoolLongestToday", 0.0)
        String note = "Conversation checks, game day " + was + ": " + ran + " run, " + held + \
            " scene(s) held by the cooldown"
        If longest > 0.0
            note = note + ", longest wait after a scene " + GameAndReal(longest) + " (" + \
                StorageUtil.GetStringValue(None, "SNRom_CoolLongestWho", "?") + ")"
        EndIf
        Diag(LOG_INFO(), note + ".")
    EndIf
    StorageUtil.SetIntValue(None, "SNRom_CoolRunToday", 0)
    StorageUtil.SetIntValue(None, "SNRom_CoolDeferredToday", 0)
    StorageUtil.SetFloatValue(None, "SNRom_CoolLongestToday", 0.0)
    StorageUtil.UnsetStringValue(None, "SNRom_CoolLongestWho")
EndFunction

Bool Function TalkCandidate(Actor akActor, Float afNow, Float afCooldown)
    ; Alive, loaded and near the player already: akActor comes from Observers.
    ; This asked IsFollowing until 2.0 - a gate that was only ever Romantasy's
    ; (design 3.2), and that left a non-follower's conversations unscored.
    If TalkStillGoing(akActor, afNow)
        Return False                            ; judged once the scene is over
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_TalkSoon", 0) == 1
        Return True                             ; a breakup asked for it now (EndRomance)
    EndIf
    Return (afNow - StorageUtil.GetFloatValue(akActor, "SNRom_LastTalkCheck", 0.0)) >= afCooldown
EndFunction

Float Function RECENT_TALK_HOURS() Global
    { How long someone who walked away stays owed a check for what they said. }
    Return 6.0
EndFunction

Actor Function RecentTalkerDue(Float afNow, Float afCooldown)
    { The first of SNRom_RecentTalkers with lines no check has read, out of the
      quiet window and the cooldown. Drops anyone judged since their last line,
      or whose last line is older than RECENT_TALK_HOURS. }
    Int i = StorageUtil.FormListCount(None, "SNRom_RecentTalkers")
    While i > 0
        i -= 1
        Actor a = StorageUtil.FormListGet(None, "SNRom_RecentTalkers", i) as Actor
        Float line = 0.0
        If a != None
            line = StorageUtil.GetFloatValue(a, "SNRom_LastTalkLine", 0.0)
        EndIf
        If a == None || a.IsDead() || !IsEnrolled(a) || \
           StorageUtil.GetFloatValue(a, "SNRom_LastTalkCheck", 0.0) >= line || \
           (afNow - line) > RECENT_TALK_HOURS() / 24.0
            StorageUtil.FormListRemoveAt(None, "SNRom_RecentTalkers", i)
        ElseIf TalkCandidate(a, afNow, afCooldown)
            Return a
        EndIf
    EndWhile
    Return None
EndFunction

Float Function TALK_QUIET_HOURS() Global
    { How long someone must have been quiet with the player before their
      conversation is judged: about 45 real seconds at the default timescale. }
    Return 0.25
EndFunction

Bool Function TalkStillGoing(Actor akActor, Float afNow)
    { A SCENE IS JUDGED WHOLE (2.2, 2026-10-10). Silana's check ran at 9:40,
      fifteen minutes into a scene that went on long after: it saw the
      introductions and her first rebuke, and scored that slice SMALL. The
      rest was left for a later check that would see it without its start.
      Judged in slices, every slice looks small. So nobody is judged while
      they spoke with the player within TALK_QUIET_HOURS; the early tick
      (AnyAssessSoonNear) keeps coming round until they have gone quiet.
      SNRom_LastTalkLine is stamped by ScanConversations from the record. }
    Float last = StorageUtil.GetFloatValue(akActor, "SNRom_LastTalkLine", 0.0)
    Return last > 0.0 && (afNow - last) < TALK_QUIET_HOURS() / 24.0
EndFunction

Function AssessTalk(Actor akActor, Float afSince = 0.0)
    { afSince is the game time of the PREVIOUS assessment, in days, or 0.0 for
      "look at everything". Defaulted so the manual API dispatch
      (execute-quest-script-function -> AssessTalk) still takes one argument and
      still gets the full window, which is what you want when testing.

      NOTE FOR MANUAL DISPATCH: this takes TWO arguments from the web API.
      Papyrus default parameter values do NOT apply through
      execute-quest-script-function - the argument count must match the
      signature exactly or the call dies with "Argument count mismatch",
      visible only in SkyrimNet.log while the HTTP response still says 200.
      Pass `["0x0001B136", 0.0]` for a full-history window. An earlier comment
      here claimed the default made one argument sufficient; that was wrong.

      TWO forms go to the prompt, because the two sources measure time
      differently and neither conversion is safe to guess:

        npc_since_sec   - ABSOLUTE game-seconds, for filtering events. Events
                          carry ev.gameTime in seconds; the stock
                          components/event_history.prompt compares it against
                          604800 for "over a week ago", which pins the unit.
                          This assumes ev.gameTime shares an epoch with
                          GetCurrentGameTime(). PLAUSIBLE, NOT VERIFIED - the
                          prompt therefore falls back to the unfiltered window
                          if this filter empties a non-empty list.

        npc_since_hours - RELATIVE hours elapsed, for filtering diary entries.
                          Diary entries expose age_hours, which is relative, so
                          comparing two relative numbers needs no epoch
                          assumption at all. This is the safer of the two and
                          is why the diary filter is not built on entry_date.

      Both are 0.0 when there is no previous assessment, which every consumer
      reads as "no watermark, show everything". }
    Float sinceSec   = 0.0
    Float sinceHours = 0.0
    If afSince > 0.0
        sinceSec   = afSince * 86400.0
        sinceHours = (Utility.GetCurrentGameTime() - afSince) * 24.0
        If sinceHours < 0.0
            sinceHours = 0.0                    ; clock went backwards; show all
        EndIf
    EndIf
    _talkActor = akActor
    _talkName  = akActor.GetDisplayName()
    _talkSinceSec = sinceSec
    _talkPendingAt = Utility.GetCurrentRealTime()
    StorageUtil.UnsetIntValue(akActor, "SNRom_TalkSoon")
    ; Her ardor and her authored WHY both go in, because the judgment is
    ; explicitly "how far did this move HER" rather than "was this a nice
    ; conversation". Without them the same exchange scores identically for
    ; everyone, which is the failure this whole mod exists to avoid.
    ; What lately moved them, already paid for: a diary written afterwards
    ; tells the same evening again (Hilund, 2026-12-29).
    String weighed = ""
    If _dashNatives >= 48
        weighed = ",\"already_weighed\":" + SNRom_Native.AlreadyWeighed(akActor)
    EndIf
    String ctx = "{\"npc_name\":\"" + _talkName + "\"" + \
        ",\"npc_formid\":" + akActor.GetFormID() + weighed + \
        ",\"npc_ardor\":\"" + SNRom_Decorators.ArdorWord(StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2)) + "\"" + \
        ",\"npc_why\":\"" + SNRom_Decorators.JsonEscape(StoreGetText(akActor, "Why")) + "\"" + \
        ",\"npc_since_sec\":" + sinceSec + \
        ",\"npc_since_hours\":" + sinceHours + MarasContext(akActor) + SharingContext(akActor) + LanguageContext() + "}"
    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_talk_assess", VariantName(), ctx, \
        Self, "SNRom_Bridge", "OnTalkAssessed")
    ; Log the SEND, not just the failure. Logging only failures made a
    ; successful assessment that answered NOTHING indistinguishable from "no
    ; candidate was found" and from "the callback never fired" - three
    ; different states, all silent. Third time in this project.
    Diag(LOG_INFO(), "Talk assessment sent for " + _talkName + " (rc=" + rc + ")")
    If rc != 1
        _talkActor = None
    EndIf
EndFunction

Event OnTalkAssessed(String asResponse, Int aiSuccess)
    Actor who = _talkActor
    String asked = _talkName
    _talkActor = None

    If who == None || aiSuccess != 1
        Return
    EndIf
    String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
    If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
        Diag(LOG_ERROR(), "Talk echo mismatch: asked about '" + asked + "', answered as '" + echoed + "'. Discarded.")
        Return
    EndIf

    TakeAddress(who, asked, SNRom_Decorators.FieldValue(asResponse, "ADDRESS:"))

    ; THE SPARK FOLLOWS THE CONVERSATION THAT EARNED IT (2.6.1). Before this the
    ; spark judge only ever came round on its six-hour turn, or at 1999 when the
    ; hold forced it, so flirting with someone was answered hours later or at
    ; the top of Confidant. This asks for a read now; the spark judge decides.
    If SNRom_Decorators.Upper(SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "ROMANTIC:"))) == "YES"
        WantSpark(who, "the conversation just judged showed romantic interest")
    EndIf

    String weightWord = SNRom_Decorators.FieldValue(asResponse, "WEIGHT:")
    Int points = SNRom_Decorators.WeightToPoints(weightWord)
    ; THE DIRECTION WORD IN THE WEIGHT FIELD (2026-10-09). Small models merge
    ; two fields that must agree: Silana's verdict came back WEIGHT: AWAY, with
    ; an ACT and no DIRECTION, twice, and scored nothing. It is read, not
    ; dropped, and never larger than the evidence: AWAY with a quoted act goes
    ; to the betrayal check, which can only confirm or scale down; AWAY alone
    ; is REAL, away; TOWARD alone is SMALL.
    If points == 0
        String dirWord = SNRom_Decorators.Upper(SNRom_Decorators.Trim(weightWord))
        If dirWord == "AWAY" || dirWord == "TOWARD"
            String quoted = SNRom_Decorators.FieldValue(asResponse, "ACT:")
            Bool hasAct = quoted != "" && SNRom_Decorators.Upper(quoted) != "NONE"
            If dirWord == "AWAY" && hasAct
                weightWord = "BETRAYAL"
            ElseIf dirWord == "AWAY"
                weightWord = "REAL"
            Else
                weightWord = "SMALL"
            EndIf
            points = SNRom_Decorators.WeightToPoints(weightWord)
            If dirWord == "AWAY" && points > 0
                points = -points
            EndIf
            Diag(LOG_WARN(), "Talk verdict for " + asked + " put '" + dirWord + "' in WEIGHT - read as " + \
                weightWord + ", " + dirWord + ".")
        EndIf
    EndIf
    If points == 0
        ; NOTHING is the expected answer most of the time, and it still gets a
        ; line. A verdict that leaves no trace cannot be distinguished from an
        ; assessor that never ran.
        Diag(LOG_INFO(), "Talk verdict for " + asked + ": '" + weightWord + "' - no award")
        Return
    EndIf
    Bool betrayal = SNRom_Decorators.Upper(SNRom_Decorators.Trim(weightWord)) == "BETRAYAL"
    ; Whether the only thing it cost was the player being close to someone else
    ; (SharingBand). Read for a loss only, by ApplyHarm and the second look.
    Bool othersOnly = SaysYes(SNRom_Decorators.FieldValue(asResponse, "OTHERS_ONLY:"))
    ; WHAT is the last field, so its absence is also the truncation guard. An
    ; award with nothing to point at is exactly the one not to make.
    String what = SNRom_Decorators.FieldValue(asResponse, "WHAT:")
    If what == "" || SNRom_Decorators.Upper(what) == "NONE"
        Diag(LOG_WARN(), "Talk award for " + asked + " named no exchange - discarded")
        Return
    EndIf


    ; DIRECTION negates only weights that are POSITIVE to begin with.
    ;
    ; SETBACK and RUPTURE already carry their sign in the weight itself, and
    ; applying AWAY to them would flip a -40 into a +40 - rewarding the model
    ; for correctly identifying that something went wrong. Two fields that must
    ; agree is exactly the shape that fails on a small model, so the signed
    ; weights are deliberately immune to the second field.
    ;
    ; The old path still works: REAL/AWAY is -40, LANDMARK/AWAY is -350. Both
    ; vocabularies reach the same place, which matters because the model may
    ; reasonably reach for either.
    If points > 0
        If SNRom_Decorators.Upper(SNRom_Decorators.FieldValue(asResponse, "DIRECTION:")) == "AWAY"
            points = -points
        EndIf
    EndIf
    ; -- A COMMITMENT TO MARRY IS THE LARGEST BEAT THERE IS. IT ALSO HAS A FLOOR.
    ; The author's reasoning, not mine: two people saying aloud that they want to
    ; marry each other is a bigger step than becoming partners was, not a
    ; formality on the way to one. So this does NOT forbid the landmark, and an
    ; earlier version of this fix did - wrongly.
    ;
    ; WHAT IT FORBIDS IS REACHING IT FROM NOWHERE. Fenja Secret-Fire was paid
    ; LANDMARK 350 for "sealing our bond as husband and wife" while sitting at
    ; tier 2, unmarried, with an authored INTIMACY of ROMANTIC that will not even
    ; let her be touched until tier 4. The prompt had already told the judge she
    ; was not married and that a wedding is not a conversation; it obeyed the
    ; nearer, absolute rule instead. That is the whole reason this mod exists: an
    ; agreeable model will let you talk a stranger into marrying you inside a day.
    ;
    ; THE MODEL CLASSIFIES, PAPYRUS GATES. LANDMARK_KIND is a fact about what was
    ; said and the judge is good at it; whether that fact may pay 350 is a rule,
    ; and rules do not belong anywhere the model can reason past them. Same
    ; division as the eligibility gates in the action configs.
    ;
    ; Downgraded to MAJOR rather than discarded, because the moment DID happen and
    ; refusing it outright would teach the player their evening did not count.
    ; They can reach Lover and mean it again; the second time it pays in full.
    ; A BETRAYAL IS NEVER PAID ON ONE READING (2.2, WP-N). It must quote the
    ; act, and a second call (ConfirmHarm) checks that quote against the
    ; record and the person before anything is written. Without a quote, or
    ; with a check already out, it counts as the serious wrong it at least
    ; was: MAJOR, away.
    If betrayal
        String act = SNRom_Decorators.FieldValue(asResponse, "ACT:")
        If act == "" || SNRom_Decorators.Upper(act) == "NONE"
            Diag(LOG_WARN(), "Talk verdict for " + asked + ": BETRAYAL with no act quoted - " + \
                "counted as MAJOR, away. " + what)
            ApplyHarm(who, -SNRom_Decorators.WeightToPoints("MAJOR"), "MAJOR", what, othersOnly)
            Return
        EndIf
        If !ConfirmHarm(who, act, what, "BETRAYAL", othersOnly)
            ApplyHarm(who, -SNRom_Decorators.WeightToPoints("MAJOR"), "MAJOR", what, othersOnly)
        EndIf
        Return
    EndIf
    ; A MAJOR LOSS IS ASKED WHETHER IT WAS MORE (2.2, 2026-10-10). The scorer
    ; chooses among eight answers and settled on MAJOR for the end of Silana's
    ; marriage four runs in a row. The betrayal check asks the one question,
    ; and may raise it to BETRAYAL; anything else leaves the MAJOR as it was.
    If points < 0 && SNRom_Decorators.Upper(SNRom_Decorators.Trim(weightWord)) == "MAJOR"
        String majAct = SNRom_Decorators.FieldValue(asResponse, "ACT:")
        If majAct == "" || SNRom_Decorators.Upper(majAct) == "NONE"
            majAct = what
        EndIf
        If ConfirmHarm(who, majAct, what, "MAJOR", othersOnly)
            Return                              ; OnHarmConfirmed pays it
        EndIf
    EndIf
    String landKind = SNRom_Decorators.Upper(SNRom_Decorators.Trim(\
        SNRom_Decorators.FieldValue(asResponse, "LANDMARK_KIND:")))
    If SNRom_Decorators.Upper(weightWord) == "LANDMARK" && landKind == "MARRIAGE"
        Int held = PointsOf(who)
        If held < LOVER_MIN()
            Diag(LOG_INFO(), "Talk landmark for " + asked + " was a commitment to " + \
                "marry, and they hold " + held + " pts - below Lover at " + LOVER_MIN() + \
                ". Downgraded to MAJOR: the moment counts, but marrying is not a step " + \
                "you take from here. It pays in full once they are actually lovers.")
            weightWord = "MAJOR"
            points     = SNRom_Decorators.WeightToPoints("MAJOR")
        EndIf
    EndIf
    ; -- BECOMING SOMETHING NEW TO EACH OTHER ALSO HAS A FLOOR (2.7, wpm124).
    ; Bujold the Intrepid, 2026-12-20: POSSESSIVE, an Acquaintance known eight
    ; days, the player already married several times over - and she agreed to
    ; be his after one good speech, and was paid LANDMARK 350 for it, a rung in
    ; one conversation. The marriage floor above caught only a commitment to
    ; MARRY; agreeing to be partners had no floor at all.
    ;
    ; GUARD AGAINST EVERYTHING, NOT ONE MOD (the author): what put the question
    ; in her mouth was another mod's planted topic, and the next one will be a
    ; different mod, or a player's speech, or a mood. So this does not ask WHY
    ; it was said. It asks only whether the bond could bear it yet, from facts
    ; nothing else writes: their points, their exclusivity, the player's other
    ; partners, and the days since they joined.
    ;
    ;   - Below Confidant: MAJOR. The moment happened and counts, as the
    ;     marriage floor's does; becoming partners is not a step taken from
    ;     here. For everyone - the author, 2026-12-20.
    ;   - POSSESSIVE or CONSUMING with others already in the player's life,
    ;     below Confidant or known fewer than ShareWaitDays: REAL. Agreeing to
    ;     be one of several is the thing they find hardest, so being talked
    ;     into it early is worth least.
    ;
    ; The bond prompt says the same to them (0330: "not the last word" waits
    ; for the same depth and days), so the score and the voice agree.
    If points > 0 && SNRom_Decorators.Upper(weightWord) == "LANDMARK"
        String floorWhy = ShareGuard(who)
        If floorWhy != ""
            String downTo = "MAJOR"
            If StringUtil.Find(floorWhy, "one of several") >= 0
                downTo = "REAL"
            EndIf
            Diag(LOG_INFO(), "Talk landmark for " + asked + " (" + landKind + ") downgraded to " + \
                downTo + ": " + floorWhy + ". The moment counts; it pays in full once the bond can bear it.")
            weightWord = downTo
            points     = SNRom_Decorators.WeightToPoints(downTo)
        EndIf
    EndIf

    ApplyHarm(who, points, weightWord, what, othersOnly)
EndEvent

; ===========================================================================
; WHAT THE PLAYER'S OTHER PARTNERS MAY COST (2.8, wpm149, 2026-12-31).
;
; A player's follower, Devoted and at Exclusivity 0, saw the player bed someone
; else and was judged BETRAYED: over 3000 points and the romance, in one step.
; On the author's save Sybille (0) and Bryling (25) each lost MAJOR over one
; kiss. Neither call was ever told their exclusivity; at best it read our
; Attachment block among SeverActions' bio blocks, with nothing saying how to
; weigh it. Now both are told (SharingContext), and both say whether that was
; ALL it was about (OTHERS_ONLY). The limit itself is here, where a model
; cannot reason past it: the same division as every other gate.
;
; It limits only the fact of someone else. A lie about them, a broken promise,
; cruelty, being cast off for them: those still cost in full, from anyone.
; ===========================================================================
Int Function SharingBand(Actor akActor) Global
    { How this person takes the player having others: 1 untroubled, 2 accepts,
      3 expects the usual, 4 possessive, 5 cannot share, 0 when it is no
      question for them. The bond prompt's bands (0330: 12, 37, 63, 88); if
      those move, these move.

      0 for kin, a child, or someone whose orientation rules the player out:
      they hold no partner's view of it. The three bands that mind are given
      only for a romance or a marriage; a friend at 75 is owed nothing of the
      kind, and telling the judge so would invent a jealousy. }
    If akActor == None || SNRom_Decorators.RomanceApplicability(akActor) != 0
        Return 0
    EndIf
    Int excl = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50)
    If excl <= 12
        Return 1
    ElseIf excl <= 37
        Return 2
    ElseIf !SNRom_Decorators.IsSparked(akActor) && !IsMarriedToPlayer(akActor)
        Return 0
    ElseIf excl < POSSESSIVE_MIN()
        Return 3
    ElseIf excl < CONSUMING_MIN()
        Return 4
    EndIf
    Return 5
EndFunction

String Function SharingContext(Actor akActor) Global
    Return ",\"npc_sharing\":" + SharingBand(akActor)
EndFunction

Bool Function SaysYes(String asField) Global
    { A YES|NO field, read by how it starts: "YES - because..." is a yes. }
    Return StringUtil.Find(SNRom_Decorators.Upper(SNRom_Decorators.Trim(asField)), "YES") == 0
EndFunction

Bool Function SaysNo(String asField) Global
    Return StringUtil.Find(SNRom_Decorators.Upper(SNRom_Decorators.Trim(asField)), "NO") == 0
EndFunction

Function ApplyHarm(Actor akActor, Int aiPoints, String asWeight, String asWhat, Bool abOthersOnly)
    { ApplyTalkAward, after the limit on what the player's other partners may
      cost: nothing for someone untroubled by them, SMALL at most for someone
      who accepts them. Gains, and losses over anything else, pass untouched. }
    If aiPoints < 0 && abOthersOnly
        Int band = SharingBand(akActor)
        Int pang = -SNRom_Decorators.WeightToPoints("SMALL")
        If band == 1
            Diag(LOG_INFO(), asWeight + " away for " + akActor.GetDisplayName() + \
                " NOT PAID - it was only that the player has someone else, and that does not trouble them. " + asWhat)
            Return
        ElseIf band == 2 && aiPoints < pang
            Diag(LOG_INFO(), asWeight + " away for " + akActor.GetDisplayName() + \
                " counted as SMALL - it was only that the player has someone else, and they accept that.")
            ApplyTalkAward(akActor, pang, "SMALL", asWhat)
            Return
        EndIf
    EndIf
    ApplyTalkAward(akActor, aiPoints, asWeight, asWhat)
EndFunction

String Function ShareGuard(Actor akActor)
    { Why a commitment from this person would come too early, or "" when it
      would not (wpm124). Mentions "one of several" when the reason is that
      they are possessive and the player already has others. Read by the talk
      gate; the bond prompt makes the same test from get_romance. }
    If akActor == None
        Return ""
    EndIf
    Int held   = PointsOf(akActor)
    Int excl   = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50)
    Int others = SNRom_Decorators.OtherPartners(akActor)
    Int known  = -1
    Int wait   = 14
    If StorageUtil.GetIntValue(None, "SNRom_NativesV", 0) >= 46
        known = SNRom_Native.DaysKnown(akActor)
        wait  = SNRom_Native.ShareWaitDays()
    EndIf
    If excl >= POSSESSIVE_MIN() && others > 0
        ; -1 (no join date at all) does not hold them back: only a missing
        ; record could cause it, and a guard that never lifts is worse.
        If held < CONFIDANT_MIN()
            Return "they need to be the only one, the player has " + others + \
                " other partner(s), and at " + held + " pts they are below Confidant (" + \
                CONFIDANT_MIN() + "): too soon to agree to be one of several"
        ElseIf known >= 0 && known < wait
            Return "they need to be the only one, the player has " + others + \
                " other partner(s), and they have known the player " + known + " day(s) of " + \
                wait + ": too soon to agree to be one of several"
        EndIf
    EndIf
    If held < CONFIDANT_MIN()
        Return held + " pts is below Confidant (" + CONFIDANT_MIN() + ")"
    EndIf
    Return ""
EndFunction

; ===========================================================================
; THE SECOND LOOK AT A BETRAYAL (2.2, WP-N). One at a time; the talk verdict
; that asked for it has already returned, so it holds no other slot.
; ===========================================================================
Actor  _harmActor
String _harmName
String _harmWhat
String _harmAct
String _harmFrom
Float  _harmPendingAt
Bool   _harmIsRetry
Bool   _harmOthers
; ONE CHECK WAITING TO BE ASKED AGAIN (the author, 2026-10-08: "retry later
; when warranted"). A check that never reached the model - the backend was
; down, or another check was out - is asked again on the next talk tick,
; once. Only a second failure counts it as MAJOR, away. Not kept in the
; save: one lost to a reload pays nothing.
Actor  _harmRetryActor
String _harmRetryAct
String _harmRetryWhat
String _harmRetryFrom
Bool   _harmRetryOthers

Bool Function ConfirmHarm(Actor akActor, String asAct, String asWhat, String asFrom, Bool abOthersOnly)
    { Sends snrom_harm_confirm for a BETRAYAL verdict, or for a MAJOR loss to
      ask whether it was one (asFrom: "BETRAYAL" or "MAJOR"). False when it
      could not be sent (one already out, or the call failed), and the caller
      counts the harm as MAJOR instead: a real wrong, never the largest cost
      on one reading. abOthersOnly: the first call's OTHERS_ONLY, used if
      this one does not say. }
    If _harmActor != None && !SlotStale(_harmPendingAt)
        Return QueueHarmRetry(akActor, asAct, asWhat, asFrom, abOthersOnly, "a check for " + _harmName + " is still out")
    EndIf
    _harmActor = akActor
    _harmName = akActor.GetDisplayName()
    _harmWhat = asWhat
    _harmAct = asAct
    _harmFrom = asFrom
    _harmOthers = abOthersOnly
    _harmIsRetry = akActor == _harmRetryActor
    If _harmIsRetry
        _harmRetryActor = None
    EndIf
    _harmPendingAt = Utility.GetCurrentRealTime()
    String ctx = "{\"npc_name\":\"" + SNRom_Decorators.JsonEscape(_harmName) + "\"" + \
        ",\"npc_formid\":" + akActor.GetFormID() + \
        ",\"harm_act\":\"" + SNRom_Decorators.JsonEscape(asAct) + "\"" + \
        ",\"harm_what\":\"" + SNRom_Decorators.JsonEscape(asWhat) + "\"" + \
        ",\"harm_from\":\"" + asFrom + "\"" + SharingContext(akActor) + "}"
    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_harm_confirm", JudgeVariantName(), ctx, \
        Self, "SNRom_Bridge", "OnHarmConfirmed")
    If asFrom == "MAJOR"
        Diag(LOG_INFO(), "MAJOR away for " + _harmName + " sent to the betrayal check (rc=" + rc + \
            ", variant " + JudgeVariantName() + "). Act quoted: " + asAct)
    Else
        Diag(LOG_INFO(), "Betrayal for " + _harmName + " sent for a second look (rc=" + rc + \
            ", variant " + JudgeVariantName() + "). Act quoted: " + asAct)
    EndIf
    If rc != 1
        _harmActor = None
        If !_harmIsRetry
            Return QueueHarmRetry(akActor, asAct, asWhat, asFrom, abOthersOnly, "the call could not be sent")
        EndIf
        Return False
    EndIf
    Return True
EndFunction

String Function TextLanguageName() Global
    { THE LANGUAGE THE MODEL WRITES IN FOR THE PLAYER (2.3, L10n). Our prompts
      stay English - they are tuned in English, and the answer keywords our
      scripts parse must stay English - but the free text a player reads (a
      character's WHY and LIMIT, what moved a bond, a drift's pattern) comes
      out in their language, as SkyrimNet's own dialogue does through its
      Universal Translator speech pattern.

      "Game" (the default) follows Skyrim's own language, sLanguage in
      Skyrim.ini, as SeverActions' _nativeLang "auto" does. Returns an English
      name for the prompt ("German"), "English" when unknown.

      NAMED APART FROM THE CONFIG KEY: Papyrus interns strings by case, and a
      function called OutputLanguage would fold the literal "outputLanguage"
      onto itself and break the YAML lookup (see VariantName). }
    String pick = SkyrimNetApi.GetConfigString(CFG(), "outputLanguage", "Game")
    If pick != "" && pick != "Game"
        Return pick
    EndIf
    String code = SNRom_Decorators.Upper(Utility.GetINIString("sLanguage:General"))
    If code == "GERMAN"
        Return "German"
    ElseIf code == "FRENCH"
        Return "French"
    ElseIf code == "SPANISH"
        Return "Spanish"
    ElseIf code == "ITALIAN"
        Return "Italian"
    ElseIf code == "POLISH"
        Return "Polish"
    ElseIf code == "RUSSIAN"
        Return "Russian"
    ElseIf code == "CZECH"
        Return "Czech"
    ElseIf code == "JAPANESE"
        Return "Japanese"
    ElseIf code == "CHINESE"
        Return "Chinese"
    ElseIf code == "KOREAN"
        Return "Korean"
    ElseIf code == "PORTUGUESE"
        Return "Portuguese"
    ElseIf code == "TURKISH"
        Return "Turkish"
    ElseIf code == "DUTCH"
        Return "Dutch"
    ElseIf code == "HUNGARIAN"
        Return "Hungarian"
    ElseIf code == "ARABIC"
        Return "Arabic"
    ElseIf code == "HEBREW"
        Return "Hebrew"
    ElseIf code == "HINDI"
        Return "Hindi"
    EndIf
    Return "English"
EndFunction

String Function LanguageContext() Global
    { The language for a request's context JSON: "" for English, so an
      English game sends exactly what it always sent. }
    String lang = TextLanguageName()
    If lang == "English"
        Return ""
    EndIf
    Return ",\"out_language\":\"" + SNRom_Decorators.JsonEscape(lang) + "\""
EndFunction

String Function JudgeVariantName() Global
    { THE BETRAYAL CHECK MAY RUN ON A STRONGER MODEL (2.2, 2026-10-10). It is
      rare - only a BETRAYAL or MAJOR loss reaches it - and it is the call
      that decides whether a relationship breaks, so it is the one worth
      paying for while the routine scoring stays on a small local model.
      snrom_judgement is declared in the manifest for that. The DEFAULT stays
      snrom_background until it is proven that declaring a variant puts it in
      OpenRouter.yaml: snrom_background was first hand-added there, and an
      unknown variant answers nothing, silently. Named apart from the config
      key for the reason VariantName gives. }
    Return SkyrimNetApi.GetConfigString(CFG(), "llmJudgeVariant", "snrom_background")
EndFunction

Bool Function QueueHarmRetry(Actor akActor, String asAct, String asWhat, String asFrom, Bool abOthersOnly, String asWhy)
    { Holds a betrayal check to be asked again on the next talk tick. True
      when it is held (nothing is paid yet); False when the one slot is taken
      by someone else, and the caller counts it as MAJOR, away. }
    If _harmRetryActor != None && _harmRetryActor != akActor
        Diag(LOG_INFO(), "Betrayal for " + akActor.GetDisplayName() + " not checked - " + asWhy + \
            ", and another check is already waiting. Counted as MAJOR, away.")
        Return False
    EndIf
    _harmRetryActor = akActor
    _harmRetryAct = asAct
    _harmRetryWhat = asWhat
    _harmRetryFrom = asFrom
    _harmRetryOthers = abOthersOnly
    Diag(LOG_INFO(), "Betrayal check for " + akActor.GetDisplayName() + " held for the next talk tick - " + asWhy + ".")
    Return True
EndFunction

Function RetryHarmCheck()
    { The talk tick's first step: asks a held betrayal check again, when no
      other is out. A second failure counts it as MAJOR, away. }
    If _harmRetryActor == None || (_harmActor != None && !SlotStale(_harmPendingAt))
        Return
    EndIf
    Actor who = _harmRetryActor
    If !ConfirmHarm(who, _harmRetryAct, _harmRetryWhat, _harmRetryFrom, _harmRetryOthers)
        _harmRetryActor = None
        Diag(LOG_WARN(), "Betrayal check for " + who.GetDisplayName() + " failed twice - counted as MAJOR, away.")
        ApplyHarm(who, -SNRom_Decorators.WeightToPoints("MAJOR"), "MAJOR", _harmRetryWhat, _harmRetryOthers)
    EndIf
EndFunction

Event OnHarmConfirmed(String asResponse, Int aiSuccess)
    { The second look's answer. BETRAYAL pays the landing; WOUND pays MAJOR,
      away; NONE pays nothing, whichever way it was asked (2.8, wpm149: a
      MAJOR used to be paid even when the check found no such act, and the
      check was not shown what they overheard or saw, so it often could not
      find it; it reads the same record as the first call now). A failed
      or garbled answer counts as WOUND:
      the first reading found a real wrong, and only the largest cost needed
      the second. }
    Actor who = _harmActor
    String asked = _harmName
    String what = _harmWhat
    String act = _harmAct
    String from = _harmFrom
    Bool wasRetry = _harmIsRetry
    Bool othersOnly = _harmOthers
    _harmActor = None
    If who == None
        Return
    EndIf
    ; NO ANSWER AT ALL is the backend, not a judgement (2026-10-08: every call
    ; failed while the model server was off, and this charged -120). Asked
    ; again once; a second failure is a serious wrong, as before.
    If aiSuccess != 1 && !wasRetry
        If QueueHarmRetry(who, act, what, from, othersOnly, "the model did not answer")
            Return
        EndIf
    EndIf
    String verdict = ""
    If aiSuccess == 1
        String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
        If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
            Diag(LOG_ERROR(), "Betrayal check echo mismatch: asked about '" + asked + "', answered as '" + \
                echoed + "'. Counted as MAJOR, away.")
        Else
            verdict = SNRom_Decorators.Upper(SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "VERDICT:")))
        EndIf
    EndIf
    String why = SNRom_Decorators.FieldValue(asResponse, "WHY:")
    ; THIS READING DECIDES WHAT IT WAS ABOUT, when it says: it is the closer
    ; one. Silent, the first call's word stands. Someone who does not mind
    ; sharing is not broken with on a cause neither call named: MAJOR at most.
    If verdict != ""
        String cause = SNRom_Decorators.FieldValue(asResponse, "OTHERS_ONLY:")
        If SaysYes(cause)
            othersOnly = True
        ElseIf SaysNo(cause)
            othersOnly = False
        ElseIf verdict == "BETRAYAL" && !othersOnly
            Int band = SharingBand(who)
            If band == 1 || band == 2
                verdict = "WOUND"
                Diag(LOG_WARN(), "Betrayal for " + asked + " did not say whether it was only about " + \
                    "someone else, and they do not mind sharing - counted as a WOUND.")
            EndIf
        EndIf
    EndIf
    If verdict == "BETRAYAL"
        Diag(LOG_INFO(), "Betrayal for " + asked + " CONFIRMED: " + why)
        ApplyHarm(who, SNRom_Decorators.WeightToPoints("BETRAYAL"), "BETRAYAL", what, othersOnly)
    ElseIf verdict == "NONE"
        Diag(LOG_INFO(), from + " for " + asked + " NOT FOUND on a second look - nothing paid: " + why)
    ElseIf from == "MAJOR"
        ; Asked from below: a WOUND, or no usable answer, leaves the MAJOR.
        Diag(LOG_INFO(), "MAJOR away for " + asked + " was not a betrayal on a second look ('" + verdict + \
            "') - stays MAJOR: " + why)
        ApplyHarm(who, -SNRom_Decorators.WeightToPoints("MAJOR"), "MAJOR", what, othersOnly)
    Else
        If verdict != "WOUND"
            Diag(LOG_WARN(), "Betrayal check for " + asked + " gave no usable verdict ('" + verdict + \
                "', success " + aiSuccess + ") - counted as MAJOR, away.")
        Else
            Diag(LOG_INFO(), "Betrayal for " + asked + " judged a WOUND on a second look: " + why)
        EndIf
        ApplyHarm(who, -SNRom_Decorators.WeightToPoints("MAJOR"), "MAJOR", what, othersOnly)
    EndIf
EndEvent

Function ApplyTalkAward(Actor akActor, Int aiPoints, String asWeight, String asWhat)
    { Pacing lives HERE, not in the prompt. The model judges what happened;
      Papyrus decides how fast a relationship is allowed to move. }
    Int points = aiPoints
    String w = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asWeight))
    ; RUPTURE shares every piece of LANDMARK's machinery - the same rarity
    ; cooldown, the same daily-cap exemption, a persistent event - because it is
    ; the same KIND of event pointing the other way. The day two people stop
    ; being what they were is exactly as defining as the day they started, and
    ; should be no easier to do twice in a week.
    ;
    ; TWO ROUTES REACH IT, and both must be caught: the explicit RUPTURE weight,
    ; and the older LANDMARK + DIRECTION:AWAY combination that has always been
    ; possible. Checking the sign rather than the word catches both, and catches
    ; any future signed weight for free.
    Bool betrayal = w == "BETRAYAL"
    Bool rupture  = (w == "RUPTURE") || (w == "LANDMARK" && points < 0)
    Bool landmark = (w == "LANDMARK") && !rupture
    Bool defining = landmark || rupture || betrayal
    ; A BETRAYAL HAS ITS OWN COOLDOWN (2.2): sharing LANDMARK's would turn a
    ; betrayal two days after a wedding into a mere wrong.
    String coolKey = "SNRom_LastLandmark"
    If betrayal
        coolKey = "SNRom_LastBetrayal"
    EndIf
    Float now = Utility.GetCurrentGameTime()

    ; -- A STATE CANNOT BE ENTERED TWICE -------------------------------------
    ; Lisette was paid a landmark 350 for agreeing to marry, and 350 again 6.9
    ; game days later for agreeing to marry a second time. Neither award broke a
    ; rule: talkLandmarkDays is 3.0, and the gate limits how OFTEN a bond may be
    ; redefined, not what the redefinition is about.
    ;
    ; That is the right shape for most beats - "we grew closer than we were" can
    ; honestly happen more than once, so a generic landmark stays repeatable and
    ; is guarded only by the cooldown below. What cannot honestly happen twice is
    ; ENTERING A STATE YOU ARE ALREADY IN. Nobody agrees to marry the person they
    ; are already married to.
    ;
    ; The latch is a COMPARISON, not a flag, which is why there is no unlatch
    ; anywhere: it tests the stored state against the CURRENT one. A divorce drops
    ; the current state, the two stop matching, and the next real transition pays
    ; in full. The release is the event, which is what the design asked for.
    ;
    ; RUPTURES ARE EXEMPT. A negative landmark is not entering a state, and two
    ; people at the same rung can wound each other more than once.
    ;
    ; Doubly worth having now: Bond Pace multiplies earnings, so on Fast a
    ; double-paid landmark is 700 a time. The amplifier shipped in 1.1.2 before
    ; this leak was closed.
    Int commitState = CommitmentState(akActor)
    If landmark && commitState > 0 && \
       StorageUtil.GetIntValue(akActor, "SNRom_LandmarkState", 0) == commitState
        Diag(LOG_INFO(), "Landmark for " + akActor.GetDisplayName() + \
            " downgraded - already at commitment state " + commitState + \
            " and a landmark was already paid for reaching it. Nothing new was decided.")
        points   = SNRom_Decorators.WeightToPoints("MAJOR")
        landmark = False
        defining = False
    EndIf

    If defining
        ; A relationship gets to be redefined rarely. Without this, two
        ; enthusiastic conversations in an afternoon would carry someone from
        ; Stranger most of the way to Confidant.
        Float lmCool = SkyrimNetApi.GetConfigFloat(CFG(), "talkLandmarkDays", 3.0)
        If (now - StorageUtil.GetFloatValue(akActor, coolKey, -999.0)) < lmCool
            Diag(LOG_INFO(), "Defining moment (" + w + ") for " + akActor.GetDisplayName() + \
                " downgraded - one was recorded within the last " + lmCool + " days")
            ; Downgrade toward the ORDINARY weight in the same direction. A
            ; second rupture inside the window is still a bad conversation; it
            ; must not silently become a POSITIVE 120 the way it would if both
            ; branches downgraded to MAJOR.
            If rupture || betrayal
                points = -SNRom_Decorators.WeightToPoints("MAJOR")
            Else
                points = SNRom_Decorators.WeightToPoints("MAJOR")
            EndIf
            landmark = False
            rupture  = False
            betrayal = False
            defining = False
        Else
            StorageUtil.SetFloatValue(akActor, coolKey, now)
            If landmark && commitState > 0
                StorageUtil.SetIntValue(akActor, "SNRom_LandmarkState", commitState)
            EndIf
        EndIf
    EndIf

    ; -- A HEAVY BLOW, NOT A RUN OF THEM (2.2, 2026-10-10) ---------------------
    ; MAJOR away is the largest ordinary loss, and it can take a resentful bond
    ; on into Enemy: mistreatment that goes on is meant to (the author: "a
    ; person can only take so much abuse"). What it must not do is land three
    ; times in an afternoon and make Enemy of one bad scene. So, like LANDMARK,
    ; one a talkLandmarkDays window; inside it a MAJOR away counts as REAL.
    If w == "MAJOR" && points < 0
        Float majCool = SkyrimNetApi.GetConfigFloat(CFG(), "talkLandmarkDays", 3.0)
        If (now - StorageUtil.GetFloatValue(akActor, "SNRom_LastMajorAway", -999.0)) < majCool
            Diag(LOG_INFO(), "MAJOR away for " + akActor.GetDisplayName() + \
                " counted as REAL - one was recorded within the last " + majCool + " days")
            points = -SNRom_Decorators.WeightToPoints("REAL")
        Else
            StorageUtil.SetFloatValue(akActor, "SNRom_LastMajorAway", now)
        EndIf
    EndIf

    ; -- SCALE ONCE, HERE, AND USE THE RESULT EVERYWHERE ---------------------
    ; points is the weight the assessor chose. awarded is what actually lands.
    ; Keeping both is the fix for two bugs found together on 2026-08-27.
    ;
    ; THE LOG WAS LYING. The award line reported "SMALL 10 pts" while Romantasy
    ; recorded 5 - the Diag was composed from the unscaled value and the scaling
    ; happened later, inside the ModifyPoints call. On Slow every line overstated
    ; by double; on Fast it halved. This log is how the mod gets diagnosed, so a
    ; number in it that never happened is worse than no number at all.
    ;
    ; THE LEVER WAS QUADRATIC, which only became visible once the two numbers
    ; were put side by side. The daily cap was scaled but the running total
    ; counted RAW points, so Slow halved each award AND halved how many fit in a
    ; day - 50 points where 100 was intended, 800 on Fast where 400 was.
    ; Counting the APPLIED value against the scaled cap makes it linear: the
    ; same number of awards a day at every setting, each worth proportionally
    ; more or less. That is what one lever is supposed to mean.
    Int awarded = ScaleAward(points)
    ; A BETRAYAL LANDS, IT IS NOT A SIZE (2.2, WP-N). How far it falls is set
    ; by how close they were, and Bond Pace does not shrink it: pace is how
    ; fast a bond is EARNED, and this is the bond being broken.
    If betrayal
        Int base = PointsOf(akActor)
        ; From before a breakup in the same encounter, if there was one
        ; (EndRomance): within a game day, and read once.
        Int before = StorageUtil.GetIntValue(akActor, "SNRom_EndedFromPoints", 0)
        If before > base && (now - StorageUtil.GetFloatValue(akActor, "SNRom_EndedAt", -999.0)) <= 1.0
            Diag(LOG_INFO(), "Betrayal for " + akActor.GetDisplayName() + " measured from " + before + \
                " pts, their standing before the breakup in the same encounter (now " + base + ").")
            base = before
        EndIf
        StorageUtil.UnsetIntValue(akActor, "SNRom_EndedFromPoints")
        awarded = BetrayalLanding(base) - PointsOf(akActor)
        If awarded > 0
            awarded = 0
        EndIf
    EndIf
    awarded = ClimbRate(akActor, awarded)

    ; Daily budget, so ordinary conversation cannot be farmed. Landmarks are
    ; deliberately exempt: the whole point is that the day two people decide
    ; what they are to each other is not an ordinary day.
    If !defining
        ; THE CAP SCALES WITH THE LEVER, or the fast end silently stops being fast.
        ; talkDailyCap is 200 - four REAL awards. Triple the awards without
        ; touching the cap and a talkative day hits the ceiling three times sooner,
        ; so "Much Faster" would quietly become "Normal, but earlier" with nothing
        ; saying so. Scaling it keeps the setting honest in both directions.
        Int cap = ScaleBudget(SkyrimNetApi.GetConfigInt(CFG(), "talkDailyCap", 200))
        Int day = now as Int
        If StorageUtil.GetIntValue(akActor, "SNRom_TalkDay", -1) != day
            StorageUtil.SetIntValue(akActor, "SNRom_TalkDay", day)
            StorageUtil.SetIntValue(akActor, "SNRom_TalkToday", 0)
        EndIf
        Int spent = StorageUtil.GetIntValue(akActor, "SNRom_TalkToday", 0)
        Int room = cap - spent
        If room <= 0
            Diag(LOG_INFO(), "Daily conversation budget spent for " + akActor.GetDisplayName() + " - award dropped")
            Return
        EndIf
        If awarded > room
            awarded = room
        ElseIf awarded < -room
            awarded = -room
        EndIf
        Int used = awarded
        If used < 0
            used = -used
        EndIf
        StorageUtil.SetIntValue(akActor, "SNRom_TalkToday", spent + used)
    EndIf

    ; CHECK THE RETURN. In 1.x Romantasy rejected points for an actor it did not
    ; yet consider enrolled - it snapshotted its roster at LOAD, so every NPC
    ; enrolled during a session was invisible to it until the next one.
    ; Ignoring the return meant writing a ledger row for an award that never
    ; happened. From 2.0 the one refusal left is a Romantasy copy that did not
    ; verify (ImportPoints), and the rule stands.
    ;
    ; Observed 2026-08-01: Svana lost 40 and Haelga lost 350 - the first LANDMARK
    ; this project ever produced - both recorded in the ledger as if they landed,
    ; both actually discarded. The tell is `ta:-1`, i.e. GetLevel() == 0.
    ; analyze_romance.py would have reported ~390 phantom points as earned.
    ; The one moment in normal play where an award must not reach Romantasy: it
    ; would carry an unanswered romance into Lover. Withheld, not written and
    ; corrected, so there is no false LOVER splash and no phantom tier event.
    ;
    ; EARNED, so the consent gate inside ApplyDepth decides the withhold.
    _awarding = akActor
    Int result = ApplyDepth(akActor, awarded, asWhat, True, "talk")
    If result == DEPTH_WITHHELD()
        _awarding = None
        Ledger(akActor, "withheld", "", awarded, 1, asWhat)
        Return
    EndIf
    Bool applied = result > 0
    If !applied
        ; Roll back what we already spent. Without this a rejected award still
        ; burns the 3-day landmark cooldown and the daily conversation budget -
        ; so Haelga's lost 350 would ALSO have downgraded her next genuine
        ; landmark to MAJOR, for an award that never existed.
        If defining
            StorageUtil.UnsetFloatValue(akActor, coolKey)
            ; And the state latch, for the same reason - a refused award must not
            ; consume the one landmark this transition is allowed.
            StorageUtil.UnsetIntValue(akActor, "SNRom_LandmarkState")
        Else
            Int refund = awarded
            If refund < 0
                refund = -refund
            EndIf
            StorageUtil.SetIntValue(akActor, "SNRom_TalkToday", \
                StorageUtil.GetIntValue(akActor, "SNRom_TalkToday", 0) - refund)
        EndIf
        Diag(LOG_ERROR(), "Could not write " + awarded + " pts for " + \
            akActor.GetDisplayName() + " - their points are not ours yet and could not be " + \
            "brought over from Romantasy (see the line above). Award LOST, no ledger row written.")
        _awarding = None
        Return
    EndIf
    Ledger(akActor, "talk", "", awarded, 1, asWhat)
    ; REPORT BOTH. The weight the assessor chose is diagnostically useful and so
    ; is the number that landed; showing only one of them is how this was missed.
    String paceNote = ""
    If betrayal
        paceNote = " - lands at " + PointsOf(akActor) + " (" + TierName(TierOf(akActor)) + \
            "), by how close they were; Bond Pace does not apply"
    ElseIf awarded != points
        paceNote = " -> " + awarded + " applied (Bond Pace: " + \
            SkyrimNetApi.GetConfigString(CFG(), "bondPace", "Normal") + ")"
    EndIf
    Diag(LOG_INFO(), "Talk award for " + akActor.GetDisplayName() + ": " + \
        asWeight + " " + points + " pts" + paceNote + " - " + asWhat)

    ; Only a redefinition is worth writing into the world as an event others
    ; can refer to. Everything smaller is a private shift and stays one.
    If landmark
        SkyrimNetApi.RegisterPersistentEvent(akActor.GetDisplayName() + " and " + \
            Game.GetPlayer().GetDisplayName() + " have named what they are to each other." + InTheirWords(akActor, asWhat), \
            akActor, Game.GetPlayer())
    EndIf

    ; A rupture ENDS things, so it does more than score. EndRomance clears the
    ; spark and caps depth; doing it here rather than in the handler keeps the
    ; whole "what a weight means" decision in one place.
    ;
    ; Ordered AFTER the ModifyPoints above so the -350 lands first and the cap
    ; is applied to the post-award total. Reversing them would let the cap pull
    ; someone to 1500 and the award then drop them to 1150, which is a second
    ; punishment for one event.
    If rupture
        SkyrimNetApi.RegisterPersistentEvent(akActor.GetDisplayName() + " and " + \
            Game.GetPlayer().GetDisplayName() + " are no longer what they were to each other." + InTheirWords(akActor, asWhat), \
            akActor, Game.GetPlayer())
        EndRomance(akActor, asWhat)
    EndIf

    ; A BETRAYAL ends a romance by itself: it always lands below Stranger,
    ; and ApplyDepth ends a romance that falls there. What is recorded here
    ; is the event, so it is part of what they remember.
    If betrayal
        SkyrimNetApi.RegisterPersistentEvent(akActor.GetDisplayName() + " feels betrayed by " + \
            Game.GetPlayer().GetDisplayName() + "." + InTheirWords(akActor, asWhat), akActor, Game.GetPlayer())
    EndIf
    ; This award WAS the check: a romance it ended must not ask for another.
    StorageUtil.UnsetIntValue(akActor, "SNRom_TalkSoon")
    _awarding = None

    ; WHOEVER WAS THERE IS JUDGED TOO (2.2, 2026-10-09). A large swing in one
    ; bond happened in front of people: Vivienne and Sebione stood by while
    ; Silana's betrayal played out, and nothing brought their checks forward.
    ; Their checks read what they heard (WHAT THEY OVERHEARD) and may well
    ; answer NOTHING; the point is that they are asked.
    If betrayal || rupture || landmark || awarded >= 120 || awarded <= -120
        String why = "they were there when " + akActor.GetDisplayName() + "'s bond moved " + awarded
        Int n = 0
        If _observers
            n = _observers.Length
        EndIf
        Int i = 0
        While i < n
            If _observers[i] != None && _observers[i] != akActor
                AssessSoon(_observers[i], why)
            EndIf
            i += 1
        EndWhile
    EndIf
EndFunction

Int Function BetrayalLanding(Int aiPoints) Global
    { Where a BETRAYAL leaves a bond (2.2, WP-N): -(500 + half of whatever
      positive standing they had), never below BETRAYAL_DEEPEST from above
      zero. The closer they were, the deeper the cut: a Stranger lands at -500
      (Disliked), a Friend at 1200 at -1100 (Resentful), and anyone from about
      1500 up at -1250, the middle of Resentful.

      NOT ENEMY IN ONE STEP (the author, 2026-10-10). Enemy is the tier where
      someone may act to harm the player, and other mods will read it that
      way; one verdict, however well checked, should not carry a beloved
      spouse there. A betrayal from someone who loved them leaves them deeply
      hurt and wanting distance - Resentful - with room for the resentment to
      deepen if the abuse goes on.

      Someone already below Stranger falls 500 further, one tier: betrayed
      again while resentful is the way into Enemy, as is mistreatment that
      continues (ordinary AWAY awards, paced by the MAJOR-away cooldown and
      the daily cap). }
    Int landing = -500
    If aiPoints > 0
        landing = -500 - (aiPoints / 2)
        If landing < BETRAYAL_DEEPEST()
            landing = BETRAYAL_DEEPEST()
        EndIf
    ElseIf aiPoints < 0
        landing = aiPoints - 500
    EndIf
    If landing < POINTS_FLOOR()
        landing = POINTS_FLOOR()
    EndIf
    Return landing
EndFunction

Int Function BETRAYAL_DEEPEST() Global
    { The lowest a first betrayal lands from a positive standing: the middle
      of Resentful (-1000 to -1499). }
    Return -1250
EndFunction

Int Function ClimbRate(Actor akActor, Int aiAwarded) Global
    { TRUST COMES BACK SLOWER THAN IT WENT (2.2, WP-N). An earned gain while
      the bond is below zero counts at half, after Bond Pace, never less than
      1 so it always registers. Earned awards only - talk and moments; a seed,
      a release from the hold and a developer tool are not earnings. }
    If aiAwarded <= 0 || PointsOf(akActor) >= 0
        Return aiAwarded
    EndIf
    Int half = aiAwarded / 2
    If half < 1
        half = 1
    EndIf
    Return half
EndFunction

Function AssessNextSpark()
    { Picks ONE eligible character who can observe the player (Observers) and
      asks whether the bond has crossed. A non-follower can spark (design 3.2,
      question 9).

      One at a time, on a long interval, because this is a once-per-NPC
      transition that rewrites how she speaks for the rest of the game. There
      is no value in asking often and real cost in asking carelessly. }
    If !_ready
        Return
    EndIf
    If SkyrimNetApi.GetConfigBool(CFG(), "sparkEnabled", True) == False
        Return
    EndIf
    If _sparkActor != None
        If SlotStale(_sparkPendingAt)
            Diag(LOG_WARN(), "Spark slot held by " + _sparkName + \
                " with no callback for " + PendingTimeoutSeconds() + \
                "s - releasing. Two causes look identical from here: the prompt failed to " + \
                    "render, or the LLM call timed out. SkyrimNet.log tells them apart - a " + \
                    "template error names the file, while Request timeout, Transferred a " + \
                    "partial file or a JSON parse error means the backend, not us.")
            _sparkActor = None
        Else
            Return                              ; one assessment genuinely in flight
        EndIf
    EndIf

    ; Most overdue wins - same starvation fix as AssessNextTalk, and it matters
    ; MORE here. Spark fires once per NPC ever, so a follower stuck behind two
    ; earlier enrollments could never cross into romance at all, however long
    ; she traveled. Still exactly one per tick.
    Float now = Utility.GetCurrentGameTime()
    Float cooldown = SkyrimNetApi.GetConfigFloat(CFG(), "sparkCooldownHours", 6.0) / 24.0
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    Actor pick = None
    Float bestWait = -1.0
    ; Someone a conversation flagged (WantSpark) goes ahead of the overdue, so
    ; the read lands while what earned it is still in the recent record.
    Bool pickWanted = False
    While i < n
        Actor a = _observers[i]
        If a != None && SparkCandidate(a, now, cooldown)
            Bool wanted = StorageUtil.GetIntValue(a, "SNRom_SparkWanted", 0) == 1
            Float last = StorageUtil.GetFloatValue(a, "SNRom_LastSparkCheck", 0.0)
            If (wanted && !pickWanted) || (wanted == pickWanted && (now - last) > bestWait)
                bestWait   = now - last
                pick       = a
                pickWanted = wanted
            EndIf
        EndIf
        i += 1
    EndWhile

    If pick == None
        Return
    EndIf
    StorageUtil.SetFloatValue(pick, "SNRom_LastSparkCheck", now)
    StorageUtil.UnsetIntValue(pick, "SNRom_SparkWanted")
    If pickWanted
        Diag(LOG_INFO(), "Spark queue: picked " + pick.GetDisplayName() + " now - a conversation showed romantic interest.")
    Else
        Diag(LOG_DEBUG(), "Spark queue: picked " + pick.GetDisplayName() + \
            " after " + (bestWait * 24.0) + " game hours waiting")
    EndIf
    AssessSpark(pick)
EndFunction

Bool Function SparkCandidate(Actor akActor, Float afNow, Float afCooldown)
    { Cheap local filters BEFORE spending an LLM call. }
    If SNRom_Decorators.IsSparked(akActor)
        Return False                            ; once only, ever
    EndIf
    If TierOf(akActor) < 0
        Return False                            ; nobody falls for someone they dislike (2.2)
    EndIf
    ; Alive and near the player already: akActor comes from Observers. This
    ; asked IsFollowing until 2.0; anyone enrolled can spark (design 3.2).

    ; ---- TENURE GATE ------------------------------------------------------
    ; An NPC's FIRST assessment runs with SNRom_LastSparkCheck at 0.0, so the
    ; prompt window is unbounded - her whole history and diary judged at once.
    ; Every NPC gets exactly one of those, and on 2026-07-31 three in a row came
    ; back YES (Nicollette, Kayla, Jordis), each on her first look. That does not
    ; settle with time: each NEW companion repeats it, so the spark stops being a
    ; rare crossing and becomes "enrolled, therefore in love" - precisely the
    ; outcome this gate exists to prevent.
    ;
    ; Papyrus, not prose. The prompt cannot be trusted to hold a line the model
    ; is free to reason past, and prompt-lessons records this project
    ; over-correcting three separate times when a threshold was tightened in
    ; wording. A hard gate is also unbypassable in the one direction that
    ; matters: SNRom_Sparked is once-per-NPC-ever and cannot be undone.
    ;
    ; The exemption is the forward hook for tier seeding. SNRom_SeedRomantic is
    ; written by nothing yet, so it reads 0 and the gate always applies today.
    ; When seeding lands, an NPC whose romance is an ESTABLISHED FACT (MARAS
    ; married/engaged, or vanilla relationship rank 4) gets flagged and skips
    ; the wait - a spouse should not serve a probation period. Deliberately NOT
    ; keyed off points or tier: a seeded bond depth says they have history, not
    ; that she is in love with him.
    ;
    ; 2.6.1: A SPARK IS INTEREST BEGINNING, NOT FALLING. The default wait is six
    ; game hours (was two days), and someone a conversation flagged as showing
    ; romantic interest (SNRom_SparkWanted) skips it: the judge is then looking
    ; at a moment the talk judge just saw, not at a whole history on arrival.
    Bool wanted = StorageUtil.GetIntValue(akActor, "SNRom_SparkWanted", 0) == 1
    If StorageUtil.GetIntValue(akActor, "SNRom_SeedRomantic", 0) != 1
        Float enrolled = StorageUtil.GetFloatValue(akActor, "SNRom_EnrolledAt", 0.0)
        If enrolled <= 0.0
            ; Enrolled before this key existed. Stamp it now and start her clock
            ; from here - a self-healing backfill. Writing inside a predicate is
            ; deliberate: it is idempotent, happens once per actor, and the
            ; alternative is an NPC who can never become eligible at all.
            StorageUtil.SetFloatValue(akActor, "SNRom_EnrolledAt", afNow)
            enrolled = afNow
        EndIf
        If !wanted && (afNow - enrolled) < SkyrimNetApi.GetConfigFloat(CFG(), "sparkMinDaysEnrolled", 0.25)
            Return False
        EndIf
    EndIf
    If !akActor.Is3DLoaded()
        Return False                            ; not present; recent dialogue cannot be about her
    EndIf
    ; Orientation gate. Almost always passes today because orientation is
    ; UNKNOWN for nearly everyone and RomanceOk is permissive unless STATED -
    ; but when it IS known, sparking an impossible pairing would strand the
    ; bond at the "cannot quite become it" rung forever.
    If !SNRom_Decorators.RomanceOk(akActor)
        Return False
    EndIf
    ; A flagged read waits an hour since the last, not the full cooldown, so a
    ; long flirtatious evening is read about hourly rather than every verdict.
    Float need = afCooldown
    If wanted && need > (1.0 / 24.0)
        need = 1.0 / 24.0
    EndIf
    Return (afNow - StorageUtil.GetFloatValue(akActor, "SNRom_LastSparkCheck", 0.0)) >= need
EndFunction

Function WantSpark(Actor akActor, String asWhy)
    { Ask for a spark read soon, out of the queue's turn. Sets a flag rather
      than calling the assessor, so a busy slot or someone out of sight loses
      nothing: the tick serves the flag first once they can be read. Cleared
      when the read is sent. A prior NO does not stop this - new evidence is
      exactly what a NO was waiting for. }
    If akActor == None || !_ready
        Return
    EndIf
    If SNRom_Decorators.IsSparked(akActor) || TierOf(akActor) < 0
        Return
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_SparkWanted", 0) != 1
        StorageUtil.SetIntValue(akActor, "SNRom_SparkWanted", 1)
        Diag(LOG_INFO(), "Spark read wanted for " + akActor.GetDisplayName() + " - " + asWhy + ".")
    EndIf
    AssessNextSpark()
EndFunction

Function AssessSpark(Actor akActor)
    _sparkActor = akActor
    _sparkName  = akActor.GetDisplayName()
    _sparkPendingAt = Utility.GetCurrentRealTime()
    ; Ardor is passed so the assessment can calibrate against HER rather than
    ; against a fixed threshold. The same words mean different things from
    ; different people: warmth from a reserved character is evidence, the same
    ; warmth from an effusive one is her ordinary register. Without this the
    ; judgment is uniform, which makes everyone equally hard to reach instead
    ; of differently hard - the opposite of the point.
    String ctx = "{\"npc_name\":\"" + _sparkName + "\"" + \
        ",\"npc_formid\":" + akActor.GetFormID() + \
        ",\"npc_ardor\":\"" + SNRom_Decorators.ArdorWord(StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2)) + "\"" + MarasContext(akActor) + LanguageContext() + "}"
    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_spark_assess", VariantName(), ctx, \
        Self, "SNRom_Bridge", "OnSparkAssessed")
    Diag(LOG_INFO(), "Spark assessment sent for " + _sparkName + " (rc=" + rc + ")")
    If rc != 1
        _sparkActor = None
    EndIf
EndFunction

Event OnSparkAssessed(String asResponse, Int aiSuccess)
    Actor who = _sparkActor
    String asked = _sparkName
    _sparkActor = None

    If who == None || aiSuccess != 1
        Return                                  ; silence; it will be asked again
    EndIf

    ; Echo check, same reasoning as disposition authoring: models answer as a
    ; nearby NPC often enough that a mismatched name must void the response.
    ; Getting this wrong here is worse - it would spark the wrong person.
    String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
    If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
        Diag(LOG_ERROR(), "Spark echo mismatch: asked about '" + asked + "', answered as '" + echoed + "'. Discarded.")
        Return
    EndIf

    String verdict = SNRom_Decorators.Upper(SNRom_Decorators.FieldValue(asResponse, "CROSSED:"))
    String momentText = SNRom_Decorators.FieldValue(asResponse, "MOMENT:")

    ; Require an affirmative AND a stated moment. "YES" with no moment means
    ; the model asserted a crossing it could not point at, which is exactly
    ; the answer not to act on - and MOMENT is the last field, so its absence
    ; also catches a truncated response.
    If verdict != "YES"
        ; A CLEAN NO IS AN ANSWER, and recording it is what frees the bond to
        ; climb. Until this existed, "no romance here" and "never asked" looked
        ; identical, so HoldShortOfLover could not tell a deep friendship from
        ; an unexamined one.
        StorageUtil.SetIntValue(who, "SNRom_SparkDecided", 1)
        Diag(LOG_INFO(), "No spark for " + asked + " (answered '" + verdict + "')")
        ; Anything held back while the answer was pending was held for a question
        ; that will now never be put. A platonic bond has no consent to give, so
        ; the points are simply owed.
        Int held = StorageUtil.GetIntValue(who, "SNRom_BankedPoints", 0)
        If held > 0
            StorageUtil.UnsetIntValue(who, "SNRom_AskPending")
            ; The bank is cleared only once the release lands, as in
            ; AcceptRomance: clearing it first lost it whenever Romantasy
            ; refused someone not following.
            If ApplyDepth(who, held, "Held while the bond was still unnamed", True, "released") > 0
                StorageUtil.UnsetIntValue(who, "SNRom_BankedPoints")
                ApiTouch(who)
                Ledger(who, "unbank", "", held, 1, "Released - judged platonic")
                Diag(LOG_INFO(), "Released " + held + " pts held for " + asked +                     " while the spark was undecided - judged platonic, so depth is free. " +                     "Now " + PointsOf(who) + " pts.")
            EndIf
        EndIf
        Return
    EndIf
    If momentText == "" || SNRom_Decorators.Upper(momentText) == "NONE"
        Diag(LOG_WARN(), "Spark claimed for " + asked + " with no moment named - discarded")
        Return
    EndIf

    ApplySpark(who, momentText)
EndEvent

Bool Function SparkDecided(Actor akActor) Global
    { Has the spark assessor ever returned a USABLE verdict for this actor?

      THE THIRD STATE, and its absence is what let Jarl Laila Law-Giver cross
      into Lover unasked on 2026-09-05. Before this there were two observable
      conditions - sparked, and not sparked - and "judged platonic" was
      indistinguishable from "never looked at". HoldShortOfLover keys on the
      difference: a bond JUDGED platonic must climb freely to Spouse-tier depth,
      but one nobody has judged yet has to wait, because the question it would
      be asked has not been put.

      SET ONLY BY A CLEAN VERDICT. An echo mismatch, a truncated response, a
      YES with no moment named - none of those are answers, and marking them
      decided would silence the gate on exactly the actors whose reads are
      failing. }
    If akActor == None
        Return False
    EndIf
    Return StorageUtil.GetIntValue(akActor, "SNRom_SparkDecided", 0) == 1
EndFunction

Function RequestSparkNow(Actor akActor)
    { Ask the spark assessor about someone OUT OF TURN, bypassing the tenure and
      cooldown gates that the tick applies.

      WHY THE TICK IS NOT ENOUGH. SparkCandidate makes an actor wait
      sparkMinDaysEnrolled (2.0 then, 0.25 from 2.6.1) unless SNRom_SeedRomantic is set, and that flag
      is only written for a romance the game RECORDS - a MARAS marriage or
      vanilla rank 4. Laila had neither: a fresh enrollment, a seed read of
      DEVOTED from a diary describing physical intimacy, and 1999 points inside
      0.2 game days. The talk assessor reached her long before the spark
      assessor was allowed to.

      This does NOT set the spark, and that distinction is the same one
      SeedRomanticFlag makes: the assessor still decides, it is simply asked
      sooner. Everything that protects the answer stays - the echo check, the
      required moment, RomanceOk, and the single pending slot.

      Cheap and self-limiting: it declines immediately if a read is already out,
      if they are already sparked, or if a verdict is already on record. }
    If akActor == None || !_ready
        Return
    EndIf
    If SNRom_Decorators.IsSparked(akActor) || SparkDecided(akActor)
        Return
    EndIf
    If TierOf(akActor) < 0
        Diag(LOG_INFO(), "Spark read for " + akActor.GetDisplayName() + " not asked - " + \
            TierName(TierOf(akActor)) + ", below Stranger.")
        Return
    EndIf
    If !akActor.Is3DLoaded()
        Return                                  ; the prompt reads recent dialogue
    EndIf
    If !SNRom_Decorators.RomanceOk(akActor)
        Return                                  ; sparking an impossible pairing strands it
    EndIf
    If _sparkActor != None
        ; The tick will come round again, and HoldShortOfLover keeps holding
        ; until it does, so this costs nothing but a log line.
        Diag(LOG_DEBUG(), "Spark request for " + akActor.GetDisplayName() +             " deferred - a read for " + _sparkName + " is still out.")
        Return
    EndIf
    Diag(LOG_INFO(), "Asking the spark assessor about " + akActor.GetDisplayName() +         " out of turn - they are deep enough that the next award could cross Lover.")
    AssessSpark(akActor)
EndFunction

Function ApplySpark(Actor akActor, String asMoment)
    { The crossing itself. Everything AutoEnroll deliberately withheld happens
      here, because now something actually has happened. }
    StorageUtil.SetIntValue(akActor, "SNRom_Sparked", 1)
    ApiTouch(akActor)
    StorageUtil.SetIntValue(akActor, "SNRom_SparkDecided", 1)
    StorageUtil.SetFloatValue(akActor, "SNRom_SparkedAt", Utility.GetCurrentGameTime())
    ApiTouch(akActor)
    ; A HOLD THAT PREDATES THE VERDICT NOW HAS ITS QUESTION. Points banked while
    ; the spark was undecided were withheld precisely because nobody could be
    ; asked yet; the moment the answer is YES, the asking is owed. Without this
    ; the bank would sit until the next award happened to arrive.
    If StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0) > 0
        StorageUtil.SetIntValue(akActor, "SNRom_AskPending", 1)
        Diag(LOG_INFO(), "Spark confirmed for " + akActor.GetDisplayName() +             " with " + StorageUtil.GetIntValue(akActor, "SNRom_BankedPoints", 0) +             " pts already held - raising the question now.")
    EndIf

    ApplyDepth(akActor, ScaleAward(25), asMoment, False, "spark")

    ; A SPARK IS HERS ALONE, SO IT IS A THOUGHT, NOT AN EVENT. This used to be
    ; RegisterPersistentEvent("<her> and <player> have reached an understanding
    ; neither has named. <moment>"), which is wrong twice over. It claims a
    ; MUTUAL understanding for a verdict judged "from her side - unrequited is a
    ; real answer" (the spark prompt's own words). And a persistent event is
    ; shared history: Gisli's, 2026-09-24, reached Jordis's dialogue prompts 7
    ; times as `Gisli (to Haruk): *...I let him overpower me on the furs...*`,
    ; spoken aloud as far as every bystander could tell, and fed SkyrimNet's
    ; agency engine and memory builder besides.
    ;
    ; GenerateNPCThought (Beta 25) stores a thought whose audience is the
    ; thinking NPC only and surfaces it in HER later prompts - the private
    ; shift the romantic ladder's first rung already describes ("you have not
    ; named it, even to yourself"). It can skip on SkyrimNet's thought cooldown
    ; or while she sleeps; that loses only colour, because the spark itself is
    ; the StorageUtil flag above and the Romantasy entry, not this line.
    Int thoughtRc = SkyrimNetApi.GenerateNPCThought(akActor, "Something has shifted in how you regard " + \
        Game.GetPlayer().GetDisplayName() + ", though you have said nothing of it and do not know whether it is returned. What did it: " + asMoment)
    If thoughtRc != 0
        Diag(LOG_WARN(), "Spark thought for " + akActor.GetDisplayName() + " was not generated (rc=" + thoughtRc + \
            ") - the spark stands; only the private thought is missing.", True)
    EndIf

    Ledger(akActor, "spark", "", 25, 1, asMoment)
    Diag(LOG_INFO(), "SPARK: " + akActor.GetDisplayName() + " crossed into romance - " + asMoment)
EndFunction

; ===========================================================================
; Disposition drift - people change, but not overnight and not for one night
;
; THE PROBLEM THIS SOLVES IS NOT "characters never change". It is that they
; used to change INSTANTLY and IDENTICALLY: whatever her disposition said, the
; player could have anyone in love, in bed and pregnant inside a day. The
; opposite failure is just as bad - a character who flips on every good evening
; is not evolving, she is unpredictable.
;
; So the rule is a PATTERN, not an event. Three independent gates, all in
; Papyrus where a model cannot reason past them:
;
;   1. TIME     - driftMinDays game days since her last review.
;   2. EVIDENCE - driftMinEvents scoring events since her last review, counted
;                 in Ledger. A quiet fortnight earns no review at all.
;   3. ONE RUNG - whatever comes back, ApplyDrift moves her at most one step.
;                 Reaching NEVER from CASUAL takes three separate reviews, each
;                 with its own pattern behind it.
;
; NOT A RE-AUTHOR. A full re-author asks "who is this person" from scratch and
; every field is free to move for no reason - Elisif came back ROMANTIC,
; ROMANTIC, then GUARDED across three runs with no gameplay between them. This
; asks ONE narrow question, supplies the CURRENT value, and treats "unchanged"
; as the cheapest and most likely answer.
;
; ORIENTATION IS NOT ON THE LADDER. Who someone is attracted to does not drift
; because of a good month, and a wrong answer there would be both offensive and
; unfixable. Only intimacy, ardor and exclusivity rotate.
;
; NOTHING HERE IS A ONE-WAY DOOR. NEVER is reachable and it is leavable; it
; just takes as long to walk back as it took to reach. Only genuinely asexual,
; celibate or monastic characters should sit there permanently, and that is the
; authoring prompt's job, not this one's.
; ===========================================================================

Actor  _driftActor
String _driftName
Int    _driftField
Float  _driftPendingAt

Int Function DRIFT_INTIMACY() Global
    Return 0
EndFunction

Int Function DRIFT_ARDOR() Global
    Return 1
EndFunction

Int Function DRIFT_EXCLUSIVITY() Global
    Return 2
EndFunction

String Function DriftFieldName(Int aiField) Global
    If aiField == DRIFT_INTIMACY()
        Return "INTIMACY"
    ElseIf aiField == DRIFT_ARDOR()
        Return "ARDOR"
    EndIf
    Return "EXCLUSIVITY"
EndFunction

Bool Function DriftIsOn() Global
    { Named so it cannot case-fold into its own config path. See the note on
      VoiceLeadSeconds for what that collision costs. }
    Return SkyrimNetApi.GetConfigBool(CFG(), "driftEnabled", True)
EndFunction

Float Function DriftDays() Global
    Return SkyrimNetApi.GetConfigFloat(CFG(), "driftMinDays", 7.0)
EndFunction

Int Function DriftEvents() Global
    Return SkyrimNetApi.GetConfigInt(CFG(), "driftMinEvents", 6)
EndFunction

Float Function DriftSpanDays() Global
    { Game days that must separate the first and last scoring event before a
      review is worth asking for. 1.0 means "something happened on a later day
      than the first thing", which is the minimum that can constitute a pattern
      at all. Named so it cannot case-fold into its own config path. }
    Return SkyrimNetApi.GetConfigFloat(CFG(), "driftMinSpanDays", 1.0)
EndFunction

Function AssessNextDrift()
    { Picks ONE follower who has earned a review and asks about ONE field. }
    If !_ready || !DriftIsOn()
        Return
    EndIf
    If _driftActor != None
        If SlotStale(_driftPendingAt)
            Diag(LOG_WARN(), "Drift slot held by " + _driftName + \
                " with no callback for " + PendingTimeoutSeconds() + \
                "s - releasing. Two causes look identical from here: the prompt failed to " + \
                    "render, or the LLM call timed out. SkyrimNet.log tells them apart - a " + \
                    "template error names the file, while Request timeout, Transferred a " + \
                    "partial file or a JSON parse error means the backend, not us.")
            _driftActor = None
        Else
            Return
        EndIf
    EndIf

    ; Most overdue wins, same starvation fix as the other two assessors.
    Float now = Utility.GetCurrentGameTime()
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    Actor pick = None
    Float bestWait = -1.0
    While i < n
        Actor a = _observers[i]
        If a != None && DriftCandidate(a, now)
            Float last = StorageUtil.GetFloatValue(a, "SNRom_LastDriftCheck", 0.0)
            If (now - last) > bestWait
                bestWait = now - last
                pick     = a
            EndIf
        EndIf
        i += 1
    EndWhile

    If pick == None
        Return
    EndIf
    AssessDrift(pick)
EndFunction

Bool Function DriftCandidate(Actor akActor, Float afNow)
    { Cheap local filters BEFORE spending an LLM call, and the two gates that
      make this a pattern rather than a reaction. }
    If StorageUtil.GetIntValue(akActor, "SNRom_DispositionAuthored", 0) != 1
        Return False                            ; nothing to drift FROM yet
    EndIf
    ; Alive, loaded and near the player already: akActor comes from Observers.

    ; ---- GATE 2: EVIDENCE -------------------------------------------------
    ; Checked before the clock, because it is the cheaper read and because it
    ; is the gate that actually carries the design. A follower who has been
    ; sitting in Breezehome for a month has had no new pattern of ANYTHING and
    ; must not be reviewed however long she has waited.
    If StorageUtil.GetIntValue(akActor, "SNRom_EventsSinceDrift", 0) < DriftEvents()
        Return False
    EndIf

    ; ---- GATE 2b: THE EVENTS MUST SPAN MORE THAN ONE DAY -------------------
    ; The count alone is satisfiable by a single intense evening, and that is
    ; the exact material a review cannot answer honestly: asked for a pattern
    ; and shown one occasion, the model manufactures one rather than declining.
    ; Requiring a span makes the impossible question un-askable instead of
    ; asking it and then policing the answer.
    Float firstDay = StorageUtil.GetFloatValue(akActor, "SNRom_DriftFirstDay", -1.0)
    Float lastDay  = StorageUtil.GetFloatValue(akActor, "SNRom_DriftLastDay", -1.0)
    If firstDay < 0.0 || (lastDay - firstDay) < DriftSpanDays()
        Return False
    EndIf

    ; ---- GATE 1: TIME -----------------------------------------------------
    ; First review is stamped rather than taken. Otherwise an NPC authored long
    ; ago arrives with LastDriftCheck at 0.0, reads as decades overdue, and is
    ; reviewed on the very first tick she becomes eligible - the same
    ; unbounded-first-window bug the spark tenure gate exists to fix.
    Float last = StorageUtil.GetFloatValue(akActor, "SNRom_LastDriftCheck", 0.0)
    If last <= 0.0
        StorageUtil.SetFloatValue(akActor, "SNRom_LastDriftCheck", afNow)
        Return False
    EndIf
    Return (afNow - last) >= DriftDays()
EndFunction

Function SetCharacterField(Actor akActor, Int aiField, Int aiValue)
    { DEV TOOL. Writes ONE character field directly, with no LLM involved.

      Dispatch with functionName SetCharacterField and THREE arguments - a hex
      FormID, a field number and a value.

        0 intimacy    - value is a RANK: 0 casual, 1 romantic, 2 guarded, 3 never
        1 ardor       - 0 reserved .. 4 intense
        2 exclusivity - 0 to 100

      WHY IT EXISTS: to REPAIR, not to author. A drift verdict that should not
      have been applied leaves a character field wrong, and until this existed
      the only ways back were a full re-author - which rerolls every field and
      permanently adds preferences - or waiting for a future review to walk it
      back. Both are worse than writing the one number that is wrong.

      Intimacy takes a rank rather than a minimum tier because the stored form
      is not ordered: NEVER is -1, which sorts below CASUAL. IntimacyRank and
      MinTierFromRank exist for exactly this, and the bypass is derived here so
      it cannot drift out of step with the tier. }
    If !_ready || akActor == None
        Return
    EndIf
    String who = akActor.GetDisplayName()
    If aiField == DRIFT_INTIMACY()
        Int rank = aiValue
        If rank < 0
            rank = 0
        ElseIf rank > 3
            rank = 3
        EndIf
        Int tier = SNRom_Decorators.MinTierFromRank(rank)
        String word = SNRom_Decorators.IntimacyWordFromTier(tier)
        StorageUtil.SetIntValue(akActor, "SNRom_PhysMinTier", tier)
        ApiTouch(akActor)
        StorageUtil.SetIntValue(akActor, "SNRom_PhysAttrBypass", \
            SNRom_Decorators.IntimacyToBypass(word))
        Diag(LOG_INFO(), "REPAIR: " + who + " INTIMACY set to " + word + \
            " (minTier " + tier + ")")
    ElseIf aiField == DRIFT_ARDOR()
        Int a = aiValue
        If a < 0
            a = 0
        ElseIf a > 4
            a = 4
        EndIf
        StorageUtil.SetIntValue(akActor, "SNRom_Ardor", a)
        Diag(LOG_INFO(), "REPAIR: " + who + " ARDOR set to " + \
            SNRom_Decorators.ArdorWord(a))
    Else
        Int e = aiValue
        If e < 0
            e = 0
        ElseIf e > 100
            e = 100
        EndIf
        StorageUtil.SetIntValue(akActor, "SNRom_Exclusivity", e)
        Diag(LOG_INFO(), "REPAIR: " + who + " EXCLUSIVITY set to " + e + " out of 100")
    EndIf
    SyncOurBlocks(akActor, "?", "after a repair")
EndFunction

Function ForceDriftReview(Actor akActor, Int aiField)
    { DEV TOOL. Reviews someone NOW, bypassing both gates.

      Dispatch with functionName ForceDriftReview and TWO arguments - a hex
      FormID and a field number. Papyrus default parameter values do not apply
      through the web API, so the count must match exactly or the call dies with
      an argument-count mismatch visible only in SkyrimNet.log.

        0 intimacy, 1 ardor, 2 exclusivity, anything else keeps the rotation.

      WHY THIS IS A DEV TOOL AND NOT A FEATURE. The two gates ARE the design -
      driftMinDays and driftMinEvents are what make a change a pattern rather
      than a reaction, and a build where they can be skipped in ordinary play is
      a build where personalities move on one good evening again. This exists so
      the drift path can be exercised without waiting a game week for the first
      honest review, and for nothing else.

      It still cannot invent a verdict. Everything downstream is untouched: the
      response must name a pattern spanning more than one occasion, the echo
      check still voids a mismatched name, and ApplyDrift still moves exactly
      one rung. A forced review of someone with a quiet history should come back
      NO, and that is the correct result rather than a failed test. }
    If !_ready || akActor == None
        Return
    EndIf
    If _driftActor != None
        Diag(LOG_WARN(), "Releasing the drift slot held by " + _driftName + \
            " to force a review of " + akActor.GetDisplayName())
        _driftActor = None
    EndIf
    If aiField >= 0 && aiField <= 2
        StorageUtil.SetIntValue(akActor, "SNRom_DriftField", aiField)
    EndIf
    ; Report the span being bypassed. Five forced reviews were run against a
    ; single evening's material and read as the feature failing, when the
    ; natural path would never have asked at all. A forced run must say what it
    ; is overriding so its result can be interpreted honestly.
    Float firstDay = StorageUtil.GetFloatValue(akActor, "SNRom_DriftFirstDay", -1.0)
    Float lastDay  = StorageUtil.GetFloatValue(akActor, "SNRom_DriftLastDay", -1.0)
    String span = "no scoring events recorded since the last review"
    If firstDay >= 0.0
        span = "their events span " + (lastDay - firstDay) + " game days (needs " + \
            DriftSpanDays() + ")"
    EndIf
    Diag(LOG_INFO(), "FORCED drift review for " + akActor.GetDisplayName() + \
        " - both gates bypassed, this is a dev tool. " + span + ". If that is under " + \
        "the requirement, the material is one occasion and NO is the only honest " + \
        "answer - a YES here is manufactured, not a bug in the verdict.")
    AssessDrift(akActor)
EndFunction

Bool Function DriftFieldHeld(Actor akActor, Int aiField)
    If aiField == DRIFT_ARDOR()
        Return BioPlayerHolds(akActor, BIO_EXPRESSION())
    ElseIf aiField == DRIFT_EXCLUSIVITY()
        Return BioPlayerHolds(akActor, BIO_ATTACHMENT())
    EndIf
    Return False
EndFunction

Function AssessDrift(Actor akActor)
    { Asks the one question, about the one field whose turn it is. }
    _driftActor = akActor
    _driftName  = akActor.GetDisplayName()
    _driftPendingAt = Utility.GetCurrentRealTime()

    ; Rotate rather than pick. Choosing the field "most likely to have moved"
    ; would need a judgment this code cannot make, and would quietly bias
    ; every review toward whichever axis the last award happened to touch.
    _driftField = StorageUtil.GetIntValue(akActor, "SNRom_DriftField", 0)
    StorageUtil.SetIntValue(akActor, "SNRom_DriftField", (_driftField + 1) % 3)
    ; A field the PLAYER answered with a bio block is theirs: drift does not
    ; review it. THE TURN IS SKIPPED, NOT HANDED ON. The first version moved on
    ; to the next field, so anyone whose Expression and Attachment the player
    ; had set was reviewed on INTIMACY every time - three times its rate - and
    ; Fridrika walked ROMANTIC -> CASUAL on the next one (2026-10-06). Now the
    ; turn is spent as if reviewed, with no call, and each field keeps its pace.
    ; Our own blocks do not hold a field - SyncOurBlocks moves them with it.
    If DriftFieldHeld(akActor, _driftField)
        Diag(LOG_INFO(), "Drift review for " + _driftName + " on " + DriftFieldName(_driftField) + \
            " skipped - the player's own bio block answers it. Next turn: " + \
            DriftFieldName((_driftField + 1) % 3) + ".")
        StorageUtil.SetFloatValue(akActor, "SNRom_LastDriftCheck", Utility.GetCurrentGameTime())
        StorageUtil.SetIntValue(akActor, "SNRom_EventsSinceDrift", 0)
        StorageUtil.UnsetFloatValue(akActor, "SNRom_DriftFirstDay")
        StorageUtil.UnsetFloatValue(akActor, "SNRom_DriftLastDay")
        _driftActor = None
        Return
    EndIf

    Int minTier = StorageUtil.GetIntValue(akActor, "SNRom_PhysMinTier", 4)
    String current = ""
    If _driftField == DRIFT_INTIMACY()
        current = SNRom_Decorators.IntimacyWordFromTier(minTier)
    ElseIf _driftField == DRIFT_ARDOR()
        current = SNRom_Decorators.ArdorWord(StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2))
    Else
        current = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50) + " out of 100"
    EndIf

    ; Her own stated WHY travels with the question. The bar for changing
    ; someone has to be HER bar - the same month should move a woman who keeps
    ; everyone at arm's length far less than one who falls hard and often. This
    ; is the anti-uniformity guard, and without it every character drifts at
    ; the same speed, which is just the old problem wearing a slower coat.
    String ctx = "{\"npc_name\":\"" + Escape(_driftName) + "\"" + \
        ",\"npc_formid\":" + akActor.GetFormID() + \
        ",\"drift_field\":\"" + DriftFieldName(_driftField) + "\"" + \
        ",\"drift_current\":\"" + Escape(current) + "\"" + \
        ",\"drift_days\":" + DriftDays() + \
        ",\"npc_why\":\"" + Escape(StoreGetText(akActor, "Why")) + "\"" + MarasContext(akActor) + LanguageContext() + "}"

    Int rc = SkyrimNetApi.SendCustomPromptToLLM("snrom_disposition_drift", VariantName(), ctx, \
        Self, "SNRom_Bridge", "OnDriftAssessed")
    Diag(LOG_INFO(), "Drift review sent for " + _driftName + " on " + \
        DriftFieldName(_driftField) + " (currently " + current + ", rc=" + rc + ")")
    If rc != 1
        _driftActor = None
    EndIf
EndFunction

Event OnDriftAssessed(String asResponse, Int aiSuccess)
    Actor who    = _driftActor
    String asked = _driftName
    Int field    = _driftField
    _driftActor  = None

    If who == None || aiSuccess != 1
        Return                                  ; silence; she will be asked again
    EndIf

    ; Stamp the review as TAKEN regardless of the answer, and only here. A
    ; review that ran and said "no change" has still spent its evidence - not
    ; resetting would leave her permanently eligible, asking every tick forever
    ; and burning a call each time.
    ; The period under review began at the previous review; read before it is
    ; overwritten, for the date check below.
    Float now = Utility.GetCurrentGameTime()
    Float since = StorageUtil.GetFloatValue(who, "SNRom_LastDriftCheck", 0.0)
    StorageUtil.SetFloatValue(who, "SNRom_LastDriftCheck", now)
    StorageUtil.SetIntValue(who, "SNRom_EventsSinceDrift", 0)
    ; The span window restarts with the count. Leaving FirstDay behind would let
    ; a single later event pair with a month-old one and satisfy the span
    ; forever after, which is the opposite of asking "has this kept happening".
    StorageUtil.UnsetFloatValue(who, "SNRom_DriftFirstDay")
    StorageUtil.UnsetFloatValue(who, "SNRom_DriftLastDay")

    String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
    If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
        Diag(LOG_ERROR(), "Drift echo mismatch: asked about '" + asked + \
            "', answered as '" + echoed + "'. Discarded.")
        Return
    EndIf

    String verdict = SNRom_Decorators.Upper(SNRom_Decorators.FieldValue(asResponse, "CHANGED:"))
    String pattern = SNRom_Decorators.FieldValue(asResponse, "PATTERN:")
    String toward  = SNRom_Decorators.Upper(SNRom_Decorators.FieldValue(asResponse, "DIRECTION:"))

    If verdict != "YES"
        Diag(LOG_INFO(), "No drift for " + asked + " on " + DriftFieldName(field) + \
            " (answered '" + verdict + "') - unchanged is the expected answer")
        Return
    EndIf
    ; Same belt-and-braces as the spark assessor: an affirmative with nothing
    ; behind it is the answer NOT to act on. PATTERN is also the last field, so
    ; its absence catches a truncated response at the same time.
    If pattern == "" || SNRom_Decorators.Upper(pattern) == "NONE"
        Diag(LOG_WARN(), "Drift claimed for " + asked + " with no pattern named - discarded")
        Return
    EndIf
    ; TWO OR MORE CITED OCCASIONS, counted rather than requested. A pattern is
    ; made of occasions; a model answering from whatever is most vivid nearby
    ; can restate one moment convincingly and cannot produce two dated ones.
    ; This is the check that makes "not an event, a PATTERN" enforceable.
    ; ONLY OCCASIONS INSIDE THE PERIOD UNDER REVIEW COUNT. Fridrika's verdict
    ; (2026-10-06) had one day of material - 110 of its stamps were the same
    ; date - and passed the two-day rule by re-dating a real line to 4E 201,
    ; before the game began, and inventing a second dated 4E 203, in the
    ; future. A date before the previous review (with a day's slack) or after
    ; now is not evidence. With no previous review, the last 30 days.
    Float from = since - 1.0
    If since <= 0.0
        from = now - 30.0
    EndIf
    String occasions = SNRom_Decorators.FieldValue(asResponse, "OCCASIONS:")
    Int claimed = SNRom_Decorators.CountOccasions(occasions)
    Int cited = SNRom_Decorators.CountOccasionsBetween(occasions, from, now + 0.5)
    If cited < claimed
        Diag(LOG_WARN(), "Drift for " + asked + ": " + (claimed - cited) + " of " + claimed + \
            " cited day(s) fall outside the period under review (game days " + (from as Int) + " to " + \
            (now as Int) + ") - re-dated or invented, and not counted.")
    EndIf
    If cited < 2
        Diag(LOG_WARN(), "Drift for " + asked + " discarded - a pattern needs moments on at " + \
            "least two DIFFERENT DAYS and only " + cited + " distinct dated occasion(s) were " + \
            "cited. Undated citations, and several from one evening, do not count. " + \
            "Claimed pattern was: " + pattern)
        Return
    EndIf

    ; The prompt has excluded watched events since it was written, was tightened
    ; twice, and the model cited them both times anyway. See PatternIsWatching.
    If SNRom_Decorators.PatternIsWatching(pattern)
        Diag(LOG_WARN(), "Drift for " + asked + " discarded - the pattern rests on what " + \
            "they WATCHED, which is an account of being present rather than evidence " + \
            "about the two of them. Pattern was: " + pattern)
        Return
    EndIf
    If toward != "OPEN" && toward != "CLOSED"
        Diag(LOG_WARN(), "Drift for " + asked + " gave no usable direction ('" + \
            toward + "') - discarded")
        Return
    EndIf

    ApplyDrift(who, field, (toward == "OPEN"), pattern)
EndEvent

String Function DriftStepsKey(Int aiField) Global
    If aiField == DRIFT_INTIMACY()
        Return "SNRom_DriftStepsIntimacy"
    ElseIf aiField == DRIFT_ARDOR()
        Return "SNRom_DriftStepsArdor"
    EndIf
    Return "SNRom_DriftStepsExclusivity"
EndFunction

Function DevDriftStep(Int aiFormId, Int aiField, Int aiOpen)
    { DEV TOOL, for the web API (three Int arguments: the reference's FormID
      as a signed decimal, the field - 0 intimacy, 1 ardor, 2 exclusivity, as
      DRIFT_* - and 1 to open or 0 to close). One drift step with no model
      call, recorded like a real one, for testing KeepDrift. }
    Actor a = Game.GetFormEx(aiFormId) as Actor
    If a == None || !IsEnrolled(a)
        Diag(LOG_WARN(), "DevDriftStep: no enrolled actor for " + aiFormId)
        Return
    EndIf
    ApplyDrift(a, aiField, aiOpen == 1, "dev step")
EndFunction

Function KeepDrift(Actor akActor)
    { RE-AUTHORING KEEPS DRIFT (2.2, WP-D). A re-author writes intimacy, ardor
      and exclusivity fresh from the record, and threw away every step drift
      had earned: Sybille, 2026-08-27, moved by a season of play and put back
      by one hotkey. The plan's shape, from Kinship: the accumulated value is
      the record, and the model only proposes. So what a re-author writes is
      a new BASELINE, and the steps drift earned since enrollment
      (SNRom_DriftSteps*, signed, OPEN positive) are applied on top, by the
      same step sizes ApplyDrift uses, within the same ranges.

      After the authored write and BEFORE EnforceBlockAnswers: a block the
      player applied still has the last word on its field. A first authoring
      has no steps, so this changes nothing there. Standing is points, not a
      trait, and is not touched (plan, WP-N). }
    Int si = StorageUtil.GetIntValue(akActor, "SNRom_DriftStepsIntimacy", 0)
    Int sa = StorageUtil.GetIntValue(akActor, "SNRom_DriftStepsArdor", 0)
    Int se = StorageUtil.GetIntValue(akActor, "SNRom_DriftStepsExclusivity", 0)
    If si == 0 && sa == 0 && se == 0
        Return
    EndIf
    String note = ""
    If si != 0
        Int tierBefore = StorageUtil.GetIntValue(akActor, "SNRom_PhysMinTier", 4)
        Int rank = SNRom_Decorators.IntimacyRank(tierBefore) - si
        If rank < 0
            rank = 0
        ElseIf rank > 3
            rank = 3
        EndIf
        Int newTier = SNRom_Decorators.MinTierFromRank(rank)
        String word = SNRom_Decorators.IntimacyWordFromTier(newTier)
        StorageUtil.SetIntValue(akActor, "SNRom_PhysMinTier", newTier)
        StorageUtil.SetIntValue(akActor, "SNRom_PhysAttrBypass", SNRom_Decorators.IntimacyToBypass(word))
        note += " intimacy " + SNRom_Decorators.IntimacyWordFromTier(tierBefore) + "->" + word + " (" + si + ")"
    EndIf
    If sa != 0
        Int ardor = StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2)
        Int ardorAfter = ardor + sa
        If ardorAfter < 0
            ardorAfter = 0
        ElseIf ardorAfter > 4
            ardorAfter = 4
        EndIf
        StorageUtil.SetIntValue(akActor, "SNRom_Ardor", ardorAfter)
        note += " ardor " + ardor + "->" + ardorAfter + " (" + sa + ")"
    EndIf
    If se != 0
        ; OPEN is a LOWER exclusivity (see ApplyDrift).
        Int excl = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50)
        Int exclAfter = excl - (20 * se)
        If exclAfter < 0
            exclAfter = 0
        ElseIf exclAfter > 100
            exclAfter = 100
        EndIf
        StorageUtil.SetIntValue(akActor, "SNRom_Exclusivity", exclAfter)
        note += " exclusivity " + excl + "->" + exclAfter + " (" + se + ")"
    EndIf
    ApiTouch(akActor)
    Diag(LOG_INFO(), "Re-authoring kept " + akActor.GetDisplayName() + "'s drift, steps since enrollment:" + note)
EndFunction

Function ApplyDrift(Actor akActor, Int aiField, Bool abOpen, String asPattern)
    { Moves ONE field by exactly ONE step, and writes what earned it.

      The step sizes are ours, not the model's - it is asked only which way,
      never how far. That is the same separation the conversational weights
      use, and for the same reason: a model asked for a magnitude will
      eventually give a large one. }
    String who = akActor.GetDisplayName()
    String before = ""
    String after  = ""

    If aiField == DRIFT_INTIMACY()
        Int rank = SNRom_Decorators.IntimacyRank(StorageUtil.GetIntValue(akActor, "SNRom_PhysMinTier", 4))
        before = SNRom_Decorators.IntimacyWordFromTier(SNRom_Decorators.MinTierFromRank(rank))
        If abOpen
            rank -= 1
        Else
            rank += 1
        EndIf
        If rank < 0
            rank = 0
        ElseIf rank > 3
            rank = 3
        EndIf
        Int newTier = SNRom_Decorators.MinTierFromRank(rank)
        after = SNRom_Decorators.IntimacyWordFromTier(newTier)
        StorageUtil.SetIntValue(akActor, "SNRom_PhysMinTier", newTier)
        ApiTouch(akActor)
        ; The bypass is derived from intimacy, never stored independently, so it
        ; MUST be rewritten here. Forgetting it would leave a woman who has
        ; drifted to CASUAL still gated behind Lover - the drift would show in
        ; the logs and change nothing in play, which is the worst kind of bug.
        StorageUtil.SetIntValue(akActor, "SNRom_PhysAttrBypass", \
            SNRom_Decorators.IntimacyToBypass(after))

    ElseIf aiField == DRIFT_ARDOR()
        Int ardor = StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2)
        before = SNRom_Decorators.ArdorWord(ardor)
        If abOpen
            ardor += 1
        Else
            ardor -= 1
        EndIf
        If ardor < 0
            ardor = 0
        ElseIf ardor > 4
            ardor = 4
        EndIf
        after = SNRom_Decorators.ArdorWord(ardor)
        StorageUtil.SetIntValue(akActor, "SNRom_Ardor", ardor)

    Else
        Int excl = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50)
        before = excl + " out of 100"
        ; 20 points, so the full span is five reviews end to end. At
        ; driftMinDays of 7 that is a season of sustained behavior to go from
        ; wholly open to wholly singular, which is about right for a thing
        ; people rarely do quickly.
        ;
        ; THIS AXIS RUNS BACKWARDS FROM THE OTHER TWO, and getting it wrong is
        ; silent. For intimacy and ardor, OPEN means a HIGHER value - closer to
        ; CASUAL, more demonstrative. For exclusivity, OPEN means open to
        ; SHARING, which is a LOWER number: 0 is untroubled by others and 100
        ; cannot share. The prompt says so in as many words; this code did not,
        ; and the very first live review moved Jordis from 60 to 80 on a verdict
        ; that meant 40. Caught only because the forced-review tool made it
        ; possible to see one fire at all instead of waiting a game week.
        If abOpen
            excl -= 20
        Else
            excl += 20
        EndIf
        If excl < 0
            excl = 0
        ElseIf excl > 100
            excl = 100
        EndIf
        after = excl + " out of 100"
        StorageUtil.SetIntValue(akActor, "SNRom_Exclusivity", excl)
    EndIf

    If before == after
        Diag(LOG_INFO(), "Drift for " + who + " on " + DriftFieldName(aiField) + \
            " was already at the end of its range (" + before + ") - nothing to move")
        Return
    EndIf

    Diag(LOG_INFO(), "DRIFT: " + who + " " + DriftFieldName(aiField) + " " + \
        before + " -> " + after + " - " + asPattern)
    ; THE STEP IS THE RECORD (2.2, WP-D): kept so a re-author does not throw it
    ; away. Only a step that actually moved the value counts.
    Int steps = StorageUtil.GetIntValue(akActor, DriftStepsKey(aiField), 0)
    If abOpen
        steps += 1
    Else
        steps -= 1
    EndIf
    StorageUtil.SetIntValue(akActor, DriftStepsKey(aiField), steps)
    ; Our block for this field (if it is ours alone) follows the character, or
    ; the bio and the bond prompt would contradict each other.
    SyncOurBlocks(akActor, "?", "after drift")
    ; Written into the world, because this is a person changing and the people
    ; around her should be able to refer to it. Not a persistent event for the
    ; other two - only a change she has actually lived is worth remembering.
    ; A developer's step (DevDriftStep) is not a life lived: no memory of it.
    If asPattern == "dev step"
        Return
    EndIf
    SkyrimNetApi.RegisterPersistentEvent(who + " has been changing, in a way " + \
        Game.GetPlayer().GetDisplayName() + " has had a hand in. " + asPattern, \
        akActor, Game.GetPlayer())
EndFunction

Function PumpAuthoringQueue()
    { Starts the next queued authoring, if any and if nothing is in flight
      or still being applied. The handler that is applying calls for an
      update when it finishes, so the queue is not stranded here. }
    If _pendingActor != None || AuthorApplying()
        Return
    EndIf
    Int n = StorageUtil.FormListCount(None, "SNRom_AuthorQueue")
    If n <= 0
        Return
    EndIf
    Form f = StorageUtil.FormListGet(None, "SNRom_AuthorQueue", 0)
    StorageUtil.FormListRemoveAt(None, "SNRom_AuthorQueue", 0)
    Actor next = f as Actor
    If next != None
        Diag(LOG_INFO(), "Dequeued " + next.GetDisplayName() + " for authoring (" + (n - 1) + " left)")
        AuthorDisposition(next)
    Else
        RegisterForSingleUpdate(2.0)   ; bad entry - skip it and keep draining
    EndIf
EndFunction

Event OnDispositionAuthored(String asResponse, Int aiSuccess)
    { SkyrimNet's callback for AuthorDisposition, named in its dispatch. A
      thin wrapper since WP2, like OnSeedAssessed: DispositionAuthored has six
      early exits, and an open dashboard wants the row - traits as well as the
      prose ApplyProse pushes - after whichever one runs. A re-author or
      preference repair started from the dashboard ends here. }
    ; Shut before anything else, so nothing can start the next authoring
    ; until this one's picks are on (see _authorApplying).
    _authorApplying = True
    _authorApplyingAt = Utility.GetCurrentRealTime()
    Actor who = _pendingActor
    _limitPicks = "?"
    _otherPicks = "?"
    DispositionAuthored(asResponse, aiSuccess)
    ; After every exit DispositionAuthored has: a success set _limitPicks from
    ; the response, a failure left it "?" (lifted limits go back on).
    SyncAfterAuthoring(who, _limitPicks)
    ApplyOtherBlocks(who, _otherPicks)
    _otherCount = 0
    _authorApplying = False
    RegisterForSingleUpdate(2.0)   ; the queue's next, now the slot is free
    If _dashText || _dashNatives >= 14
        PushBond(who, 0)
    EndIf
EndEvent

String _limitPicks = "?"   ; the authoring response's LIMIT_BLOCKS, as keys; "?" = none given

Function DispositionAuthored(String asResponse, Int aiSuccess)
    Actor who = _pendingActor
    String asked = _pendingName
    _pendingActor = None

    ; Drain the queue from OnUpdate rather than at each return below. This
    ; event has six early exits and pumping at every one of them is exactly
    ; the kind of thing that gets missed when a seventh is added later.
    RegisterForSingleUpdate(2.0)

    ; Raw response is logged BEFORE any parsing, always. Without it, "this
    ; follower has the wrong personality" is unattributable - you cannot tell
    ; a bad model from a bad parser.
    LogDisposition(asked, aiSuccess, asResponse, "")

    If who == None
        Return
    EndIf
    If aiSuccess != 1
        Diag(LOG_WARN(), "Disposition LLM call failed for " + asked + " - archetype fallback")
        ApplyArchetype(who)
        Return
    EndIf

    ; --- actor-confusion guard -------------------------------------------
    ; Models routinely answer as a nearby NPC instead of the one asked about.
    ; A wrong personality would persist forever, so a mismatched echo voids
    ; the entire response.
    String echoed = SNRom_Decorators.NameCore(SNRom_Decorators.FieldValue(asResponse, "NAME:"))
    If echoed != "" && echoed != SNRom_Decorators.NameCore(asked)
        Diag(LOG_ERROR(), "Disposition echo mismatch: asked for '" + asked + "', model answered as '" + echoed + "'. Discarded.")
        LogDisposition(asked, aiSuccess, asResponse, "echo-mismatch:" + echoed)
        ApplyArchetype(who)
        Return
    EndIf

    ; --- truncation guard, in two halves ----------------------------------
    ; The answer format now puts the small character fields and WHY BEFORE the
    ; lists, precisely so a runaway list cannot destroy the judgment that
    ; preceded it. Jordis blew the 750-char callback cap twice by transcribing
    ; the catalogue, and under the old ordering that cost her ORIENTATION,
    ; INTIMACY and everything else too.
    ;
    ; EXCLUSIVITY is the last character field, so its absence means the
    ; response died before even the cheap part finished - genuinely unusable.
    If SNRom_Decorators.FieldValue(asResponse, "EXCLUSIVITY:") == ""
        Diag(LOG_ERROR(), "Truncated response for " + asked + \
            " (no EXCLUSIVITY: - died before the character block finished). Discarded.")
        LogDisposition(asked, aiSuccess, asResponse, "truncated-early")
        ApplyArchetype(who)
        Return
    EndIf

    ; THE CHARACTER IS THE WHOLE ANSWER FROM 2.0. The response may still carry
    ; LIKES and DISLIKES lines until the prompt stops asking for them; they are
    ; not read. Romantasy's preferences do not carry into Relationships (the
    ; author, 2026-09-30), and phase 5 brings preferences back on our own
    ; vocabulary. Which retires 1.x's preference guards with them: the
    ; list-truncation fallback, other authors' preferences, the player-managed
    ; flag and Romantasy's refusals were all about writing into Romantasy.
    ;
    ; What the response must carry is the character block, which the
    ; truncation guard above has already checked reached EXCLUSIVITY. The
    ; lists were always last, precisely so a runaway list could not destroy
    ; the judgment that preceded it.
    ApplyCharacter(who, asResponse)
    StorageUtil.SetIntValue(who, "SNRom_DispositionAuthored", 1)

    ; Same rule the character fields already follow in ApplyCharacter: an ABSENT
    ; field is not an answer of "blank", it means the response did not carry one.
    ; Writing "" here erases a good earlier line, and WHY is the ONLY field
    ; BuildCircle can read - so losing it silently takes circle differentiation
    ; down with it for every NPC authored afterwards, which is exactly the
    ; symptom that read as "it reverted with the save" for two sessions.
    ApplyProse(who, asResponse, asked)

    Diag(LOG_INFO(), "Disposition authored for " + asked)
    LogDisposition(asked, aiSuccess, asResponse, "applied")
EndFunction

Function ApplyProse(Actor akActor, String asResponse, String asName)
    { The three free-text fields: WHY, LIMIT and ADDRESS.

      Extracted from OnDispositionAuthored so the character-only path can write
      them without also touching preferences. Shared rather than duplicated: WHY
      is the one field BuildCircle used to read, and a second copy of this logic
      drifting out of step would take circle differentiation down silently.

      ABSENT IS NOT BLANK, for all three. Writing "" erases a good earlier line.
      A truncated response carries no fields at all, and treating that as an
      answer of "nothing" is how a working disposition gets wiped by a failed
      re-author. }
    String whyLine = SNRom_Decorators.FieldValue(asResponse, "WHY:")
    If whyLine != ""
        StoreSetText(akActor, "Why", whyLine)
    Else
        Diag(LOG_WARN(), "No WHY in response for " + asName + " - previous line kept")
    EndIf
    ; LIMIT - what she will not do. Same absent-is-not-blank rule.
    ;
    ; The mod modelled desire on five axes and refusal on none, so every
    ; judgment call had a thumb on the scale toward yes: an LLM with no stated
    ; boundary and a persistent player will comply, whoever the character is.
    ; The author confirmed it by test - every female NPC could be talked into
    ; anything regardless of her authored personality.
    ;
    ; FREE TEXT, not an enum, and this is the one place that rule really earns
    ; itself: a fixed set of refusals would give every NPC the same three
    ; boundaries and produce exactly the uniform friction this project keeps
    ; designing away from. What someone will not do is as particular as what
    ; they want.
    String limitLine = SNRom_Decorators.FieldValue(asResponse, "LIMIT:")
    If limitLine != ""
        StoreSetText(akActor, "Limit", limitLine)
    Else
        Diag(LOG_WARN(), "No LIMIT in response for " + asName + " - previous line kept")
    EndIf

    ; ADDRESS - what they call the player.
    ;
    ; PINNED, NOT REMEMBERED. This has been unreliable in SkyrimNet since before
    ; this mod existed, and the reason is structural: a form of address lives
    ; only in dialogue history and retrieved memories, and BOTH are windowed.
    ; The recent-events buffer rolls over; get_relevant_memories returns four
    ; items by relevance. A name established three days ago simply falls out of
    ; context and the NPC reverts to whatever the base bio implies.
    ;
    ; A stored field rendered unconditionally into character_bio cannot be
    ; forgotten because it is never retrieved - it is always present.
    ;
    ; Free text rather than a single name, deliberately. Real address is
    ; contextual: a wife says "Honey" at home and "my husband" to a stranger;
    ; a housecarl switches between a name and a title depending on who is
    ; listening. "Haruk, or Thane in public" carries that; a bare string cannot.
    ; NOT WARNED ON WHEN ABSENT, unlike WHY and LIMIT above. The authoring
    ; prompt does not ask for ADDRESS and should not: a form of address is
    ; established in play, by someone actually saying it, and authoring runs
    ; the moment an NPC enrolls - inventing a pet name for a person they have
    ; barely met is exactly the "forcing a guess" failure the orientation BASIS
    ; field exists to prevent.
    ;
    ; snrom_talk_assess owns this field, and its reader (SEE the ADDRESS
    ; re-establish block in the talk path) treats absence as "unchanged" with
    ; no warning at all. This path only takes one if a model volunteers it.
    ;
    ; It DID warn until 1.0.2, on a field its own prompt never requested: 65 of
    ; 72 authorings logged it, against 0 for WHY and 0 for LIMIT. A warning that
    ; fires on 90% of healthy runs trains you to ignore the log.
    ;
    ; THE SAME GUARD AS THE TALK PATH (2.4, TakeAddress): a volunteered name is
    ; kept only if it was said, anywhere in what the live feed still holds
    ; between them. Authoring reads their memories and diary too.
    String addressLine = AddressClean(SNRom_Decorators.FieldValue(asResponse, "ADDRESS:"))
    If addressLine != "" && SNRom_Decorators.Upper(addressLine) != "NONE"
        String addrRefused = AddressRefusal(akActor, addressLine, 0.0)
        If addrRefused == ""
            StoreSetText(akActor, "Address", addressLine)
        Else
            Diag(LOG_WARN(), "Authoring offered '" + addressLine + "' as what " + asName + " calls you - not taken: " + addrRefused + ".")
        EndIf
    EndIf
    ; THE DASHBOARD HOLDS THIS TEXT once a full refresh has answered this
    ; session, so the change goes to it now, not at the next load. A Bool when
    ; nobody has opened it. See PushBondText.
    If _dashText || _dashNatives >= 14
        PushBondText(akActor)
    EndIf
EndFunction

Function ApplyCharacter(Actor akActor, String asResponse)
    { Writes the six keys that gate romance and intimacy. Until 2026-07-28 all
      six were read-with-a-default and written by NOTHING, so every NPC in the
      game shared one hardcoded personality and both gates were decorative.

      Written ONLY here, on a successful authored response that has already
      passed the name echo-check - so a response answering as the wrong NPC
      cannot rewrite someone's sexuality.

      Orientation and intimacy are deliberately independent. Sapphire is the
      case that proves it: someone who shuns commitment may never cross into
      Lover, and should still be able to want someone she is attracted to.
      That is CASUAL intimacy with a high bar for love - two separate fields,
      because collapsing them into one romance axis loses her entirely. }
    ; Checked, because FieldValue is a substring Find and these two keys share
    ; a prefix: "SEXUAL_ORIENTATION:" does NOT occur inside
    ; "SEXUAL_ORIENTATION_BASIS:" (the character after SEXUAL_ORIENTATION is an
    ; underscore, not a colon), so the two lookups cannot collide in either
    ; order. The same held for the old ORIENTATION/ORIENTATION_BASIS pair and
    ; has to be re-checked on every rename, not assumed. If a key is ever added
    ; that DOES nest - "INTIMACY:" inside "INTIMACY_NOTE:" would - FieldValue
    ; needs to anchor on line starts instead.
    ;
    ; Note the old label is a SUFFIX of the new one: a stale lookup for
    ; "ORIENTATION:" would now match inside "SEXUAL_ORIENTATION:" and appear to
    ; work. Both lookups moved together here; if a third ever appears, it must
    ; use the full new key.
    String basisWord  = SNRom_Decorators.FieldValue(asResponse, "SEXUAL_ORIENTATION_BASIS:")
    String orientWord = SNRom_Decorators.FieldValue(asResponse, "SEXUAL_ORIENTATION:")
    String intimWord  = SNRom_Decorators.FieldValue(asResponse, "INTIMACY:")

    Int basis   = SNRom_Decorators.OrientationBasisToInt(basisWord)
    Int orient  = SNRom_Decorators.OrientationToInt(orientWord)
    Int minTier = SNRom_Decorators.IntimacyToMinTier(intimWord)
    Int bypass  = SNRom_Decorators.IntimacyToBypass(intimWord)
    Int ardor   = SNRom_Decorators.ArdorToInt(SNRom_Decorators.FieldValue(asResponse, "ARDOR:"))
    Int excl    = SNRom_Decorators.ExclusivityToInt(SNRom_Decorators.FieldValue(asResponse, "EXCLUSIVITY:"))

    ; NOTHING ESTABLISHES IT, SO THEIR NATURE ANSWERS (2.8). The prompt gives
    ; the model the same draw to write when the basis is UNKNOWN, so the WHY and
    ; the blocks agree with it; this holds when it wrote something else. A
    ; basis that is missing leaves the answer as given.
    String exclWord  = SNRom_Decorators.FieldValue(asResponse, "EXCLUSIVITY:")
    String exclBasis = SNRom_Decorators.Upper(SNRom_Decorators.Trim(SNRom_Decorators.FieldValue(asResponse, "EXCLUSIVITY_BASIS:")))
    If exclWord != "" && exclBasis == "UNKNOWN" && _dashNatives >= 50
        excl = NaturalPlace(akActor) * 25
    EndIf

    ; ONLY write a field the response actually contained. An ABSENT field is
    ; not an answer of "default" - it means the response was truncated or
    ; malformed, and writing the mapper's fallback silently destroys a good
    ; earlier read.
    ;
    ; This is not hypothetical. Jordis returned 34 likes, blew past the 750
    ; character callback cap, and was cut off before ORIENTATION/INTIMACY ever
    ; appeared. Every field arrived as "", every mapper returned its safe
    ; default, and her authored GUARDED/exclusivity-75 was overwritten with
    ; minTier4/50 by a response that never mentioned either.
    ; A RECORDED MARRIAGE OUTRANKS AN AUTHORED ORIENTATION, AT WRITE TIME.
    ;
    ; RomanceOk has enforced this on READ since the first time Elisif came back
    ; ORIENTATION: WOMEN / BASIS: STATED while married to a male player. This
    ; adds the same rule where the bad value ENTERS, because on 2026-08-07 the
    ; model produced that answer three more times while being told, in the same
    ; prompt, that she is married to Haruk who is Male, that the answer must
    ; include him, and that ORIENTATION is not the character's own gender. All
    ; three instructions rendered; all three were ignored. Persuasion is spent.
    ;
    ; ORIENTATION ONLY. The author's call, and it is the right line: some wives
    ; genuinely are guarded about intimacy, reserved in ardor, or fiercely
    ; exclusive, and a marriage says nothing about any of that. Clamping those
    ; would flatten exactly the per-character variation this mod exists to
    ; create. The marriage establishes precisely one fact - that this person
    ; married the player - so it may overrule precisely one field.
    ;
    ; REFUSE, DO NOT SUBSTITUTE. Storing MEN would deny any same-sex attraction
    ; she may also have; storing ANY would assert one. Neither is established by
    ; a marriage. Dropping the field leaves whatever was already known (unset
    ; reads as ANY/unknown, which RomanceOk treats permissively), so we never
    ; write a fact the game did not give us.
    Bool orientStored = False
    If orientWord != ""
        If IsMarriedToPlayer(akActor) && OrientationExcludesPlayer(orient)
            Diag(LOG_WARN(), "Rejected authored orientation '" + orientWord + "' (basis '" + basisWord + \
                "') for " + akActor.GetDisplayName() + " - she is married to the player, which the game " + \
                "records, so an orientation excluding them cannot be true. Field left as it was; " + \
                "every other authored field kept.")
        Else
            StorageUtil.SetIntValue(akActor, "SNRom_Orientation", orient)
            ApiTouch(akActor)
            StorageUtil.SetIntValue(akActor, "SNRom_OrientationKnown", basis)
            ApiTouch(akActor)
            orientStored = True
        EndIf
    EndIf
    If intimWord != ""
        StorageUtil.SetIntValue(akActor, "SNRom_PhysMinTier", minTier)
        ApiTouch(akActor)
        StorageUtil.SetIntValue(akActor, "SNRom_PhysAttrBypass", bypass)
        ApiTouch(akActor)
    EndIf
    If SNRom_Decorators.FieldValue(asResponse, "ARDOR:") != ""
        StorageUtil.SetIntValue(akActor, "SNRom_Ardor", ardor)
    EndIf
    If SNRom_Decorators.FieldValue(asResponse, "EXCLUSIVITY:") != ""
        StorageUtil.SetIntValue(akActor, "SNRom_Exclusivity", excl)
    EndIf

    ; Log the WORDS beside the numbers. "orientation=2" is unreadable six
    ; months from now, and an unparsed word silently becoming a default is
    ; exactly the failure this whole session kept running into.
    ; Orientation reports what was STORED, not what was authored. Before this,
    ; a rejected value still printed as "orientation='women'->2" and the line
    ; read as though it had been written - the exact "unparsed word silently
    ; becoming a default" confusion this log exists to prevent, just inverted.
    String orientPart = "orientation='" + orientWord + "'->" + orient + \
        " basis='" + basisWord + "'->" + basis
    If orientWord != "" && !orientStored
        orientPart = "orientation=REJECTED(authored '" + orientWord + "', married to player) - unchanged"
    EndIf
    Diag(LOG_INFO(), "Character for " + akActor.GetDisplayName() + \
        ": " + orientPart + \
        " intimacy='" + intimWord + "'->minTier" + minTier + "/bypass" + bypass + \
        " ardor=" + ardor + " exclusivity='" + exclWord + "'->" + excl + " basis='" + exclBasis + \
        "', by nature " + (NaturalPlace(akActor) * 25))
    ; What drift earned goes back on top of a re-author's baseline (WP-D), and
    ; only then do the player's blocks have their say.
    KeepDrift(akActor)
    ; Applied blocks overrule the model on the three fields they answer - after
    ; the authored write, so the log above keeps what the model said and the
    ; override lines below say what was corrected.
    EnforceBlockAnswers(akActor)
    ; The Limits blocks this authoring picked, applied by OnDispositionAuthored
    ; once every exit has run (2.1, WP-B).
    _limitPicks = ParseLimitPicks(asResponse)
    _otherPicks = ParseOtherPicks(asResponse)
    ; READS BACK WHAT WAS STORED rather than reporting the parsed values above.
    ; A field the response omitted is deliberately not written - see the note on
    ; absent fields - and an orientation can be REJECTED outright for a married
    ; actor, so announcing the parse would tell the player something was changed
    ; when it was not. This is a repair tool; the number it reports has to be the
    ; number that is now on file.
    AnnounceAuthored(akActor, akActor.GetDisplayName() + " re-authored: exclusivity " + \
        StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50) + ", ardor " + \
        StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2) + ", " + \
        SNRom_Decorators.IntimacyWordFromTier(StorageUtil.GetIntValue(akActor, "SNRom_PhysMinTier", 4)) + ".")
EndFunction

Function EnforceBlockAnswers(Actor akActor)
    { THE PLAYER'S BLOCKS WIN, ENFORCED RATHER THAN ASKED FOR.

      A Drawn To, Expression or Attachment block the player applied is a
      direct answer, and the authoring prompt has always said so. Vivienne
      Onis, 2026-09-28: Drawn To: Both applied, re-authored ATTRACTED_TO_MEN
      anyway. Once persuasion is spent, the fact is written where the value
      enters - here after authoring, and on every load (BioBlocksOnLoad),
      because blocks are applied whenever the player likes: 22 of 78 people
      with an Expression block once disagreed with their ardor.

      Decided natively since 2.1 (SNRom_Native.BioPlan): a block of ours,
      alone in its category, is our earlier guess and not the player's answer,
      and is skipped; two different answers, or wording we do not know, are
      reported and left alone; a recorded marriage outranks a Drawn To block
      that excludes the player. }
    If akActor == None || !SeverActionsPresent()
        Return
    EndIf
    BioRun(akActor, SNRom_SABio.AssignedTitles(akActor), BIO_ENFORCE(), -1, "authoring")
EndFunction



; ===========================================================================
; WP-B (2.1): OUR RELATIONSHIPS BIO BLOCKS, CHOSEN BY THE MODEL.
;
; Every enrolled person carries the Relationships blocks from the start, so
; nobody applies them by hand, and the player can change any of them at any
; time. Players asked for personality to be as LLM-driven as possible.
;
; THE BLOCKS COME FROM THE AUTHORING RESULT, NOT FROM A SEPARATE CALL. Drawn
; To, Expression and Attachment map one to one onto the fields authoring
; already writes; Limits is the only free choice, and authoring makes it in
; the same call (LIMIT_BLOCKS). Same judgment, one call fewer, and the blocks
; can never disagree with the character.
;
; OURS VERSUS THE PLAYER'S. SNRom_BioOurs_<cat> records the block we applied
; (Limits: up to two). AN INT, NEVER A STRING: StorageUtil strings on actors
; do not survive a reload (see "Durable text store"). The first in-game run
; stored this as text and lost 93 of 99 records at the next load - PapyrusUtil
; logged "STRV Load / Data Shrink: 83 -> 14" - after which every block of
; ours read as the player's. BioRecGet/BioRecSet translate. A category is OURS ALONE while what we applied is
; still applied and nothing else is in that category. Then it is ours to keep
; in step with drift, and to lift before a re-author so it does not steer the
; rewrite. Anything else in a category is the player's choice: never touched,
; and it wins (EnforceBlockAnswers).
;
; "-" MEANS THE PLAYER TOOK OURS OFF, and we never put one back in that
; category for that person. SeverActions' rule, and ours: a player's removal
; must stick, which is also why nothing is applied on load except into an
; empty category we never filled.
;
; ONLY INTO AN EMPTY CATEGORY. 64% of the roster on the development save
; already carries Relationships blocks applied by hand (measured 2026-10-05);
; those are the player's and stay exactly as they are.
; ===========================================================================

Int _bioApi = -1   ; -1 not yet checked this session, 0 unavailable, 1 SeverActions Bio Blocks API v1+
Int _bioApiVer = 0 ; BioApi_Version() at load: 2 the public read and change event, 3 one-block tabs, 4 listing

Int Function BIO_DRAWN() Global
    Return 0
EndFunction
Int Function BIO_EXPRESSION() Global
    Return 1
EndFunction
Int Function BIO_ATTACHMENT() Global
    Return 2
EndFunction
Int Function BIO_LIMITS() Global
    Return 3
EndFunction


String Function BioCatName(Int aiCat) Global
    If aiCat == 0
        Return "Drawn To"
    ElseIf aiCat == 1
        Return "Expression"
    ElseIf aiCat == 2
        Return "Attachment"
    EndIf
    Return "Limits"
EndFunction


Bool Function BioAssignOn()
    Return _bioApi == 1 && SkyrimNetApi.GetConfigBool(CFG(), "bioBlocksAssign", True)
EndFunction


String Function LimitKeyFromWord(String asWord) Global
    { LIMIT_BLOCKS answers, one word per block. "" for anything else. }
    String w = SNRom_Decorators.Upper(SNRom_Decorators.Trim(asWord))
    If w == "SECRET"
        Return "limits.will-not-be-a-secret"
    ElseIf w == "TRUTH"
        Return "limits.will-not-be-spared-the-truth"
    ElseIf w == "BETWEEN"
        Return "limits.will-not-come-between"
    ElseIf w == "CRUELTY"
        Return "limits.will-not-stay-for-cruelty"
    ElseIf w == "OWNED"
        Return "limits.will-not-be-owned"
    ElseIf w == "COMPETE"
        Return "limits.will-not-compete-for-a-place"
    EndIf
    Return ""
EndFunction

String Function ParseLimitPicks(String asResponse)
    { "?" when the response has no LIMIT_BLOCKS line (an older prompt, or a
      truncated answer): the caller then keeps what was there. "" for NONE.
      Otherwise up to two keys, comma-separated, unknown words dropped. }
    String line = SNRom_Decorators.FieldValue(asResponse, "LIMIT_BLOCKS:")
    If line == ""
        Return "?"
    EndIf
    String[] words = StringUtil.Split(line, ",")
    String picks = ""
    Int got = 0
    Int i = 0
    While i < words.Length && got < 2
        String k = LimitKeyFromWord(words[i])
        If k != "" && StringUtil.Find("," + picks + ",", "," + k + ",") < 0
            If picks != ""
                picks += ","
            EndIf
            picks += k
            got += 1
        EndIf
        i += 1
    EndWhile
    Return picks
EndFunction

; ---- The record, as an Int --------------------------------------------------
; SNRom_BioOurs_<cat>: 0 none, -1 the player took ours off ("-"), otherwise
;   Drawn To / Expression / Attachment: 1 + the block's place in BioCatKey,
;   Limits: a bit per block (bit i = BioCatKey(3, i)), so up to two fit.
; SNRom_BioLiftedLimits: Limits bits, the same encoding.

String Function BioCatKey(Int aiCat, Int aiIndex) Global
    { Our keys, in a FIXED order that the stored record depends on: append
      only, never reorder. "" past the end. }
    If aiCat == 0
        If aiIndex == 0
            Return "drawn-to.men"
        ElseIf aiIndex == 1
            Return "drawn-to.women"
        ElseIf aiIndex == 2
            Return "drawn-to.both"
        ElseIf aiIndex == 3
            Return "drawn-to.no-one"
        EndIf
    ElseIf aiCat == 1
        If aiIndex == 0
            Return "expression.reserved-and-undemonstrative"
        ElseIf aiIndex == 1
            Return "expression.measured-shows-little"
        ElseIf aiIndex == 2
            Return "expression.warm-but-not-effusive"
        ElseIf aiIndex == 3
            Return "expression.open-about-what-they-feel"
        ElseIf aiIndex == 4
            Return "expression.intense-and-unmistakable"
        EndIf
    ElseIf aiCat == 2
        If aiIndex == 0
            Return "attachment.untroubled-by-others"
        ElseIf aiIndex == 1
            Return "attachment.accepts-others-easily"
        ElseIf aiIndex == 2
            Return "attachment.expects-the-usual-arrangement"
        ElseIf aiIndex == 3
            Return "attachment.needs-to-be-the-only-one"
        ElseIf aiIndex == 4
            Return "attachment.cannot-share-at-all"
        EndIf
    Else
        If aiIndex == 0
            Return "limits.will-not-be-a-secret"
        ElseIf aiIndex == 1
            Return "limits.will-not-be-spared-the-truth"
        ElseIf aiIndex == 2
            Return "limits.will-not-come-between"
        ElseIf aiIndex == 3
            Return "limits.will-not-stay-for-cruelty"
        ElseIf aiIndex == 4
            Return "limits.will-not-be-owned"
        ElseIf aiIndex == 5
            Return "limits.will-not-compete-for-a-place"
        EndIf
    EndIf
    Return ""
EndFunction

Int Function BioKeyIndex(Int aiCat, String asKey) Global
    { The key's place in BioCatKey, or -1. }
    Int i = 0
    While i < 6
        String k = BioCatKey(aiCat, i)
        If k == ""
            Return -1
        ElseIf k == asKey
            Return i
        EndIf
        i += 1
    EndWhile
    Return -1
EndFunction

Int Function BioLimitBits(String asCsv) Global
    Int bits = 0
    If asCsv == "" || asCsv == "-"
        Return 0
    EndIf
    String[] keys = StringUtil.Split(asCsv, ",")
    Int i = 0
    While i < keys.Length
        Int at = BioKeyIndex(3, keys[i])
        If at >= 0
            bits = Math.LogicalOr(bits, Math.LeftShift(1, at))
        EndIf
        i += 1
    EndWhile
    Return bits
EndFunction

String Function BioLimitKeys(Int aiBits) Global
    String csv = ""
    Int i = 0
    While i < 6
        If Math.LogicalAnd(aiBits, Math.LeftShift(1, i)) != 0
            If csv != ""
                csv += ","
            EndIf
            csv += BioCatKey(3, i)
        EndIf
        i += 1
    EndWhile
    Return csv
EndFunction

String Function BioRecGet(Actor akActor, Int aiCat) Global
    { What we applied in this category, as keys: "" none, "-" the player took
      ours off, otherwise a key (Limits: comma-separated keys). }
    Int v = StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_" + aiCat, 0)
    If v == 0
        Return ""
    ElseIf v < 0
        Return "-"
    ElseIf aiCat == 3
        Return BioLimitKeys(v)
    EndIf
    Return BioCatKey(aiCat, v - 1)
EndFunction

Function BioRecSet(Actor akActor, Int aiCat, String asKeys) Global
    { Records asKeys (as BioRecGet returns them) as what we applied. }
    Int v = 0
    If asKeys == "-"
        v = -1
    ElseIf asKeys != ""
        If aiCat == 3
            v = BioLimitBits(asKeys)
        Else
            v = BioKeyIndex(aiCat, asKeys) + 1
        EndIf
    EndIf
    If v == 0
        StorageUtil.UnsetIntValue(akActor, "SNRom_BioOurs_" + aiCat)
    Else
        StorageUtil.SetIntValue(akActor, "SNRom_BioOurs_" + aiCat, v)
    EndIf
EndFunction

; ===========================================================================
; WP-B2 (2.1): ENROLL THE PEOPLE YOU TALK TO. OPT-IN.
;
; A player asked for everyone they talk to, or who first talks to them, to be
; enrolled. Every enrollment costs an authoring call, and every enrolled person
; nearby costs background checks, so it is off unless the player turns it on
; ("Enroll People You Talk To"); following, the hotkey and the dashboard stay
; the defaults.
;
; SkyrimNet sends no "someone talked" event, so the record is read instead:
; snrom_met_scan renders SkyrimNet's recent events involving the player (no
; model call; 0.05 s measured) and lists each conversation as an event id and
; the other person's UUID. Ids rise across the record, so SNRom_TalkScanMark
; is the watermark. Runs on the existing game-time tick: no timer of its own.
; ===========================================================================

Function AssessSoon(Actor akActor, String asReason)
    { BRING SOMEONE'S CONVERSATION CHECK FORWARD (2.2, the author, 2026-10-09:
      "we should be free to dynamically bring anyone into the next tick if we
      have reason to want them assessed asap"). The next talk tick picks them
      ahead of the timer (TalkCandidate), once they are near the player.
      Callers: EndRomance, a large moment, the event watch
      (ScanSignificantEvents), other mods through the ModEvent
      SNRom_AssessSoon, and the web API. Enrolled people only; asking twice
      before the check runs is one check. }
    If akActor == None || !IsEnrolled(akActor) || akActor.IsDead()
        Return
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNRom_TalkSoon", 0) == 1
        Return
    EndIf
    If akActor == _awarding
        Return                                  ; their check is writing this very change
    EndIf
    StorageUtil.SetIntValue(akActor, "SNRom_TalkSoon", 1)
    Diag(LOG_INFO(), "Conversation check for " + akActor.GetDisplayName() + " brought forward: " + asReason + ".")
    BringTickForward()
EndFunction

Float Function ASSESS_SOON_HOURS() Global
    { How soon the tick comes after AssessSoon: long enough for the
      conversation that prompted it to finish, short enough to feel
      immediate - about 45 real seconds at the default timescale. }
    Return 0.25
EndFunction

Function BringTickForward()
    { THE TICK ITSELF IS EVERY assessIntervalHours (2 by default), so
      moving someone to its front still waited up to two game hours. Pulls
      the next tick in to ASSESS_SOON_HOURS, once; OnUpdateGameTime keeps it
      early while anyone near is still waiting (AnyAssessSoonNear). }
    If _tickEarly
        Return
    EndIf
    _tickEarly = True
    RegisterForSingleUpdateGameTime(ASSESS_SOON_HOURS())
EndFunction

Bool Function AnyAssessSoonNear()
    { Someone near the player still waiting for a brought-forward check.
      Someone who is not near holds nothing early: they are checked when
      they are next near, at the ordinary pace. }
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    While i < n
        If _observers[i] != None && StorageUtil.GetIntValue(_observers[i], "SNRom_TalkSoon", 0) == 1
            Return True
        EndIf
        i += 1
    EndWhile
    Return False
EndFunction

Event OnAssessSoonEvent(String asEventName, String asReason, Float afNumArg, Form akSender)
    { SNRom_AssessSoon, for other mods: sender the Actor, strArg the reason. }
    String why = asReason
    If why == ""
        why = "asked by another mod"
    EndIf
    AssessSoon(akSender as Actor, why)
EndEvent

Function ScanSignificantEvents()
    { THE EVENT WATCH (2.2). Reads SkyrimNet's record for significant events
      involving the player since the last look (snrom_event_scan), and brings
      forward the conversation check of whoever they touched: the other party
      when enrolled, and everyone enrolled near the player now, who saw it. A
      death counts only when the one who died was enrolled. Starts from the
      moment it first runs: nothing earlier is replayed. One render, no model
      call. }
    If !_ready || _dashNatives < 9
        Return
    EndIf
    String out = SkyrimNetApi.RenderTemplate("snrom_event_scan", "", "")
    If StringUtil.Find(out, "WINDOW") < 0
        Diag(LOG_WARN(), "Event watch: snrom_event_scan did not render - SkyrimNet.log names the reason.")
        Return
    EndIf
    Bool fresh = StorageUtil.GetIntValue(None, "SNRom_EventScanOn", 0) == 0
    Int mark = StorageUtil.GetIntValue(None, "SNRom_EventScanMark", 0)
    Int newMark = mark
    Int windowOldest = 0
    String[] lines = StringUtil.Split(out, "\n")
    out = ""                                    ; never live past here: see SAVE_STRING_MAX
    Int i = 0
    While i < lines.Length
        String[] f = StringUtil.Split(SNRom_Decorators.Trim(lines[i]), " ")
        If f.Length >= 3 && f[0] == "WINDOW"
            windowOldest = f[2] as Int
        ElseIf f.Length >= 4
            Int id = f[0] as Int
            If id > newMark
                newMark = id
            EndIf
            If !fresh && id > mark
                SignificantEvent(f[1], f[2], f[3])
            EndIf
        EndIf
        i += 1
    EndWhile
    If fresh
        If windowOldest > newMark
            newMark = windowOldest
        EndIf
        StorageUtil.SetIntValue(None, "SNRom_EventScanOn", 1)
    EndIf
    If newMark > mark
        StorageUtil.SetIntValue(None, "SNRom_EventScanMark", newMark)
    EndIf
EndFunction

Function SignificantEvent(String asType, String asOrigin, String asTarget)
    { One event from the watch: whoever it touched, and whoever saw it. }
    Actor me = Game.GetPlayer()
    Actor a = SkyrimNetApi.GetActorByUUID(SNRom_Native.UuidHex(asOrigin))
    Actor b = SkyrimNetApi.GetActorByUUID(SNRom_Native.UuidHex(asTarget))
    Actor other = a
    If a == me
        other = b
    EndIf
    If asType == "death" && (other == None || !IsEnrolled(other))
        Return                                  ; a stranger's death is not news to anyone near
    EndIf
    String what = asType
    If other != None
        what = asType + ", " + other.GetDisplayName()
        AssessSoon(other, "they were part of it (" + what + ")")
    EndIf
    Int n = 0
    If _observers
        n = _observers.Length
    EndIf
    Int i = 0
    While i < n
        If _observers[i] != None && _observers[i] != other
            AssessSoon(_observers[i], "they were near when it happened (" + what + ")")
        EndIf
        i += 1
    EndWhile
EndFunction

Function ScanConversations()
    { Enrolls whoever has talked with the player since the last scan, and
      qualifies. Turning the setting on starts from that moment: earlier
      conversations are not counted, so switching it on does not enroll a
      whole town at once. }
    If !_ready
        Return
    EndIf
    Bool enrollOn = SkyrimNetApi.GetConfigBool(CFG(), "enrollByConversation", False)
    If !enrollOn
        StorageUtil.UnsetIntValue(None, "SNRom_TalkScanOn")
    EndIf
    If _dashNatives < 9 && !enrollOn
        Return
    ElseIf _dashNatives < 9
        Diag(LOG_WARN(), "Conversation enrollment needs SkyrimNetRelationships.dll from 2.1 (natives v9; this one " +             "reports v" + _dashNatives + ") - nobody is enrolled by talking.")
        Return
    EndIf
    String out = SkyrimNetApi.RenderTemplate("snrom_met_scan", "", "")
    If StringUtil.Find(out, "WINDOW") < 0
        Diag(LOG_WARN(), "Conversation scan: snrom_met_scan did not render - SkyrimNet.log names the reason. Nobody enrolled by talking this time.")
        Return
    EndIf
    Bool fresh = StorageUtil.GetIntValue(None, "SNRom_TalkScanOn", 0) == 0
    Int mark = StorageUtil.GetIntValue(None, "SNRom_TalkScanMark", 0)
    Int newMark = mark
    Int windowCount = 0
    Int windowOldest = 0
    String seen = ","
    Float nowSec = Utility.GetCurrentGameTime() * 86400.0
    Int stampMark = StorageUtil.GetIntValue(None, "SNRom_TalkStampMark", 0)
    Int newStampMark = stampMark
    Int considered = 0
    Int enrolled = 0
    String report = ""
    Int unreported = 0
    String[] lines = StringUtil.Split(out, "\n")
    out = ""                                    ; never live past here: see SAVE_STRING_MAX
    Int i = 0
    While i < lines.Length
        String line = SNRom_Decorators.Trim(lines[i])
        If line != ""
            String[] f = StringUtil.Split(line, " ")
            If f.Length >= 3 && f[0] == "WINDOW"
                windowCount = f[1] as Int
                windowOldest = f[2] as Int
            ElseIf f.Length >= 2
                Int id = f[0] as Int
                If id > newMark
                    newMark = id
                EndIf
                ; The latest line each person spoke with the player, for
                ; TalkStillGoing. EACH LINE ONCE, BY EVENT ID (2.4): this
                ; took only lines under a game hour old, while this scan runs
                ; on a tick up to two game hours apart - measured 2026-10-14,
                ; Lorna's scene was 1.7 game hours old at the next tick and was
                ; never stamped, so nothing knew she had spoken and her scene
                ; went unwatched. Anything older than RECENT_TALK_HOURS is
                ; not worth resolving: nothing reads a stamp that old.
                If id > newStampMark
                    newStampMark = id
                EndIf
                If f.Length >= 3 && id > stampMark && (nowSec - (f[2] as Float)) < RECENT_TALK_HOURS() * 3600.0
                    Actor spoke = SkyrimNetApi.GetActorByUUID(SNRom_Native.UuidHex(f[1]))
                    Float at = (f[2] as Float) / 86400.0
                    If spoke != None && IsEnrolled(spoke) && at > StorageUtil.GetFloatValue(spoke, "SNRom_LastTalkLine", 0.0)
                        ; THE SCENE'S FIRST LINE (2.4, WP-C): the first line
                        ; no check has read yet, so the cooldown diagnostics
                        ; can say how long a scene waited to be judged.
                        If StorageUtil.GetFloatValue(spoke, "SNRom_LastTalkLine", 0.0) <= \
                           StorageUtil.GetFloatValue(spoke, "SNRom_LastTalkCheck", 0.0)
                            StorageUtil.SetFloatValue(spoke, "SNRom_SceneStart", at)
                        EndIf
                        ; THE FIRST LINE WE EVER SAW between them (2.4, WP-T):
                        ; our own lower bound on how long they have known each
                        ; other, from the day this mod started watching.
                        If StorageUtil.GetFloatValue(spoke, "SNRom_FirstLineAt", 0.0) <= 0.0
                            StorageUtil.SetFloatValue(spoke, "SNRom_FirstLineAt", at)
                        EndIf
                        StorageUtil.SetFloatValue(spoke, "SNRom_LastTalkLine", at)
                        StorageUtil.FormListAdd(None, "SNRom_RecentTalkers", spoke, False)
                    EndIf
                EndIf
                If !enrollOn
                    ; stamping only
                ElseIf !fresh && id > mark && StringUtil.Find(seen, "," + f[1] + ",") < 0
                    ; Bounded (SAVE_STRING_MAX): a UUID is about 20 digits, so
                    ; 300 different people would pass the limit. Starting over
                    ; can only consider someone twice, and a second look at
                    ; someone just enrolled refuses them as already enrolled.
                    If StringUtil.GetLength(seen) > SAVE_STRING_SAFE()
                        seen = ","
                    EndIf
                    seen += f[1] + ","
                    considered += 1
                    ; The record prints UUIDs in decimal; GetActorByUUID wants
                    ; uppercase hex and, given decimal, logs "stoull argument out
                    ; of range" and returns None - which is how the first build
                    ; turned away Una, Malukah and Pantea.
                    Actor who = SkyrimNetApi.GetActorByUUID(SNRom_Native.UuidHex(f[1]))
                    String why = TalkEnrollRefusal(who)
                    String name = "UUID " + f[1]
                    If who != None
                        name = who.GetDisplayName()
                    EndIf
                    If why == ""
                        EnrollNow(who, "Enrolled after talking with you:")
                        enrolled += 1
                        why = "enrolled"
                    EndIf
                    If StringUtil.GetLength(report) > SAVE_STRING_SAFE()
                        unreported += 1                 ; counted, not listed (SAVE_STRING_MAX)
                    Else
                        If report != ""
                            report += "; "
                        EndIf
                        report += name + " - " + why
                    EndIf
                EndIf
            EndIf
        EndIf
        i += 1
    EndWhile

    If newStampMark > stampMark
        StorageUtil.SetIntValue(None, "SNRom_TalkStampMark", newStampMark)
    EndIf
    If !enrollOn
        Return
    EndIf
    If fresh
        If windowOldest > newMark
            newMark = windowOldest
        EndIf
        StorageUtil.SetIntValue(None, "SNRom_TalkScanOn", 1)
        Diag(LOG_INFO(), "Conversation enrollment is on: counting conversations from event " + newMark + \
            " onward. Earlier ones are not counted.")
    ElseIf windowCount >= 300 && windowOldest > mark
        Diag(LOG_WARN(), "Conversation scan: more than 300 events involved you since the last scan, so anyone " + \
            "who talked with you before event " + windowOldest + " may have been missed.")
    EndIf
    If newMark > mark
        StorageUtil.SetIntValue(None, "SNRom_TalkScanMark", newMark)
    EndIf
    If considered > 0
        ; Every person, with the outcome or the reason: a conversation that
        ; enrolled nobody must say why, or it reads as the feature not working.
        If unreported > 0
            report += "; and " + unreported + " more"
        EndIf
        Diag(LOG_INFO(), "Conversation scan, " + considered + " talked with you since the last scan, " + enrolled + \
            " enrolled: " + report + ".")
    EndIf
EndFunction

Function DevShiftPoints(Int aiFormId, Int aiDelta)
    { DEV TOOL, for the web API (two Int arguments: the reference's FormID as a
      signed decimal, as Actor.GetFormID gives it, and the change). Moves an
      enrolled person's points through ApplyDepth, so every rule a real change
      meets applies: the floor, the consent hold, both factions, the tier
      notice, a romance ending below Stranger, and a history row of kind
      "dev" (developer view only). For testing the negative tiers before
      anything in play can reach them (2.2, WP-N). }
    Actor who = Game.GetForm(aiFormId) as Actor
    If who == None || !IsEnrolled(who)
        Diag(LOG_WARN(), "DevShiftPoints: " + aiFormId + " is not an enrolled actor - nothing changed.")
        Return
    EndIf
    Int was = PointsOf(who)
    Int rc = ApplyDepth(who, aiDelta, "Developer tool: shifted by " + aiDelta, True, "dev")
    Diag(LOG_INFO(), "DevShiftPoints: " + who.GetDisplayName() + " " + was + " -> " + PointsOf(who) + \
        " pts, tier " + TierOf(who) + " (" + TierName(TierOf(who)) + "), rc " + rc + \
        ". SNRom_Bond rank " + who.GetFactionRank(_bond) + ", SNRom_Enmity rank " + who.GetFactionRank(_enmity) + \
        ", sparked " + SNRom_Decorators.IsSparked(who) + ".")
EndFunction

Function DevSaveBond(Int aiFormId)
    { DEV TOOL (web API, one Int: the FormID as a signed decimal). Keeps a copy
      of one person's points and romance state beside them, for DevRestoreBond
      to put back after a test that ends their romance (2.2, WP-N). Saving
      again replaces the copy. Changes nothing else. }
    Actor who = Game.GetForm(aiFormId) as Actor
    If who == None || !IsEnrolled(who)
        Diag(LOG_WARN(), "DevSaveBond: " + aiFormId + " is not an enrolled actor - nothing saved.")
        Return
    EndIf
    String[] ints = DevBondInts()
    Int i = 0
    While i < ints.Length
        Int v = -99999
        If StorageUtil.HasIntValue(who, ints[i])
            v = StorageUtil.GetIntValue(who, ints[i])
        EndIf
        StorageUtil.SetIntValue(who, "SNRom_DevSaved_" + ints[i], v)
        i += 1
    EndWhile
    String[] floats = DevBondFloats()
    i = 0
    While i < floats.Length
        Float f = -99999.0
        If StorageUtil.HasFloatValue(who, floats[i])
            f = StorageUtil.GetFloatValue(who, floats[i])
        EndIf
        StorageUtil.SetFloatValue(who, "SNRom_DevSaved_" + floats[i], f)
        i += 1
    EndWhile
    StorageUtil.SetIntValue(who, "SNRom_DevSaved_Points", PointsOf(who))
    StorageUtil.SetIntValue(who, "SNRom_DevSaved", 1)
    Diag(LOG_INFO(), "DevSaveBond: " + who.GetDisplayName() + " saved at " + PointsOf(who) + " pts, sparked " + \
        StorageUtil.GetIntValue(who, "SNRom_Sparked", 0) + ", stance " + StorageUtil.GetIntValue(who, "SNRom_PlayerStance", 0) + ".")
EndFunction

Function DevRestoreBond(Int aiFormId)
    { DEV TOOL (web API, one Int). Puts back what DevSaveBond kept: the
      romance state first, then the points through ApplyDepth (kind "dev", no
      notice), so the consent hold sees the restored answer, not the ended
      one. Then clears the copy. }
    Actor who = Game.GetForm(aiFormId) as Actor
    If who == None || StorageUtil.GetIntValue(who, "SNRom_DevSaved", 0) != 1
        Diag(LOG_WARN(), "DevRestoreBond: nothing saved for " + aiFormId + " - nothing changed.")
        Return
    EndIf
    String[] ints = DevBondInts()
    Int i = 0
    While i < ints.Length
        Int v = StorageUtil.GetIntValue(who, "SNRom_DevSaved_" + ints[i], -99999)
        If v == -99999
            StorageUtil.UnsetIntValue(who, ints[i])
        Else
            StorageUtil.SetIntValue(who, ints[i], v)
        EndIf
        StorageUtil.UnsetIntValue(who, "SNRom_DevSaved_" + ints[i])
        i += 1
    EndWhile
    String[] floats = DevBondFloats()
    i = 0
    While i < floats.Length
        Float f = StorageUtil.GetFloatValue(who, "SNRom_DevSaved_" + floats[i], -99999.0)
        If f == -99999.0
            StorageUtil.UnsetFloatValue(who, floats[i])
        Else
            StorageUtil.SetFloatValue(who, floats[i], f)
        EndIf
        StorageUtil.UnsetFloatValue(who, "SNRom_DevSaved_" + floats[i])
        i += 1
    EndWhile
    Int target = StorageUtil.GetIntValue(who, "SNRom_DevSaved_Points", PointsOf(who))
    Int rc = ApplyDepth(who, target - PointsOf(who), "Developer tool: restored", False, "dev")
    StorageUtil.UnsetIntValue(who, "SNRom_DevSaved_Points")
    StorageUtil.UnsetIntValue(who, "SNRom_DevSaved")
    ApiTouch(who)
    Diag(LOG_INFO(), "DevRestoreBond: " + who.GetDisplayName() + " back at " + PointsOf(who) + " pts (rc " + rc + \
        "), tier " + TierOf(who) + ", sparked " + StorageUtil.GetIntValue(who, "SNRom_Sparked", 0) + \
        ", stance " + StorageUtil.GetIntValue(who, "SNRom_PlayerStance", 0) + ", SNRom_Bond rank " + \
        who.GetFactionRank(_bond) + ", SNRom_Enmity rank " + who.GetFactionRank(_enmity) + ".")
EndFunction

String[] Function DevBondInts() Global
    { What EndRomance changes, as Ints, for DevSaveBond. }
    String[] k = new String[4]
    k[0] = "SNRom_Sparked"
    k[1] = "SNRom_PlayerStance"
    k[2] = "SNRom_AskPending"
    k[3] = "SNRom_SeedRomantic"
    Return k
EndFunction

String[] Function DevBondFloats() Global
    { What EndRomance changes, as Floats, for DevSaveBond. }
    String[] k = new String[4]
    k[0] = "SNRom_SparkedAt"
    k[1] = "SNRom_EndedAt"
    k[2] = "SNRom_LastSparkCheck"
    k[3] = "SNRom_EnrolledAt"
    Return k
EndFunction

Function ExplainTalkEnroll(String asUuid)
    { DEV TOOL, for the web API (one string argument: a SkyrimNet UUID, as the
      event record and snrom_met_scan print it). Logs whether talking would
      enroll this person, and if not, why. Changes nothing. }
    Actor who = SkyrimNetApi.GetActorByUUID(SNRom_Native.UuidHex(asUuid))
    String why = TalkEnrollRefusal(who)
    String name = "UUID " + asUuid
    If who != None
        ActorBase b = who.GetActorBase()
        name = who.GetDisplayName() + " (" + SNRom_Native.FormIdOf(who) + ", unique base " + (b != None && b.IsUnique()) + ")"
    EndIf
    If why == ""
        why = "would be enrolled"
    EndIf
    Diag(LOG_INFO(), "ExplainTalkEnroll: " + name + " - " + why)
EndFunction

String Function TalkEnrollRefusal(Actor akActor)
    { Why this person is not enrolled after talking with the player, in words
      for the log; "" when they should be. The rules, decided with the author
      2026-10-05: not already enrolled; never someone the player unenrolled;
      alive, a person, not summoned, not a child; and a named individual rather
      than a generic spawn. Enrollment itself is EnrollNow, which queues the
      authoring call behind any already running - a busy market waits its turn
      rather than being capped. }
    If akActor == None
        Return "SkyrimNet could not find them now (not loaded?)"
    ElseIf akActor == Game.GetPlayer()
        Return "that is you"
    ElseIf IsEnrolled(akActor)
        Return "already enrolled"
    ElseIf StorageUtil.GetIntValue(akActor, "SNRom_NoAutoEnroll", 0) == 1
        Return "you unenrolled them; only by hand now"
    ElseIf BlockedFaction(akActor) != ""
        Return "in " + BlockedFaction(akActor) + ", a faction never enrolled; only by hand"
    ElseIf akActor.IsDead()
        Return "dead"
    ElseIf akActor.IsCommandedActor()
        Return "summoned"
    ElseIf akActor.IsChild()
        Return "a child"
    ElseIf !IsPerson(akActor)
        Return "not a person"
    ElseIf !IsNamedIndividual(akActor)
        Return "a generic NPC, not a named individual"
    EndIf
    Return ""
EndFunction

Bool Function IsNamedIndividual(Actor akActor)
    { Someone with an identity of their own, not one of many from the same
      template. Generic guards and bandits would fill the roster after one city
      visit. SPAWNED INDIVIDUALS COUNT (the author, 2026-10-05): Kinship's
      children and other mods' spawned followers. Any of:
        - the base is unique (every vanilla named NPC);
        - Kinship keeps a record of them;
        - they carry a name of their own, different from their base's - how a
          spawned or renamed NPC is told apart from its template. }
    ActorBase b = akActor.GetActorBase()
    If b != None && b.IsUnique()
        Return True
    EndIf
    If StorageUtil.GetIntValue(akActor, "SNKin_ChildRecordId", 0) > 0 || \
       StorageUtil.GetIntValue(akActor, "SNKin_IsPlayerChild", 0) == 1 || \
       StorageUtil.GetIntValue(akActor, "SNKin_Bound", 0) == 1
        Return True
    EndIf
    String own = akActor.GetDisplayName()
    ActorBase lb = akActor.GetLeveledActorBase()
    If own == "" || b == None
        Return False
    EndIf
    If lb != None && own == lb.GetName()
        Return False
    EndIf
    Return own != b.GetName()
EndFunction

; ===========================================================================
; WP-A (2.1): THE READ API'S MODEL STAYS CURRENT.
;
; Another SKSE plugin reads enrolled people's values from the DLL
; (native/include/SkyrimNetRelationships/SNRelationships_API.h). The DLL
; reads its dashboard model, which until 2.1 was filled only while the
; dashboard was in use. Now: everyone once after a load (ApiPublishAll), then
; each person as their values are written - every write of one is followed by
; ApiTouch, which marks them and flushes the batch half a second later, so a
; burst of writes to one person is one push. The MARAS / SeverActions / kin
; guard facts are pushed with the load, on each housekeeping tick, and on each
; MARAS status change.
; ===========================================================================

Bool _apiFlushPending = False
Float _apiFlushAskedAt = 0.0
Bool _apiFactsDirty = False

Function RunApiSelfTest()
    { DEV TOOL, for the web API (no arguments): SNRom_Native.ApiSelfTest - the
      read API used as another plugin would, logged to
      SkyrimNetRelationships.log, with a listener that logs every change. }
    If _dashNatives >= 10
        SNRom_Native.ApiSelfTest()
    EndIf
EndFunction

Function ApiTouch(Actor akActor)
    { Marks one person for the next read-API push. Cheap: one StorageUtil add,
      and a single update half a second out unless one is already on its way. }
    If akActor == None || _dashNatives < 10
        Return
    EndIf
    StorageUtil.FormListAdd(None, "SNRom_ApiDirty", akActor, False)
    ApiScheduleFlush()
EndFunction

Function ApiPushDecoratorFacts()
    { What the native decorators cannot read from the model: the player's
      acknowledged partners and the attraction bypass setting (Decorators.h). }
    If _dashNatives >= 14
        SNRom_Native.SetDecoratorFacts(StorageUtil.GetIntValue(None, "SNRom_PartnerCount", 0), \
            SkyrimNetApi.GetConfigFloat(CFG(), "attractionBypassRatio", 1.5))
    EndIf
    If _dashNatives >= 16
        SNRom_Native.SetMarriageFacts(SpouseCount(), ProposalCooldownDays())
    EndIf
EndFunction

Function ApiFactsChanged()
    { The facts commitment and the gate depend on may have moved. }
    If _dashNatives < 10
        Return
    EndIf
    _apiFactsDirty = True
    ApiScheduleFlush()
EndFunction

Function ApiScheduleFlush()
    { One update for a burst of touches. Asked again if the last ask is more
      than three seconds old: another update registration may have replaced
      ours, and a flush that never comes would leave the API stale. }
    Float now = Utility.GetCurrentRealTime()
    If !_apiFlushPending || (now - _apiFlushAskedAt) > 3.0
        _apiFlushPending = True
        _apiFlushAskedAt = now
        RegisterForSingleUpdate(0.5)
    EndIf
EndFunction

Function ApiFlush()
    { Pushes everyone marked: their numbers, or, when they are no longer
      enrolled, that they are gone. StorageUtil reads only (DashboardNumbers),
      so it is safe whenever OnUpdate runs. }
    _apiFlushPending = False
    If _dashNatives < 10
        StorageUtil.FormListClear(None, "SNRom_ApiDirty")
        Return
    EndIf
    If _apiFactsDirty
        _apiFactsDirty = False
        DashboardPutFacts(0)
        ApiPushDecoratorFacts()
    EndIf
    Int n = StorageUtil.FormListCount(None, "SNRom_ApiDirty")
    While n > 0
        Actor a = StorageUtil.FormListGet(None, "SNRom_ApiDirty", n - 1) as Actor
        StorageUtil.FormListRemoveAt(None, "SNRom_ApiDirty", n - 1)
        If a != None
            If IsEnrolled(a)
                SNRom_Native.PutBondNumbers(0, a, DashboardNumbers(a))
            Else
                SNRom_Native.DropBond(a)
            EndIf
        EndIf
        n = StorageUtil.FormListCount(None, "SNRom_ApiDirty")
    EndWhile
EndFunction

Function ApiPublishAll()
    { Every load: the facts, then everyone on the roster, then "values are
      back" (SNRom_Native.ApiLoaded), which the DLL announces to listeners once.
      StorageUtil reads only, about 25 a person. }
    If _dashNatives < 10
        Return
    EndIf
    StorageUtil.FormListClear(None, "SNRom_ApiDirty")
    _apiFactsDirty = False
    DashboardPutFacts(0)
    ApiPushDecoratorFacts()
    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int pushed = 0
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && IsEnrolled(a)
            SNRom_Native.PutBondNumbers(0, a, DashboardNumbers(a))
            ; THE TEXT TOO (2.4): the native get_romance reads WHY, LIMIT,
            ; ADDRESS and the player's history from the model, whether or not
            ; the dashboard is ever opened.
            If _dashNatives >= 14
                SNRom_Native.PutBondText(0, a, DashboardText(a, ""))
            EndIf
            pushed += 1
        EndIf
        i += 1
    EndWhile
    SNRom_Native.ApiLoaded(pushed)
EndFunction

Function MarkBioOurs(Actor akActor, Int aiCat, String asKey)
    { DEV TOOL, for the web API (execute-quest-script-function, arguments: a
      hex FormID, the category 0-3, a key). Records asKey as a block we
      applied, when the person carries it. Written to recover the records the
      text-based first build lost on reload; harmless otherwise. Limits add to
      what is already recorded. }
    If akActor == None || _bioApi != 1
        Return
    EndIf
    If !SNRom_SABio.IsApplied(akActor, asKey)
        Diag(LOG_WARN(), "MarkBioOurs: " + akActor.GetDisplayName() + " does not carry '" + asKey + "' - not recorded")
        Return
    EndIf
    String rec = asKey
    If aiCat == 3
        String had = BioRecGet(akActor, 3)
        If had != "" && had != "-" && StringUtil.Find("," + had + ",", "," + asKey + ",") < 0
            rec = had + "," + asKey
        ElseIf had != "" && had != "-"
            rec = had
        EndIf
    EndIf
    BioRecSet(akActor, aiCat, rec)
    Diag(LOG_INFO(), "MarkBioOurs: " + akActor.GetDisplayName() + " " + BioCatName(aiCat) + " recorded as ours: '" + rec + "'")
EndFunction




Bool Function BioPlayerHolds(Actor akActor, Int aiCat)
    { True when the player's own choice sits in this category, so the field
      it answers is theirs: drift does not move it. }
    If akActor == None || !SeverActionsPresent() || _dashNatives < 8
        Return False
    EndIf
    Int[] plan = SNRom_Native.BioPlan(akActor, SNRom_SABio.AssignedTitles(akActor), BioState(akActor, 0, -1))
    If !plan || plan.Length < 13
        Return False
    EndIf
    Return Math.LogicalAnd(plan[5], Math.LeftShift(1, aiCat)) != 0
EndFunction



Int Function SyncOurBlocks(Actor akActor, String asLimitPicks, String asWhy)
    { Puts our blocks where they belong, and only there. Returns how many
      blocks it applied or took off.

      asLimitPicks: "?" leaves Limits alone (drift, repair, load - nothing has
      chosen limits); otherwise the authoring call's picks, "" for none.

      Per category: empty and never ours -> the matching block. Ours alone ->
      swapped when the character moved. The player's, or taken off by the
      player -> left alone. Children get none of ours. Decided natively
      (SNRom_Native.BioPlan). }
    If akActor == None || !BioAssignOn() || !IsEnrolled(akActor)
        Return 0
    EndIf
    Int picks = -1
    If asLimitPicks != "?"
        picks = BioLimitBits(asLimitPicks)
    EndIf
    Return BioRun(akActor, SNRom_SABio.AssignedTitles(akActor), BIO_SYNC(), picks, asWhy)
EndFunction





Event OnSABioChanged(String asEventName, String asArgs, Float afNum, Form akSender)
    { THE PLAYER CHANGED SOMEONE'S BLOCKS (2.2, SeverActions Bio API v2). Until
      now a block applied or taken off in play reached their traits at the next
      load. Now the person's blocks are read again at once, as the load walk
      reads them: a Drawn To, Expression or Attachment block of the player's
      sets that trait, and one of ours they took off is recorded as theirs.

      ONLY THE PLAYER'S CHANGES. An `api` change is any mod's, ours included,
      and answering one with another Apply is how two mods trade blocks
      forever (SeverActions' guide). Fields: what, who, FormID, tab, title,
      key. }
    If _bioApi != 1
        Return
    EndIf
    String[] f = StringUtil.Split(asArgs, "\t")
    If f.Length < 3 || f[1] != "player" || (f[0] != "applied" && f[0] != "removed")
        Return
    EndIf
    Actor who = akSender as Actor
    If who == None && f[2] != "0"
        who = Game.GetFormEx(f[2] as Int) as Actor
    EndIf
    If who == None || who.IsDead() || !IsEnrolled(who)
        Return
    EndIf
    Int changed = BioRun(who, SNRom_SABio.AssignedTitles(who), Math.LogicalOr(BIO_ENFORCE(), BIO_SYNC()), -1, \
        "you changed their blocks", BioFlags(True))
    ; The verb is chosen, never echoed: Papyrus folds string literals by case,
    ; so f[0] printed as "Removed" once that spelling existed elsewhere.
    String did = "put a block on"
    If f[0] == "removed"
        did = "took a block off"
    EndIf
    Diag(LOG_INFO(), "Bio blocks: you " + did + " " + who.GetDisplayName() + \
        " - read again now" + StringIf(changed > 0, ", and " + changed + " of ours applied or taken off", "") + ".")
EndEvent

String Function StringIf(Bool abTest, String asYes, String asNo) Global
    If abTest
        Return asYes
    EndIf
    Return asNo
EndFunction

; ===========================================================================
; 2.2: SEVERACTIONS' OWN BLOCKS, CHOSEN BY AUTHORING (Bio API v4).
;
; The author, 2026-10-11: the model may choose from every keyed block in the
; library, not only ours. Adventuring Behavior first - the strongest everyday
; reinforcement of who someone is, so most people get one - then Sexual
; Behavior, Sexual Kinks, Dislikes, Religion, Phobias and Sexual Dislikes;
; Cognitive Level only for below-average wit or schooling. Four to six, never
; more than six. Only the tabs the player has.
;
; THE SAME CALL AS EVERYTHING ELSE, AS LIMIT_BLOCKS IS. Authoring sees a
; numbered catalogue (titles only, grouped by tab, in that order) and answers
; OTHER_BLOCKS with numbers; numbers cannot be misspelt, and a title copied
; with a typo would apply nothing.
;
; OURS VERSUS THE PLAYER'S, as for our own blocks. The keys we applied live in
; the durable store (OthersOurs, ",k1,k2,"): a StorageUtil string on an actor
; does not survive a reload. A tab holding any block we did not apply is the
; player's and is not offered. One of ours that is no longer there was taken
; off by the player: its tab is theirs from then on (OthersTaken).
;
; A RE-AUTHOR LIFTS OURS FIRST, like our own blocks, so the rewrite is not
; steered by our last guess read back as the player's choice. A re-author
; that does not answer OTHER_BLOCKS puts them back.
; ===========================================================================

; The catalogue sent with the authoring in flight, entry N at index N-1, and
; each entry's OtherTabRank. ARRAYS, NOT "|" LISTS (2.6): they live for the
; whole model call, so a save made then holds them, and the default library's
; keys joined came to about 7,900 characters - past SAVE_STRING_MAX, a save
; that crashes on load. One short key per element is safe at any count.
;
; _otherCount SAYS WHETHER THEY HOLD ONE (2.6.1), never the arrays themselves.
; 2.6.0 reset them with "= None", which compiles and fails at run time
; ("Cannot cast from None to String[]"), and after it every array assignment
; in the same function failed too ("Mismatched types assigning to variable
; ::temp"): ListBlocks' answer was thrown away, so no authoring from 2.6.0 on
; was offered a single SeverActions block. Never assign None to an array or
; test one against None (papyrus-ck-build). Renamed from _otherKeyArr and
; _otherRankArr so a save carrying the broken ones drops them on load.
String[] _otherKeyList
Int[] _otherRankList
Int _otherCount = 0   ; entries in the catalogue in flight; 0 = none
String _otherPicks = "?" ; its OTHER_BLOCKS answer, as "|"-joined keys; "?" = none given

Bool Function OtherBlocksOn()
    Return _bioApiVer >= 4 && BioAssignOn() && SkyrimNetApi.GetConfigBool(CFG(), "bioBlocksOthers", True)
EndFunction


Int Function OtherTabRank(String asTab) Global
    { Where a tab sits in the author's order, 1 first; 0 not offered. By what
      the name says, since the player names tabs: SeverActions ships
      "Adventuring Behavior", "Cognitive Level" and the rest. "Sexual
      Dislikes" before "Dislikes".

      1-9 are SeverActions' tabs and share the six. Vices and addictions sits
      below Sexual Dislikes, rarer than all of them (the author, 2026-10-11).
      10-12 are our own Arousal tabs - offered in the library since 2.1 and
      never applied until now - chosen as ours, outside the six. Our
      Relationships tabs are chosen by their own fields, and anything unknown
      (other mods' tabs) is not offered. }
    String t = SNRom_Decorators.Upper(asTab)
    If StringUtil.Find(t, "RELATIONSHIPS:") == 0
        Return 0
    ElseIf StringUtil.Find(t, "AROUSAL:") == 0
        If StringUtil.Find(t, "APPETITE") >= 0
            Return 10
        ElseIf StringUtil.Find(t, "STIRRED") >= 0
            Return 11
        ElseIf StringUtil.Find(t, "COOLED") >= 0
            Return 12
        EndIf
        Return 0
    ElseIf StringUtil.Find(t, "ADVENTUR") >= 0
        Return 1
    ElseIf StringUtil.Find(t, "SEXUAL BEHAVIO") >= 0
        Return 2
    ElseIf StringUtil.Find(t, "KINK") >= 0
        Return 3
    ElseIf StringUtil.Find(t, "SEXUAL DISLIKE") >= 0
        Return 7
    ElseIf StringUtil.Find(t, "DISLIKE") >= 0
        Return 4
    ElseIf StringUtil.Find(t, "RELIGIO") >= 0
        Return 5
    ElseIf StringUtil.Find(t, "PHOBIA") >= 0
        Return 6
    ElseIf StringUtil.Find(t, "VICE") >= 0 || StringUtil.Find(t, "ADDICTION") >= 0
        Return 8
    ElseIf StringUtil.Find(t, "COGNITIVE") >= 0
        Return 9
    EndIf
    Return 0
EndFunction

Int Function OTHER_SA_MAX() Global
    { SeverActions' tabs, ranks 1-9. A loose ceiling against a runaway answer,
      nothing more (2.7, B1): the prompt asks for judgement, not a count, and
      ParseOtherPicks logs whenever this is what stopped it. Was 6, "four to
      six", through 2.6. }
    Return 12
EndFunction

Int Function OTHER_AROUSAL_MAX(Int aiRank) Global
    { Our Arousal tabs, each its own: Appetite (rank 10) exactly one, a rule
      of logic, since a person has one appetite; Stirred By (11) and Cooled
      By (12) a loose ceiling of four each against a runaway answer, as for
      SeverActions' tabs (B1), logged when it applies. The prompt asks for "a
      few of each, only where the material supports them".

      ONE LIMIT FOR ALL THREE, 5, through wpm114 (the author, 2026-12-10:
      "replace the combined limit"). It was never a decision, only a reading
      of "a few", and it bound in practice: picks are kept in list order, so
      Stirred By used the room and Cooled By, listed last, was what got
      dropped - Frea lost four, and few characters had any Cooled By. }
    If aiRank == 10
        Return 1
    EndIf
    Return 4
EndFunction

String Function OtherBlocksCatalogue(Actor akActor)
    { The numbered catalogue for authoring, already JSON-safe (lines joined by
      a literal backslash-n), and _otherKeyList to read the answer back. "" when
      the feature is off, nothing can be offered, or every tab is the
      player's. Tabs the player holds a block in, or emptied of ours, are left
      out. }
    _otherCount = 0
    If akActor == None || !OtherBlocksOn()
        Return ""
    EndIf
    If _dashNatives < 42
        Diag(LOG_WARN(), "Other blocks: none offered to " + akActor.GetDisplayName() + " - SkyrimNetRelationships.dll " + \
            "reports natives v" + _dashNatives + "; joining the list needs v42 (2.6.1). Install the matching DLL.")
        Return ""
    EndIf
    String ours = OthersStored(akActor, "OthersOurs")
    String taken = OthersStored(akActor, "OthersTaken")
    String lifted = OthersStored(akActor, "OthersLifted")
    ; THE PLAYER'S TABS: any block the bio shows that we did not apply.
    String playerTabs = "|"
    String[] applied = SNRom_SABio.ListApplied(akActor)
    Int i = 0
    While applied && i < applied.Length
        String[] f = StringUtil.Split(applied[i], "\t")
        If f.Length >= 3
            String k = ""
            If f.Length >= 4
                k = f[3]
            EndIf
            If k == "" || StringUtil.Find(ours, "," + k + ",") < 0
                playerTabs += SNRom_Decorators.Upper(f[1]) + "|"
            EndIf
        EndIf
        i += 1
    EndWhile

    String[] recs = SNRom_SABio.ListBlocks()
    Int n = 0
    If recs
        n = recs.Length
    EndIf
    String[] tabs = Utility.CreateStringArray(n)
    String[] titles = Utility.CreateStringArray(n)
    String[] keys = Utility.CreateStringArray(n)
    Int[] ranks = Utility.CreateIntArray(n)
    i = 0
    While i < n
        String[] g = StringUtil.Split(recs[i], "\t")
        If g.Length >= 4
            ranks[i] = OtherTabRank(g[1])
            tabs[i] = g[1]
            titles[i] = g[2]
            keys[i] = g[3]
            String up = SNRom_Decorators.Upper(g[1])
            If ranks[i] > 0 && (StringUtil.Find(playerTabs, "|" + up + "|") >= 0 || \
                    StringUtil.Find(taken, "," + up + ",") >= 0)
                ranks[i] = 0
            EndIf
            ; One of ours that is gone, and not lifted by us for this re-author:
            ; the player took it off. Its tab is theirs from now on.
            If StringUtil.Find(ours, "," + g[3] + ",") >= 0 && StringUtil.Find(lifted, "," + g[3] + ",") < 0 && \
                    !SNRom_SABio.IsAppliedKey(akActor, g[3])
                OthersForget(akActor, "OthersOurs", g[3])
                OthersRemember(akActor, "OthersTaken", up)
                taken += up + ","
                ranks[i] = 0
                Diag(LOG_INFO(), akActor.GetDisplayName() + ": the block '" + g[2] + "' we chose was taken off. " + \
                    "Its tab is yours now; we will not choose there again.")
            EndIf
        EndIf
        i += 1
    EndWhile

    ; THE TEXT IS BUILT IN PIECES AND JOINED ONCE, natively (2.6). Grown with
    ; += it passed SAVE_STRING_MAX partway through this loop, which calls
    ; JsonEscape per title and so runs long enough for a save to land in it.
    ; Now the whole text exists only from the join to the send.
    ; Joined by our DLL (2.6.1, natives v42), one native call.
    ; One slot per entry, its tab heading in front of the first: the same
    ; size as the arrays above, which play has already proven at this count.
    String[] parts = Utility.CreateStringArray(n + 1)
    String[] keyArr = Utility.CreateStringArray(n + 1)
    Int[] rankArr = Utility.CreateIntArray(n + 1)
    Int num = 0
    Int rank = 1
    While rank <= 12
        String lastTab = ""
        i = 0
        While i < n
            If ranks[i] == rank
                String heading = ""
                If tabs[i] != lastTab
                    heading = "\\n" + SNRom_Decorators.JsonEscape(tabs[i]) + ":\\n"
                    lastTab = tabs[i]
                EndIf
                parts[num] = heading + (num + 1) + ". " + SNRom_Decorators.JsonEscape(titles[i]) + "\\n"
                keyArr[num] = keys[i]
                rankArr[num] = ranks[i]
                num += 1
            EndIf
            i += 1
        EndWhile
        rank += 1
    EndWhile
    If num == 0
        Return ""
    EndIf
    ; Unused slots are "" and join to nothing.
    String text = SNRom_Native.JoinText(parts)
    If text == ""
        Diag(LOG_WARN(), "Other blocks: the list of " + num + " for " + akActor.GetDisplayName() + \
            " joined to nothing - none offered.")
        Return ""
    EndIf
    _otherKeyList = keyArr
    _otherRankList = rankArr
    _otherCount = num
    Return text
EndFunction

String Function ParseOtherPicks(String asResponse)
    { OTHER_BLOCKS as "|"-joined keys from the catalogue; "" for NONE; "?" when
      the line is missing (a truncated answer, or nothing was offered).
      At most OTHER_SA_MAX from SeverActions' tabs and OTHER_AROUSAL_MAX from
      each of our Arousal tabs, unknown numbers dropped. The list copied down is
      refused whole (snrom-prompt-lessons): a run of six consecutive numbers,
      or of four starting at the top. Through 2.6 any run of four was refused,
      but with up to twelve allowed, four neighbours in one tab can be a real
      choice. }
    String line = SNRom_Decorators.FieldValue(asResponse, "OTHER_BLOCKS:")
    If _otherCount <= 0
        Return "?"
    EndIf
    If line == ""
        Return "?"
    EndIf
    String[] keys = _otherKeyList
    Int[] rk = _otherRankList
    String[] words = StringUtil.Split(line, ",")
    String picks = "|"
    Int got = 0
    Int gotSA = 0
    Int[] gotTab = Utility.CreateIntArray(3)   ; Appetite, Stirred By, Cooled By
    Int run = 1
    Int longest = 1
    Int fromTop = 0      ; length of a run that began at entry 1
    Int prev = -9
    Int i = 0
    While i < words.Length
        Int num = SNRom_Decorators.Trim(words[i]) as Int
        Int r = 0
        If num >= 1 && num <= rk.Length
            r = rk[num - 1] as Int
        EndIf
        Bool room = (r >= 1 && r <= 9 && gotSA < OTHER_SA_MAX()) || \
            (r >= 10 && r <= 12 && gotTab[r - 10] < OTHER_AROUSAL_MAX(r))
        If room && num <= keys.Length && StringUtil.Find(picks, "|" + keys[num - 1] + "|") < 0
            picks += keys[num - 1] + "|"
            got += 1
            If r >= 10
                gotTab[r - 10] = gotTab[r - 10] + 1
            Else
                gotSA += 1
            EndIf
            If num == prev + 1
                run += 1
            Else
                run = 1
            EndIf
            If run > longest
                longest = run
            EndIf
            If num == run && run > fromTop
                fromTop = run
            EndIf
            prev = num
        EndIf
        i += 1
    EndWhile
    If longest >= 6 || fromTop >= 4
        Diag(LOG_WARN(), "OTHER_BLOCKS '" + line + "' is a run down the list, not a choice - none applied.")
        Return ""
    EndIf
    If got == 0
        Return ""
    EndIf
    Return picks
EndFunction

Function ApplyOtherBlocks(Actor akActor, String asPicks)
    { After authoring: what it chose, or, when it chose nothing at all ("?"),
      what a re-author lifted. Each recorded as ours. }
    If akActor == None
        Return
    EndIf
    String lifted = OthersStored(akActor, "OthersLifted")
    OthersClear(akActor, "OthersLifted")
    If !OtherBlocksOn()
        Return
    EndIf
    String[] keys
    If asPicks == "?"
        keys = StringUtil.Split(lifted, ",")
    Else
        keys = StringUtil.Split(asPicks, "|")
    EndIf
    String names = ""
    Int i = 0
    While i < keys.Length
        If keys[i] != "" && SNRom_SABio.ApplyKey(akActor, keys[i])
            OthersRemember(akActor, "OthersOurs", keys[i])
            names += " " + keys[i]
        EndIf
        i += 1
    EndWhile
    If names != ""
        Diag(LOG_INFO(), "Other blocks for " + akActor.GetDisplayName() + ":" + names)
    EndIf
EndFunction

Function LiftOtherBlocks(Actor akActor)
    { Before a re-author: take ours off and remember them (OthersLifted). }
    If akActor == None || !OtherBlocksOn()
        Return
    EndIf
    String[] keys = StringUtil.Split(OthersStored(akActor, "OthersOurs"), ",")
    Int i = 0
    While i < keys.Length
        If keys[i] != "" && SNRom_SABio.IsAppliedKey(akActor, keys[i])
            SNRom_SABio.UnapplyKey(akActor, keys[i])
            OthersRemember(akActor, "OthersLifted", keys[i])
        EndIf
        OthersForget(akActor, "OthersOurs", keys[i])
        i += 1
    EndWhile
EndFunction

; ---- the durable record: ",a,b," in the text store; "," is empty ----------
String Function OthersStored(Actor akActor, String asField)
    String s = StoreGetText(akActor, asField)
    If s == ""
        Return ","
    EndIf
    Return s
EndFunction

Function OthersRemember(Actor akActor, String asField, String asItem)
    String s = OthersStored(akActor, asField)
    If asItem != "" && StringUtil.Find(s, "," + asItem + ",") < 0
        StoreSetText(akActor, asField, s + asItem + ",")
    EndIf
EndFunction

Function OthersForget(Actor akActor, String asField, String asItem)
    String s = OthersStored(akActor, asField)
    Int at = StringUtil.Find(s, "," + asItem + ",")
    If asItem != "" && at >= 0
        StoreSetText(akActor, asField, StringUtil.Substring(s, 0, at + 1) + \
            StringUtil.Substring(s, at + StringUtil.GetLength(asItem) + 2))
    EndIf
EndFunction

Function OthersClear(Actor akActor, String asField)
    If OthersStored(akActor, asField) != ","
        StoreSetText(akActor, asField, ",")
    EndIf
EndFunction

Function LiftOurBlocks(Actor akActor)
    { Before a re-author: take off the blocks that are ours alone, so they do
      not steer the rewrite. The authoring prompt reads every Relationships
      block as the player's direct answer, which outranks everything; ours are
      only our previous guess. The player's stay, and still win.

      Limits we lift are remembered in SNRom_BioLiftedLimits, so a re-author
      that fails, or answers without picking limits, puts them back. }
    If akActor == None || _bioApi != 1
        Return
    EndIf
    BioRun(akActor, SNRom_SABio.AssignedTitles(akActor), BIO_LIFT(), -1, "re-author")
    LiftOtherBlocks(akActor)
EndFunction

Function SyncAfterAuthoring(Actor akActor, String asLimitPicks)
    { After any authoring outcome - success, archetype fallback, or "already
      authored". Limits come from the response when it picked them, else from
      what a re-author lifted. }
    If akActor == None
        Return
    EndIf
    String picks = asLimitPicks
    String lifted = BioLimitKeys(StorageUtil.GetIntValue(akActor, "SNRom_BioLiftedLimits", 0))
    If picks == "?" && lifted != ""
        picks = lifted
    EndIf
    StorageUtil.UnsetIntValue(akActor, "SNRom_BioLiftedLimits")
    SyncOurBlocks(akActor, picks, "after authoring")
EndFunction

String Function BioRefusedTitles() Global
    { Which of ours SeverActions refused at the last DefineAll, by the title
      the player sees on its Hidden list (2.4). A player told "3 are hidden"
      had deleted duplicates and kept look-alikes with no key: the count alone
      could not show which three were ours. }
    Int n = StorageUtil.StringListCount(None, "SNRom_BioRefused")
    String out = ""
    Int i = 0
    While i < n
        If i > 0
            out += "; "
        EndIf
        out += "'" + StorageUtil.StringListGet(None, "SNRom_BioRefused", i) + "'"
        i += 1
    EndWhile
    If out == ""
        Return "(none recorded)"
    EndIf
    Return out
EndFunction

String Function RestoreOurBioBlocks()
    { PLAYTHROUGH REPAIR (2.1.1, dashboard "Give everyone our bio blocks
      again"). Forgets every "the player took ours off" we recorded, then lets
      the walk fill the categories that are empty. For players whose library
      was missing our blocks on a load before 2.1.1, when every one of them was
      recorded as taken off. A category holding any block, theirs or ours, is
      left alone; one the player emptied on purpose gets ours again, which the
      confirmation says. Refused while SeverActions still hides any of ours.
      Returns the line the dashboard shows. }
    If _bioApi != 1
        Return "SeverActions' Bio Blocks are not available in this game, so there is nothing to restore."
    EndIf
    If !_bioLibraryWhole
        Int still = SNRom_SABio.LibrarySize() - SNRom_SABio.DefineAll()
        _bioLibraryWhole = still <= 0
        If !_bioLibraryWhole
            Return "SeverActions still hides " + still + " of our bio blocks. Restore them on its Bio Blocks page, " + \
                "under Hidden, then run this again."
        EndIf
    EndIf
    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int people = 0
    Int cleared = 0
    Int applied = 0
    Int flags = BioFlags(True)
    Int mode = Math.LogicalOr(BIO_ENFORCE(), BIO_SYNC())
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && !a.IsDead() && IsEnrolled(a)
            Int here = 0
            Int cat = 0
            While cat < 4
                If StorageUtil.GetIntValue(a, "SNRom_BioOurs_" + cat, 0) < 0
                    StorageUtil.UnsetIntValue(a, "SNRom_BioOurs_" + cat)
                    here += 1
                EndIf
                cat += 1
            EndWhile
            If here > 0
                people += 1
                cleared += here
                applied += BioRun(a, SNRom_SABio.AssignedTitles(a), mode, -1, "restored by the repair", flags)
            EndIf
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Bio block repair: forgot " + cleared + " taken-off record(s) on " + people + \
        " people; applied " + applied + " of ours where the category was empty.")
    If cleared == 0
        Return "Nobody had a bio block recorded as taken off. Nothing changed."
    EndIf
    Return "Forgot " + cleared + " taken-off record(s) on " + people + " people, and applied " + applied + \
        " of our blocks where the category was empty."
EndFunction

Function BioBlocksOnLoad()
    { Every game load. Offers both libraries (new text reaches players this
      way), then walks the roster once:

        - the player's own blocks set their traits (they are applied whenever
          the player likes, so authoring alone is not enough);
        - our blocks fill empty categories from the current character (the
          one-time backfill, and everyone enrolled since), with no model call,
          and leave Limits alone: nothing has chosen them;
        - a block of ours the player took off is recorded as theirs.

      ONE CALL INTO SEVERACTIONS AND ONE INTO THE DLL PER PERSON. Until 2.1's
      native BioPlan this was Papyrus string handling, about 250 small calls a
      person and 25-35 s of background Papyrus a load for 130 people with
      nothing to change. }
    _bioApi = 0
    If !SeverActionsPresent()
        Return
    EndIf
    If _dashNatives < 8
        Diag(LOG_WARN(), "Bio blocks need SkyrimNetRelationships.dll from 2.1 (natives v8; this one reports v" + \
            _dashNatives + ") - not offered or applied.")
        Return
    EndIf
    If SNRom_SABio.Version() < 1
        Diag(LOG_INFO(), "SeverActions is older than 4.0.1 (no Bio Blocks API) - our bio blocks are not offered or applied.")
        Return
    EndIf
    _bioApi = 1
    _bioApiVer = SNRom_SABio.Version()
    Int defined = SNRom_SABio.DefineAll()
    ; API v3 (SeverActions 4.3.0): our one-answer tabs hold one block each.
    SNRom_SABio.MarkOneBlockTabs()
    Int offered = SNRom_SABio.LibrarySize()
    _bioLibraryWhole = defined >= offered
    If _bioLibraryWhole
        Diag(LOG_INFO(), "Bio blocks: SeverActions accepted all " + defined + " of ours.")
    Else
        ; A DELETED BLOCK IS HIDDEN, NOT GONE. Until 2.1.1 this line called it
        ; final, and the walk below read every hidden block as the player
        ; taking it off each NPC - recorded for good, so restoring the library
        ; brought nothing back to anyone (a VR player, 2026-10-07).
        Diag(LOG_WARN(), "Bio blocks: SeverActions accepted " + defined + " of our " + offered + ". The rest are " + \
            "hidden on its Bio Blocks page (deleting a block there hides it). Until they are restored from its " + \
            "Hidden list, nobody's blocks are judged taken off, and none are applied. Refused: " + BioRefusedTitles() + ".")
        String hint = Tr("notice.blocksHidden", "Relationships: {0} of its bio blocks are hidden in SeverActions. Restore them from the Bio Blocks page, under Hidden.", (offered - defined) as String)
        If _dashNatives >= 12
            SNRom_Native.AnnounceKey("notice.blocksHidden", "Relationships: {0} of its bio blocks are hidden in " + \
                "SeverActions. Restore them from the Bio Blocks page, under Hidden.", (offered - defined) as String, "", "")
        ElseIf _dashNatives >= 5
            SNRom_Native.Announce(hint)
        Else
            Debug.Notification(hint)
        EndIf
    EndIf

    _bioWalkPending = False
    If !BioStoreLooksLoaded()
        _bioWalkPending = True
        Diag(LOG_WARN(), "Bio blocks: SeverActions reports no blocks on anyone we applied blocks to - its save " + \
            "data may not be loaded yet. Not checking the roster now; trying again at the next housekeeping.")
        Return
    EndIf

    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int changed = 0
    Int flags = BioFlags(True)          ; read the switch once, not once a person
    Int mode = Math.LogicalOr(BIO_ENFORCE(), BIO_SYNC())
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && !a.IsDead() && IsEnrolled(a)
            changed += BioRun(a, SNRom_SABio.AssignedTitles(a), mode, -1, "on load", flags)
        EndIf
        i += 1
    EndWhile
    Diag(LOG_INFO(), "Bio blocks: checked " + count + " enrolled, applied or took off " + changed + " of ours" + \
        BioAssignWord() + ".")
EndFunction

Int Function BIO_ENFORCE() Global
    Return 8
EndFunction
Int Function BIO_SYNC() Global
    Return 16
EndFunction
Int Function BIO_LIFT() Global
    Return 32
EndFunction

Int[] Function BioState(Actor akActor, Int aiMode, Int aiLimitPicks, Int aiFlags = -1)
    { One person's stored values, for SNRom_Native.BioPlan (layout in
      native/src/BioPlan.h): orientation, its basis, ardor, exclusivity, the
      four records, marriage, flags, Limits picks.

      aiFlags: the api/assign/enrolled bits when the caller already knows them
      (the roster walk reads the switch once, not once a person); -1 to work
      them out here. Marriage is always 0: asking MARAS costs several calls a
      person, and it only matters when a Drawn To block would change an
      orientation, so BioRun asks then. }
    Int[] s = new Int[11]
    s[0] = StorageUtil.GetIntValue(akActor, "SNRom_Orientation", 3)
    s[1] = StorageUtil.GetIntValue(akActor, "SNRom_OrientationKnown", 0)
    s[2] = StorageUtil.GetIntValue(akActor, "SNRom_Ardor", 2)
    s[3] = StorageUtil.GetIntValue(akActor, "SNRom_Exclusivity", 50)
    s[4] = StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_0", 0)
    s[5] = StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_1", 0)
    s[6] = StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_2", 0)
    s[7] = StorageUtil.GetIntValue(akActor, "SNRom_BioOurs_3", 0)
    If aiFlags < 0
        aiFlags = BioFlags(IsEnrolled(akActor))
    EndIf
    s[9] = Math.LogicalOr(aiFlags, aiMode)
    s[10] = aiLimitPicks
    Return s
EndFunction

Int Function BioFlags(Bool abEnrolled)
    { The api, assign and enrolled bits of BioPlan's flags. }
    Int flags = 0
    If _bioApi == 1
        flags = 1
    EndIf
    If BioAssignOn()
        flags = Math.LogicalOr(flags, 2)
    EndIf
    If abEnrolled
        flags = Math.LogicalOr(flags, 4)
    EndIf
    Return flags
EndFunction

Int Function BioRun(Actor akActor, String[] akTitles, Int aiMode, Int aiLimitPicks, String asWhy, Int aiFlags = -1)
    { Asks the DLL what to do about one person's blocks, and does it: writes
      the traits the player's blocks set, applies and takes off our blocks,
      and records what is ours. Returns how many blocks it applied or took off.
      Writes and SeverActions calls happen only for what changes. }
    If akActor == None || _dashNatives < 8
        Return 0
    EndIf
    ; NOT WITH A LIBRARY MISSING BLOCKS (2.1.1). The sync step is the one that
    ; records "the player took ours off" when one of ours is missing from a
    ; person, and a block the player hid in SeverActions is missing from
    ; everyone. Drift, re-authoring and the load walk all come through here.
    If !_bioLibraryWhole && Math.LogicalAnd(aiMode, BIO_SYNC()) != 0
        aiMode -= BIO_SYNC()
    EndIf
    Int[] p = SNRom_Native.BioPlan(akActor, akTitles, BioState(akActor, aiMode, aiLimitPicks, aiFlags))
    If !p || p.Length < 13
        Return 0
    EndIf
    ; The name is fetched only when there is something to log: a native call
    ; per person, and on a load with nothing to change there is nothing to say.

    ; ---- the traits the player's own blocks set ----
    ; A RECORDED MARRIAGE STILL OUTRANKS A DRAWN TO BLOCK, as it outranks the
    ; model: asked here, only when the block would change the orientation.
    If p[0] >= 0 && IsMarriedToPlayer(akActor) && OrientationExcludesPlayer(p[0])
        Diag(LOG_WARN(), "Drawn To block NOT applied to " + akActor.GetDisplayName() + \
            " - the game records a marriage to the player, which the block contradicts. Fix the block.")
    ElseIf p[0] >= 0
        StorageUtil.SetIntValue(akActor, "SNRom_Orientation", p[0])
        StorageUtil.SetIntValue(akActor, "SNRom_OrientationKnown", p[1])
        Diag(LOG_INFO(), "BLOCK OVERRIDE for " + akActor.GetDisplayName() + ": orientation -> " + p[0] + " / STATED, from their own Drawn To block.")
    EndIf
    If p[2] >= 0
        StorageUtil.SetIntValue(akActor, "SNRom_Ardor", p[2])
        Diag(LOG_INFO(), "BLOCK OVERRIDE for " + akActor.GetDisplayName() + ": ardor -> " + SNRom_Decorators.ArdorWord(p[2]) + \
            ", from their own Expression block.")
    EndIf
    If p[3] >= 0
        StorageUtil.SetIntValue(akActor, "SNRom_Exclusivity", p[3])
        Diag(LOG_INFO(), "BLOCK OVERRIDE for " + akActor.GetDisplayName() + ": exclusivity -> " + p[3] + ", from their own Attachment block.")
    EndIf

    ; ---- notes ----
    Int notes = p[10]
    Int cat = 0
    While cat < 4
        If Math.LogicalAnd(notes, Math.LeftShift(1, cat)) != 0
            Diag(LOG_INFO(), akActor.GetDisplayName() + ": the " + BioCatName(cat) + \
                " block we applied was taken off. That category is the player's now; we will not apply one there again.")
        EndIf
        If cat < 3 && Math.LogicalAnd(notes, Math.LeftShift(1, 4 + cat)) != 0
            Diag(LOG_WARN(), akActor.GetDisplayName() + "'s " + BioCatName(cat) + " blocks are not one of the library's answers, or two " + \
                "disagree - that trait is left as authored.")
        EndIf
        cat += 1
    EndWhile

    ; ---- before the records change, for the log; only where they will ----
    String[] before = new String[4]
    cat = 0
    While cat < 4
        If p[6 + cat] != -999
            before[cat] = BioRecGet(akActor, cat)
        EndIf
        cat += 1
    EndWhile

    ; ---- the blocks ----
    Int[] refused = new Int[4]   ; per category: bits of keys SeverActions refused
    Int n = p[12]
    Int done = 0
    Int i = 0
    While i < n && 13 + i * 3 + 2 < p.Length
        Int op = p[13 + i * 3]
        Int c = p[14 + i * 3]
        Int k = p[15 + i * 3]
        String bkey = BioCatKey(c, k)
        If op == 1
            If SNRom_SABio.Apply(akActor, bkey)
                done += 1
            Else
                refused[c] = Math.LogicalOr(refused[c], Math.LeftShift(1, k))
                Diag(LOG_WARN(), "SeverActions refused block '" + bkey + "' for " + akActor.GetDisplayName() + \
                    " - most likely the player deleted it from the library, which is final.")
            EndIf
        ElseIf op == 2
            SNRom_SABio.Unapply(akActor, bkey)
            done += 1
        EndIf
        i += 1
    EndWhile

    ; ---- what is ours now ----
    cat = 0
    While cat < 4
        Int rec = p[6 + cat]
        If rec != -999
            If rec > 0 && refused[cat] != 0
                If cat == 3
                    rec = Math.LogicalAnd(rec, Math.LogicalNot(refused[cat]))
                ElseIf Math.LogicalAnd(refused[cat], Math.LeftShift(1, rec - 1)) != 0
                    rec = 0
                EndIf
            EndIf
            If rec == 0
                StorageUtil.UnsetIntValue(akActor, "SNRom_BioOurs_" + cat)
            Else
                StorageUtil.SetIntValue(akActor, "SNRom_BioOurs_" + cat, rec)
            EndIf
            String after = BioRecGet(akActor, cat)
            If after != before[cat] && after != "-"
                Diag(LOG_INFO(), "BIO BLOCKS (" + asWhy + ") " + akActor.GetDisplayName() + " " + BioCatName(cat) + \
                    ": '" + before[cat] + "' -> '" + after + "'")
            EndIf
        EndIf
        cat += 1
    EndWhile

    ; Which categories hold a block, as bits, for the bond prompt
    ; (get_romance). One Int, written only when it changes.
    If StorageUtil.GetIntValue(akActor, "SNRom_BioHasBits", 0) != p[4]
        If p[4] == 0
            StorageUtil.UnsetIntValue(akActor, "SNRom_BioHasBits")
        Else
            StorageUtil.SetIntValue(akActor, "SNRom_BioHasBits", p[4])
        EndIf
    EndIf

    If p[0] >= 0 || p[2] >= 0 || p[3] >= 0
        ApiTouch(akActor)
    EndIf
    If Math.LogicalAnd(aiMode, BIO_LIFT()) != 0
        If p[11] > 0
            StorageUtil.SetIntValue(akActor, "SNRom_BioLiftedLimits", p[11])
        Else
            StorageUtil.UnsetIntValue(akActor, "SNRom_BioLiftedLimits")
        EndIf
    EndIf
    Return done
EndFunction

Bool _bioWalkPending = False
; The next tick was pulled in for a brought-forward check (AssessSoon).
Bool _tickEarly = False
; Whoever ApplyTalkAward is writing right now: a romance its own change ends
; must not ask for another check (it logged "brought forward" for Silana from
; inside the check that ended it, 2026-10-09).
Actor _awarding = None
; WHETHER SEVERACTIONS HOLDS ALL OF OUR BLOCKS THIS SESSION (2.1.1). False when
; it accepted fewer than we offered at load: the player deleted some on its
; Bio Blocks page, which HIDES them (Define refuses them, and they leave every
; NPC) until restored from its Hidden list. While False, a block of ours
; missing from an NPC is the library's doing, not the player's choice about
; that NPC, and BioRun must not record the category as theirs.
Bool _bioLibraryWhole = True

Bool Function BioStoreLooksLoaded()
    { NEVER JUDGE FROM AN EMPTY STORE. If SeverActions' per-save assignments
      were not loaded yet, every block we applied would look taken off, and
      BioNoticeRemoval would mark each of those categories "-": the player's,
      for good. Permanent damage from a timing fault.

      Measured 2026-10-05, it does not happen: SeverActions loads its library
      at game start and restores the assignments from the co-save during the
      load itself (11:30:35), well before OnPlayerLoadGame reaches us
      (11:33:12). The minute SeverActions takes to settle is its own scripts,
      which the Bio Blocks API does not wait on. This guard is for the day
      that changes.

      True unless someone we recorded blocks for carries none at all, and
      nobody we recorded blocks for carries any. Stops at the first person
      with any block, so it usually costs one call. }
    Int count = StorageUtil.FormListCount(None, "SNRom_Roster")
    Int recorded = 0
    Int i = 0
    While i < count
        Actor a = StorageUtil.FormListGet(None, "SNRom_Roster", i) as Actor
        If a != None && BioHasRecord(a)
            recorded += 1
            String[] titles = SNRom_SABio.AssignedTitles(a)
            If titles && titles.Length > 0
                Return True
            EndIf
        EndIf
        i += 1
    EndWhile
    Return recorded == 0
EndFunction

Bool Function BioHasRecord(Actor akActor)
    Int cat = 0
    While cat < 4
        String rec = BioRecGet(akActor, cat)
        If rec != "" && rec != "-"
            Return True
        EndIf
        cat += 1
    EndWhile
    Return False
EndFunction

String Function BioAssignWord()
    If BioAssignOn()
        Return ""
    EndIf
    Return " (Assign Relationships Bio Blocks is off, so only the player's blocks were read)"
EndFunction





Function ApplyArchetype(Actor akActor)
    { The fallback when authoring fails: the character fields keep their
      defaults, and SNRom_DispositionAuthored 2 marks the actor for a real
      authoring at the next chance (AuthorDisposition retries 2).

      1.x wrote two archetype preferences into Romantasy here. From 2.0 there
      is nothing to write - which also fixes what the marker did to someone
      ALREADY authored: a failed re-author set them to 2, "archetype", when
      their authored character was intact. Only someone never authored is
      marked now. }
    ; SAY SO IF A PERSON IS STANDING THERE WAITING. Reaching the fallback means
    ; the LLM call failed, echoed the wrong actor, or came back truncated - all
    ; of which are invisible from inside the game, and all of which leave the
    ; player believing a repair happened. Their old character is still intact in
    ; that case, which is the part worth telling them.
    AnnounceAuthored(akActor, akActor.GetDisplayName() + " could not be re-authored - the read failed. Their character is unchanged; try again.")
    If StorageUtil.GetIntValue(akActor, "SNRom_DispositionAuthored", 0) == 0
        StorageUtil.SetIntValue(akActor, "SNRom_DispositionAuthored", 2)     ; 2 = archetype
        Diag(LOG_INFO(), "Archetype disposition applied to " + akActor.GetDisplayName())
    Else
        Diag(LOG_INFO(), "Authoring failed for " + akActor.GetDisplayName() + \
            " - their existing character is kept")
    EndIf
    ; Blocks from the character as it stands, and any limits a re-author
    ; lifted go back on.
    SyncAfterAuthoring(akActor, "?")
EndFunction

Function LogDisposition(String asName, Int aiSuccess, String asRaw, String asOutcome)
    String row = "{\"npc\":\"" + Escape(asName) + "\"" + \
        ",\"gd\":" + Utility.GetCurrentGameTime() + \
        ",\"success\":" + aiSuccess + \
        ",\"outcome\":\"" + asOutcome + "\"" + \
        ",\"raw\":\"" + SNRom_Decorators.JsonEscape(asRaw) + "\"}"
    WriteLog("dispositions.jsonl", "Data/SKSE/Plugins/SkyrimNet Relationships/logs/dispositions.jsonl", row + NL())
EndFunction

; ===========================================================================
; Diagnostic: isolates SendCustomPromptToLLM mechanism from prompt content.
; snrom_test.prompt is one line with no template variables. If this returns
; text but the disposition prompt does not, the fault is in the prompt or its
; context JSON, not in the call path.
; ===========================================================================
; ===========================================================================
; Diagnostic: does plugin config reach Papyrus AT ALL?
;
; Every default here is a SENTINEL that cannot occur in settings.yaml. That is
; the entire point. Passing a default equal to the configured value proves
; nothing - "awardMaxPoints clamps at 75" was read as proof the key arrived,
; when the code default was ALSO 75 and the two are indistinguishable. The
; only key whose config value differs from its code default is llmVariant, and
; that one demonstrably returns the default.
;
; If you see the sentinels, the manifest is decorative and every GetConfig*
; call in this script is silently taking its default branch.
; ===========================================================================
Function TestConfig()
    Diag(LOG_ERROR(), "CFG str  llmVariant='" + SkyrimNetApi.GetConfigString(CFG(), "llmVariant", "SENTINEL") + "' (settings.yaml: sever_background)")
    Diag(LOG_ERROR(), "CFG int  awardMaxPoints=" + SkyrimNetApi.GetConfigInt(CFG(), "awardMaxPoints", -999) + " (settings.yaml: 75)")
    Diag(LOG_ERROR(), "CFG int  logFlushEvery=" + SkyrimNetApi.GetConfigInt(CFG(), "logFlushEvery", -999) + " (settings.yaml: 25)")
    Diag(LOG_ERROR(), "CFG bool enrollmentOrganic=" + SkyrimNetApi.GetConfigBool(CFG(), "enrollmentOrganic", False) + " (settings.yaml: true)")
EndFunction

; The TestPrompt / TestPromptWithCtx / TestRender diagnostics that debugged
; the section-marker bug were removed once it was confirmed fixed (2026-07-27).
; If SendCustomPromptToLLM ever "returns empty" again: read SkyrimNet.log
; FIRST - "Messages array is empty" means a prompt is missing its
; [ system ]/[ user ] markers, and no variant or provider theory is worth an
; hour until that line has been ruled out. TestConfig above is kept
; deliberately: it is the only probe that can tell "config arrived" from
; "default taken", and it costs nothing.
