#pragma once

#include <cstdint>
#include <optional>
#include <vector>

namespace SKSE {
    class SerializationInterface;
}

// MOMENTS TOGETHER (2.8, F1): when the player and someone last had a real
// moment, kept in the co-save so an older save rolls it back.
//
// A MOMENT is the player and they spoke to each other, a scene with both of
// them in it, or a moment their character marked. A remark the player never
// answered is none, whoever had them make it. BEING NEARBY IS NOT ONE: a
// companion walks behind the player all day and can still miss them.
//
// Kept for two kinds of people: anyone enrolled, by reference, and every
// child Kinship records for the player, by Kinship's record id, enrolled or
// not. A child's reference changes when they grow up; their record does not.
namespace SNRom::Together {

    struct Record {
        float last = 0.0f;     // game day of the last moment together
        // Set by no version yet; kept as the record holds them (0 all).
        float reached = 0.0f;  // game day they last came to the player
        float refused = 0.0f;  // game day the player last said no to that
        float quiet = 0.0f;    // they let the moment go until this game day
        float seen = 0.0f;     // game day they were last near the player
    };

    struct ChildRecord {
        float        last = 0.0f;   // game day of the last moment; 0 none yet
        std::int32_t days = 0;      // days on which there was at least one
        std::int32_t lastDay = -1;  // the last day counted
    };

    // A moment with a_formId, now. a_kind is for the log. Ignored for anyone
    // neither enrolled nor the player's child. Main thread (factions).
    void Note(std::uint32_t a_formId, const char* a_kind);

    // A line was said, one of the two being the player (0x14; a_target 0 when
    // the player spoke to nobody in particular). The player's is a moment with
    // whom it was said to; theirs only as an answer, soon after the player
    // spoke. Main thread.
    void Said(std::uint32_t a_speaker, std::uint32_t a_target);

    // A new enrollment, or a bond from before this was kept: the clock starts
    // now, so nobody arrives already missing the player. Nothing for someone
    // who has a record. Any thread.
    void Begin(std::uint32_t a_formId);
    void BeginAll(const std::vector<std::uint32_t>& a_formIds);

    std::optional<Record> Of(std::uint32_t a_formId);

    ChildRecord OfChild(std::int32_t a_record);

    // A child grew up into another body (GrownUp.h).
    void Move(std::uint32_t a_from, std::uint32_t a_to);

    // THE SCENE FRAMEWORKS' EVENTS. OStim and SexLab announce a scene's start;
    // a moment later its people are read (Notices::InSceneWithPlayer). Any
    // other event is ignored. From Api.cpp's ModCallbackEvent sink.
    void HeardEvent(const char* a_name, const char* a_text, float a_number);

    inline constexpr std::uint32_t kRecordType = 'TOGE';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
