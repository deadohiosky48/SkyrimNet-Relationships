#pragma once

#include <cstdint>
#include <optional>
#include <vector>

namespace SKSE {
    class SerializationInterface;
}

// WHEN EACH BOND JOINED (2.7; the author, 2026-12-20): "We can capture it in
// game time and show it on the calendar like a joining anniversary, and also
// show in days and real-world date/time."
//
// Kept in the co-save, so loading an older save rolls it back with the bond,
// and NEVER RESET: the first join is the one kept, through an unenrolment and
// a second enrolment. Not SNRom_EnrolledAt, which UnsparkActor, EndRomance and
// the tenure backfill re-stamp to re-arm the spark's waiting period, so it
// means "tenure clock started".
//
// Bonds from before join dates were kept get an ESTIMATE once
// (SNRom_Bridge.NoteJoinDatesAbout): the earliest day anything remembers of
// them, with no real time, and marked as an estimate.
namespace SNRom::Joined {

    struct Record {
        float        day = 0.0f;        // game days, as Utility.GetCurrentGameTime
        std::int64_t real = 0;          // seconds since 1970 (UTC); 0 not known
        bool         estimated = false;  // the earliest day remembered, not the day itself
    };

    // NoteJoined: now, game day and real time. False when they had one.
    bool Note(std::int32_t a_formId);

    // NoteJoinedAbout: the earlier of a_earliestDay (0 for none) and their
    // oldest bond-history change, as an estimate. False when they had one,
    // or nothing remembers a day.
    bool NoteAbout(std::int32_t a_formId, float a_earliestDay);

    std::optional<Record> Of(std::int32_t a_formId);

    // A child grew up into another body (2.8, GrownUp.h): the day they joined
    // goes with them. False when there was none, or a_to has their own.
    bool Move(std::uint32_t a_from, std::uint32_t a_to);

    // Whole game days since they joined, by the record (an estimate counts);
    // -1 with no join date. Any thread.
    std::int32_t DaysKnown(std::int32_t a_formId);

    // THE WAIT BEFORE SOMEONE POSSESSIVE CAN BE BROUGHT ROUND (2.7, wpm124;
    // the author, 2026-12-20): a person who needs to be the only one, whose
    // player already has partners, can be persuaded to share them only from
    // Confidant AND after this many game days known. One number, read by the
    // bond prompt (get_romance.shareWait) and by the talk gate
    // (SNRom_Native.ShareWaitDays), so the two never disagree.
    inline constexpr std::int32_t kShareWaitDays = 14;

    // Everyone's, for the dates list (Dates.h, kind "joined").
    std::vector<std::pair<std::uint32_t, Record>> All();

    // The co-save (Cosave.cpp dispatches to these).
    inline constexpr std::uint32_t kRecordType = 'JOIN';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
