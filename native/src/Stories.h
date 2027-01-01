#pragma once

#include <cstdint>
#include <string>

namespace SKSE {
    class SerializationInterface;
}

// THE STORIES INTELENGINE TELLS (2.8, I4), heard from its events. Never a
// dependency: without it nothing is heard, and nothing here does anything.
//
// - Our own question waits while someone has a story with the player, or has
//   just come to offer one. "Where do we stand?" went on screen in the middle
//   of Sebione's (2026-12-31), and was answered a minute before she asked it.
// - A story's end is a moment together for whoever was in it and is there, and
//   brings their conversation check forward.
//
// The stories under way are kept in the co-save: a load repeats none of them.
namespace SNRom::Stories {

    // From Api.cpp's ModCallbackEvent sink. Any other event is ignored.
    void HeardEvent(const char* a_name, const char* a_text);

    // Why a question of ours to this person should wait, for the log; "" when
    // it need not. Main thread (IntelEngine is asked too).
    std::string WhyNoQuestion(std::uint32_t a_formId);

    inline constexpr std::uint32_t kRecordType = 'STOR';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
