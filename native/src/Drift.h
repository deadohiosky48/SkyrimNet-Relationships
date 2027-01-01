#pragma once

#include <cstdint>
#include <vector>

// ONE PERSON, TWO IDS (2.8; the author, 2027-01-01): a modded character's id
// holds their plugin's place in the load order, so adding or removing a mod
// moves it. Ours are kept in the save, which follows; Kinship's are kept in a
// file, which may not have. What stays true is the id within the plugin. No
// game calls, so it can be tried outside the game.
namespace SNRom::Drift {

    constexpr bool Light(std::uint32_t a_id) {
        return a_id >> 24 == 0xFE;
    }

    // The id within its own plugin.
    constexpr std::uint32_t Local(std::uint32_t a_id) {
        return Light(a_id) ? a_id & 0xFFF : a_id & 0xFFFFFF;
    }

    // Can it have moved at all? Skyrim.esm is always first, and a 0xFF id
    // belongs to no plugin.
    constexpr bool CanMove(std::uint32_t a_id) {
        return a_id >> 24 != 0 && a_id >> 24 != 0xFF;
    }

    // Could these be one person's ids under two load orders? The names have
    // to agree as well; that is the caller's to check.
    constexpr bool Alike(std::uint32_t a_one, std::uint32_t a_other) {
        return a_one == a_other || (CanMove(a_one) && CanMove(a_other) && Local(a_one) == Local(a_other));
    }

    // Everywhere that person could be now: the same id within each loaded
    // plugin. A plugin made light keeps its ids only when they fit.
    inline std::vector<std::uint32_t> Places(std::uint32_t a_id, std::uint32_t a_plugins, std::uint32_t a_lightPlugins) {
        std::vector<std::uint32_t> out;
        if (!CanMove(a_id)) {
            return out;
        }
        const auto local = Local(a_id);
        for (std::uint32_t i = 1; i < a_plugins && i < 0xFE; ++i) {
            out.push_back(i << 24 | local);
        }
        for (std::uint32_t i = 0; local <= 0xFFF && i < a_lightPlugins && i < 0x1000; ++i) {
            out.push_back(0xFE000000 | i << 12 | local);
        }
        return out;
    }

    // Who a recorded id means today. a_is(id): is someone of that name there?
    // The recorded id when it is right, or when nobody, or more than one
    // person, answers to it elsewhere.
    template <class Is>
    std::uint32_t Now(std::uint32_t a_id, std::uint32_t a_plugins, std::uint32_t a_lightPlugins, const Is& a_is) {
        if (!CanMove(a_id) || a_is(a_id)) {
            return a_id;
        }
        std::uint32_t found = 0;
        for (const auto place : Places(a_id, a_plugins, a_lightPlugins)) {
            if (place != a_id && a_is(place)) {
                if (found) {
                    return a_id;
                }
                found = place;
            }
        }
        return found ? found : a_id;
    }
}
