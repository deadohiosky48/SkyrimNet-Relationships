#pragma once

#include <cstdint>
#include <string>

#include <nlohmann/json.hpp>

namespace RE {
    class Actor;
}

namespace SKSE {
    class SerializationInterface;
}

// DIVORCE (2.7, DV1-DV3; docs: STANDALONE_PLAN_2.7.md, fourth feature). What a
// marriage in question has been through, beside the marriage record itself
// (Marriage.h), which keeps only the state: MARRIED, SEPARATED, DIVORCED.
//
// NOTHING IS AUTOMATIC (the author, 2026-12-03, D4). Separation and the wish
// for a divorce are declared, by either spouse, to the other; either may
// consent or refuse; either may petition a jarl or a priest, who weighs
// consent, each spouse's standing and the grievances, and grants, refuses or
// delays. Plenty of couples hate each other and stay married.
//
// One matter per spouse, in the co-save (record DIVR), kept after a divorce so
// the ex remembers who ruled and when. Thread-safe: every function takes the
// lock.
namespace SNRom::Divorce {

    // Who did something: as SNRom_Native.psc numbers them.
    enum class Side : std::int32_t {
        kNone = 0,
        kPlayer = 1,
        kSpouse = 2,
    };

    // A petition's outcome.
    enum class Verdict : std::int32_t {
        kNone = 0,
        kGranted = 1,
        kRefused = 2,
        kDelayed = 3,
    };

    // SEPARATED, declared by a_by (D2). The state itself is the marriage
    // record's; this keeps who and when.
    void NoteSeparated(std::int32_t a_formId, Side a_by);

    // A divorce wanted, declared by a_by (D3): their consent is yes, and the
    // other's is still to be given. A wish already standing keeps its day.
    void Wish(std::int32_t a_formId, Side a_by);

    // a_side's answer to the other's wish: yes or no. Anyone's answer can
    // change; the last one stands.
    void Consent(std::int32_t a_formId, Side a_side, bool a_yes);

    // RECONCILED (D2): the wish, the consents and the separation forgotten.
    // A verdict is kept: who refused them stays known.
    void Reconciled(std::int32_t a_formId);

    // MARRIED AGAIN, or for the first time: whatever the last marriage came to
    // is forgotten, wish and verdict both. Kept, it told a wife married again
    // that her divorce had been granted the day before (seen in play,
    // 2026-12-22), and a spouse who had wanted the divorce would have gone to
    // the jarl for another. Marriage::Set calls it; not for a reconciliation.
    void NewMarriage(std::int32_t a_formId);

    // A petition decided (DV2). a_waitDays: for DELAYED, how long the judge
    // asked them to wait; for REFUSED, how long before they may ask again.
    void Rule(std::int32_t a_formId, Verdict a_verdict, Side a_petitioner, std::int32_t a_judge,
              float a_waitDays, std::string a_reason, std::string a_grievance);

    // Whether a petition may be heard now; "" when it may, else why not, in
    // words for the log and the notice.
    std::string MayPetition(std::int32_t a_formId);

    // a_side's consent: 1 yes, 0 no, -1 not given.
    std::int32_t ConsentOf(std::int32_t a_formId, Side a_side);
    Side         WishedBy(std::int32_t a_formId);

    // THE SPOUSE WHO GOES TO THE JARL THEMSELVES (D3): someone who declared
    // they want a divorce kDaysBeforeTheyPetition game days ago, whom the
    // player has not divorced, and who may petition now. One at a time, the
    // longest waiting first; 0 for none. Housekeeping asks, never a poll.
    inline constexpr float kDaysBeforeTheyPetition = 3.0f;
    std::int32_t DuePetition();

    // REMARRYING THE SAME PERSON (the author, D8): not before 30 game days
    // after the divorce. Days still to wait, 0 when none.
    inline constexpr float kRemarryDays = 30.0f;
    float RemarryWait(std::int32_t a_formId);

    // The matter as 0330 and the judge read it:
    //   { "wishedBy": "you"|"them"|"", "wishDays", "yourConsent", "theirConsent"
    //     ("yes"|"no"|""), "separatedBy", "separatedDays", "verdict":
    //     "granted"|"refused"|"delayed"|"", "verdictBy" (name), "verdictDays",
    //     "waitDays" (left), "reason", "petitionedBy": "you"|"them"|"" }
    // "you" is the player, "them" the spouse: written for the judge, which
    // reads it about both. Null when there is no matter. Main thread (names).
    nlohmann::json Of(std::int32_t a_formId);

    // THE PLAYER'S STANDING (D1), facts only, never a score: the holds they
    // are thane of, the deeds Skyrim knows them for, and, for a_judge, their
    // own hold and whether the player is its thane.
    //   { "thaneOf": ["Whiterun", ...], "deeds": ["...", ...],
    //     "judgeHold": "Whiterun"|"", "thaneHere": 0|1 }
    // The Listener of the Dark Brotherhood is never among the deeds: it is a
    // secret. Main thread.
    nlohmann::json Standing(RE::Actor* a_judge);

    // The co-save (Cosave.cpp dispatches to these).
    inline constexpr std::uint32_t kRecordType = 'DIVR';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
