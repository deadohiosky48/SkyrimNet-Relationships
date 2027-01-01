#pragma once

#include <cstdint>
#include <string>

namespace SKSE {
    class SerializationInterface;
}

// UPBRINGING (2.8, U1 and U2): who each of the player's children is, and what
// each stretch of their childhood did to them.
//
// THEIR NATURE is written once, the first time a child is seen as a toddler or
// older, and never changed: what they were always like, and how they take to
// other people's influence. HOW THEY TAKE TO IT, and two leanings nobody gave
// them, ARE DRAWN HERE and not by the model: asked to vary them, a model gives
// every child the same middling answer. The words are the model's.
//
// CHAPTERS are only ever added to: one at the end of each life stage, always,
// and about every 30 game days through the long child stage when there is
// something to tell. Prose that is rewritten loses the years; this does not.
//
// By Kinship's record id, which a child keeps for life, so nothing here
// depends on enrollment or moves when they get an adult body. In the co-save,
// so an older save rewinds a childhood with the rest.
//
// NOBODY ALREADY GROWN IS TOUCHED (the author, 2026-12-23): a child first seen
// as an adult is never given a nature or a chapter.
//
// The calls are SkyrimNet's custom prompts (snrom_child_nature,
// snrom_child_chapter), sent and read here; Papyrus only says when, from its
// housekeeping, and which model and language. One at a time.
namespace SNRom::Upbringing {

    // kDataLoaded: SkyrimNet's prompt call.
    void Register();

    // Housekeeping, about every two game hours: up to three of whatever is
    // due. Main thread.
    void Tick(std::string a_variant, std::string a_language);

    // A family event of Kinship's (Api.cpp's sink). Main thread.
    void HeardKinship(const char* a_name, const char* a_json);

    // Kinship's record id for a reference that is one of the player's children
    // and still growing up; 0 otherwise. Any thread.
    std::int32_t RecordOf(std::uint32_t a_formId);

    // Kinship's roster read again. Main thread.
    void Refresh();

    inline constexpr std::uint32_t kRecordType = 'UPBR';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
