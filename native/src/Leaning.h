#pragma once

#include <array>
#include <cstdint>
#include <string_view>

// WHAT SOMEONE ASKS ABOUT OTHER PARTNERS, WHERE NOTHING SAYS (2.8).
//
// Authoring judges one person at a time, so with a bio that is silent on it
// the model gave the likeliest single answer nearly every time: 84% of the
// strangers enrolled came out "expects the usual arrangement", and "cannot
// share at all" was never given once in 615 answers. A spread across people
// cannot come from asking about each of them alone. So it is drawn here, and
// used only when authoring answers that nothing establishes it.
//
// THE SAME PERSON ALWAYS DRAWS THE SAME: the seed is the plugin that defines
// them and their id in it, which no load order, save or re-author changes.
// Pure, so it can be tested outside the game.
namespace SNRom::Leaning {

    // Out of 100: untroubled, accepting, conventional, possessive, consuming.
    // The order of BioPlan's kExclusivityOf and of the Attachment blocks.
    inline constexpr std::array<std::uint32_t, 5> kShares{ 7, 20, 46, 20, 7 };

    static_assert(kShares[0] + kShares[1] + kShares[2] + kShares[3] + kShares[4] == 100);

    inline std::uint64_t Seed(std::string_view a_plugin, std::uint32_t a_localId) {
        std::uint64_t hash = 14695981039346656037ull;  // FNV-1a
        const auto    add = [&hash](std::uint8_t a_byte) {
            hash ^= a_byte;
            hash *= 1099511628211ull;
        };
        for (const char c : a_plugin) {
            // Windows does not keep the case of a file name to itself.
            add(static_cast<std::uint8_t>(c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c));
        }
        add(0);
        for (int shift = 0; shift < 32; shift += 8) {
            add(static_cast<std::uint8_t>(a_localId >> shift));
        }
        // splitmix64's finish: neighboring ids must not draw alike.
        hash += 0x9E3779B97F4A7C15ull;
        hash = (hash ^ (hash >> 30)) * 0xBF58476D1CE4E5B9ull;
        hash = (hash ^ (hash >> 27)) * 0x94D049BB133111EBull;
        return hash ^ (hash >> 31);
    }

    // 0..4, the place in kShares.
    inline std::int32_t Draw(std::string_view a_plugin, std::uint32_t a_localId) {
        auto at = static_cast<std::uint32_t>(Seed(a_plugin, a_localId) % 100);
        for (std::size_t i = 0; i < kShares.size(); ++i) {
            if (at < kShares[i]) {
                return static_cast<std::int32_t>(i);
            }
            at -= kShares[i];
        }
        return 2;
    }
}
