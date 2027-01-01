#pragma once

#include <cstdint>
#include <optional>
#include <string>

#include <nlohmann/json.hpp>

namespace SKSE {
    class SerializationInterface;
}

// What moved each bond, and why: the last few changes to a bond's depth, kept
// in the save itself (the SKSE co-save), so loading an older save rolls the
// history back along with the points it explains.
//
// WHY HERE AND NOT IN PAPYRUS. StorageUtil strings did not survive a reload in
// 1.x (the WHY bug), the ledger file never rolls back, and neither is per
// actor. The co-save is all three, and Papyrus feeds it with one native call
// from SNRom_Bridge.ApplyDepth, the one place a bond's depth changes - which
// needs no frame, because it touches nothing of the game's.
//
// THE DASHBOARD READS IT DIRECTLY when it builds a snapshot (Model.cpp), so no
// refresh has to carry it: the roster shows each bond's newest change and the
// detail view the rest.
namespace SNRom::History {

    // How many changes are kept per bond. The detail view shows them all; the
    // roster, the newest.
    inline constexpr std::size_t kKeep = 12;

    // From the RecordChange native (SNRom_Native.psc), on a VM thread. a_kind
    // is SNRom_Bridge's word for what happened ("moment", "talk", "seed",
    // "withheld"...), a_delta the change and a_total the points after it. The
    // game time is read here.
    void Record(std::int32_t a_formId, std::string a_kind, std::int32_t a_delta, std::int32_t a_total,
                std::string a_reason);

    // The bond's changes as the snapshot carries them, newest first. Empty for
    // a bond with none.
    nlohmann::json Recent(std::int32_t a_formId);

    // WHAT TALK HAS LATELY BEEN PAID FOR (2.8), as a JSON array of { what,
    // when }, newest first: conversations and marked moments of the last three
    // game days, five at most. For the talk judge: a diary written afterwards
    // tells an evening again, and it was paid twice (2026-12-29).
    std::string AlreadyWeighed(std::int32_t a_formId);

    // ONE MOMENT COUNTS ONCE (2.8). A character may answer the same words
    // twice, and mark them both times: seen in play 2026-12-30, 45 points and
    // then 65 for one sentence, 16 seconds apart. SkyrimNet writes the second
    // reason with the first in front of it, so it comes back nearly word for
    // word. What was already given for a_reason in the last kSameDays, in the
    // direction of a_delta, or 0 when this is something new.
    std::int32_t SameMoment(std::int32_t a_formId, const std::string& a_reason, std::int32_t a_delta);

    // After the rest of such a moment was paid: its newest change goes into
    // the first one's, so the history says it once, at the full value. False
    // when the newest is no retelling of a change of its own kind.
    bool JoinMoment(std::int32_t a_formId);

    // UNDO ONE CHANGE (the author, 2026-10-25). The player deleted the
    // SkyrimNet events of an accident (a shout that hurt Illdi) to undo it,
    // and the bond's history still held what it cost. Removes the change at
    // a_index (0 = newest) when it is still the one the page showed, its
    // delta and total as given; the newer changes' totals lose its delta.
    // False when it is not there or not that change, or is a "withheld"
    // change, which moved no points (banked ones are released by an answer,
    // not here). The points themselves are SNRom_Bridge.UndoChange's.
    bool Remove(std::int32_t a_formId, std::int32_t a_index, std::int32_t a_delta, std::int32_t a_total);

    // The game day of the bond's oldest kept change, for an estimated join
    // date (Joined.h); nothing for a bond with none.
    std::optional<float> Oldest(std::int32_t a_formId);

    // A child grew up into another body (2.8, GrownUp.h): their changes go
    // with them. False when there were none, or a_to has its own.
    bool Move(std::uint32_t a_from, std::uint32_t a_to);

    // The co-save (Cosave.cpp dispatches to these). Load reads one record's
    // body after its header; Revert empties the history.
    inline constexpr std::uint32_t kRecordType = 'HIST';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
