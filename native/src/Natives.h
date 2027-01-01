#pragma once

#include <cstdint>

namespace SNRom::Natives {

    // What SNRom_Native.Version() returns. Raise it when a native is added or
    // changes meaning, so Papyrus can tell which DLL it is talking to.
    //   1  Version, SetDashboardHotkey(key), SetDeveloperView
    //   2  SetDashboardHotkey(key, modifier)
    //   3  the read model: PutBondNumbers, PutBondText, DropBond, FormIdOf,
    //      PutPlaythrough, PutRefreshFacts, RefreshDone; the actions:
    //      ActionArgs, ActionDone, CheckBond
    //   4  SetDisplaySettings(scale, text size)
    //   5  RecordChange: what moved a bond, kept in the co-save (History.h);
    //      Announce: a tier change, shown when the player can see it (Notices.h)
    //   6  ObserversNear: the enrolled characters who can observe the player
    //   7  AppendLog: the mod's own log files, written natively and in order
    //   8  BioPlan: one person's Relationships bio blocks, decided natively
    //   9  UuidHex: a decimal SkyrimNet UUID as the hex GetActorByUUID wants
    //  10  ApiLoaded, and PutBondNumbers takes 25 numbers: the read API (Api.h)
    //  11  Text: a string in the player's language (L10n.h)
    //  12  ActionText, AnnounceKey; PutBondText takes 4 strings
    //  13  KnownProof: time known, from SkyrimNet's database (SkyrimNetLink.h)
    //  14  DecoratorsNative, SetDecoratorFacts, CheckDecorators: the native
    //      get_romance and romance_physical_ok (Decorators.h); PutBondNumbers
    //      takes 27 numbers
    //  15  MarriageState, SetMarriageState, MarriageWithState, MaraException,
    //      SetMaraException: the marriage record (Marriage.h, 2.5)
    //  16  CanAcceptProposal, CanDeclineProposal, NoteProposalDeclined,
    //      SetMarriageFacts, MarriageRing, SetMarriageRing, RingsCarried,
    //      IsOfficiant, CanBless, BetrothedNear: proposals, rings and eloping
    //      (2.5, Build A; Officiant.h); RingNamed, RingGiftFilter,
    //      SnapshotRings, RingGivenSince: the ring chosen in the gift menu
    //  29  PlanSetDay reads the day as said (a date, a weekday, how far off);
    //      PlanSetRings takes each of the couple's style and metal;
    //      PlanSettleGuests (2.5, wpm51)
    //  30  GuestsNamed: guests as they are said - names, relations, titles
    //      (2.5, wpm52)
    //  31  PlanSetPlace takes what the place is by; PlanSetFindable, PlanNear,
    //      PlanFindable, PlanTravelTo, BringToWedding: a place people can
    //      find, and anyone not there brought when it begins (2.5, wpm60)
    //  32  PlanMark, PlanSettleLayout, PlanMarked, PlanGuestSide, PlanSideOf,
    //      PlanSideNamed, GuestSideOf, PlanSetAnchor, WeddingLetGo: where
    //      everyone stands, and whose guests they are (2.5, wpm61)
    //  33  WeddingPlaces, WeddingPlacesClear: each to their place when the
    //      wedding begins (2.5, wpm65)
    //  34  PlanToday: the officiant begins the planned wedding on its day,
    //      which no longer begins again by itself once stopped short (wpm67)
    //  35  WeddingReception: married, everyone stays a while (wpm68)
    //  36  MarasInstalled: MARAS itself, not a stub of its plugin (wpm83)
    //  37  PlanJudgeStart, PlanHeardField, PlanHeardDone: the planner heard;
    //      PlanSetDayAt and the EditWeddingPlan op: the plan by hand;
    //      PlanRing's styles are the usual ones when none was chosen (wpm85)
    //  38  PlanPlaceHere: the place right where they stand; PlanHeardSpot:
    //      a judgment's marks where the player said them (wpm86)
    //  39  MarriageElsewhere, SetMarriageElsewhere: a marriage left to the
    //      character's own mod (2.6)
    //  40  BlockedFactionOf: factions never enrolled; BodyLanguageLoaded,
    //      PlayerBodySignature: Body Language as an attraction source (2.6)
    //  41  KissOStim, CeremonyKissPlaying: the wedding kiss played (2.6)
    //  42  JoinText: pieces joined natively, the bio-block catalogue (2.6.1)
    //  43  Divorce*: separation, the wish and consent, the petition and its
    //      verdict, the player's standing, the jarl where a spouse is (2.7)
    //  44  WeddingSA*: wedding guests held from SeverActions (2.7, W1)
    //  45  NoteJoined, NoteJoinedAbout: the day each bond joined; and
    //      PutRefreshFacts sends whether SeverActions leads followers where it
    //      sent the dead tracked followers (2.7, wpm123)
    //  46  DaysKnown, ShareWaitDays: how long they have known the player, and
    //      the wait before someone possessive can be brought round (wpm124)
    //  47  TogetherNote; UpbringingTick; WalkHold, WalkWatch (2.8, wpm134)
    //  48  AlreadyWeighed: what talk was lately paid for (2.8, wpm144)
    //  49  SameMoment, JoinMoment: one moment counts once (2.8, wpm145)
    //  50  NaturalLeaning: exclusivity drawn where nothing says (Leaning.h);
    //      ChildrenAmong (2.8, wpm148)
    //  51  QuestionWaits: no question of ours in the middle of a story
    //      IntelEngine is telling (2.8, wpm151)
    //  52  WalkWhyNot: walking side by side, agreed in play; the test builds'
    //      own natives are gone (2.8, wpm153)
    //  53  DivorceSpouseNamed: whose marriage a petition is about, never
    //      guessed from a name that is no spouse's (2.8, wpm157)
    inline constexpr std::int32_t kVersion = 53;

    // Registers the natives declared in src/scripts/SNRom_Native.psc.
    void Register(const SKSE::PapyrusInterface* a_papyrus);
}
