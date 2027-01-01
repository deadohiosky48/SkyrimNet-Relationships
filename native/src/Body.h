#pragma once

#include <cstdint>
#include <string>

namespace RE {
    class Actor;
}
namespace SKSE {
    class SerializationInterface;
}

// A GROWN CHILD'S OWN CLASS AND FIGHTING STYLE (2.8, U5's proof, P3). Kinship
// makes every grown child the same middling fighter: class Citizen, level 10,
// no fighting style. Each has a body record of their own (SNKin_GrownSlot000
// to 255), so both can be set for one person.
//
// PLUGIN RECORDS ARE NOT IN A SAVE, so what was set is kept in the co-save and
// put back as the save loads, before they are drawn; and undone when the save
// is left, or the next one would inherit it.
//
// ONLY KINSHIP'S GROWN BODIES. Any other base record may be shared, or belong
// to somebody.
namespace SNRom::Body {

    // One of Kinship's grown bodies.
    bool Ours(RE::Actor* a_actor);

    // A class and a fighting style (0 for none); false when it is not one of
    // Kinship's bodies, or either form is not what it should be. Main thread.
    bool Set(RE::Actor* a_actor, std::uint32_t a_class, std::uint32_t a_style);

    // Back to what the plugin says. Main thread.
    void Clear(RE::Actor* a_actor);

    // Their class, style, level and every skill, base and current, for the
    // log. Main thread.
    std::string Describe(RE::Actor* a_actor);

    inline constexpr std::uint32_t kRecordType = 'BODY';
    void Save(SKSE::SerializationInterface* a_intfc);
    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version);
    void Revert();
}
