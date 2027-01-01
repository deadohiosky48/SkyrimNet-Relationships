#pragma once

#include <cstdint>
#include <vector>

namespace SKSE {
    class SerializationInterface;
}

// WEDDING GUESTS HELD FROM SEVERACTIONS (2.7, W1 of the plan's fifth feature).
// SeverActions 4.9.2 added, from our report, a hold for exactly this: while a
// plugin holds an NPC, SA never resets their AI, its schedule steps aside,
// every sandbox override of its own comes off (a companion's wait included)
// and its follower upkeep skips them (no follow re-assert, no teleport). At
// the last release its overrides return, so a companion who was waiting is
// waiting again. Native API version 4, any thread: SAAPI_HoldActor,
// SAAPI_ReleaseActor (SeverActions' API/NATIVE_API.md, "Holding an NPC").
//
// ONE HOLD, SEVERAL REASONS. A guest can be on their way, at the wedding
// and staying for the reception, and those end at different points. SA
// keeps one hold per owner, so the reasons are counted here and SA is told
// to release only when the last one ends; while any remain, the reason the
// player reads (SA's Companions page, AI view) is the one that matters most.
//
// A HOLD IS KEPT IN SA'S SAVE until released, so a forgotten one never ends.
// Ours are remembered in the co-save (record SAHD), and the load sweep lets go
// of anyone held for a wedding that is not going on (Sweep).
//
// Without SeverActions, or one older than native API 4, every call is a quiet
// no-op that says why in the log once. Thread-safe: every function takes the
// lock.
namespace SNRom::SAHold {

    // Why someone is held; bits, so a person can be held for several.
    enum Reason : std::uint32_t {
        kGoing = 1,      // on their way to the wedding
        kReception = 2,  // staying for the reception
        kWatching = 4,   // at the wedding: watching, the officiant, the betrothed
        kBrought = 8,    // a companion brought along to the wedding
        kWalking = 16,   // walking beside the player (2.8)
        kAll = 0xFFFFFFFFu,
    };

    // kDataLoaded: find SeverActions' hold. Logs what it found.
    void Resolve();

    // SA's native API version (0 without SeverActions), and whether it has
    // the hold (4 or later).
    std::uint32_t Version();
    bool          Available();

    // a_why added to a_formId's reasons, and SA told (the reason it shows
    // updated). True when SA holds them now; false without the hold, or when
    // SA refused (the player, not an NPC in memory, too many holds).
    bool Hold(std::uint32_t a_formId, std::uint32_t a_why);

    // a_why (any of the bits, kAll for every one) taken off; at the last,
    // SA releases them.
    void Release(std::uint32_t a_formId, std::uint32_t a_why);

    // THE LOAD SWEEP: after the load has let go of the wedding (Papyrus's
    // ReleaseWeddingHold), anyone still held is released unless they are
    // among a_goers, still on their way or staying for the reception; those
    // keep only those reasons.
    void Sweep(const std::vector<std::uint32_t>& a_goers);

    // How many SA holds for us now, for the dashboard.
    std::uint32_t HeldCount();

    // The co-save (Cosave.cpp dispatches to these).
    inline constexpr std::uint32_t kRecordType = 'SAHD';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
