#pragma once

#include <algorithm>
#include <string>
#include <string_view>
#include <vector>

// IS THIS SPOUSE THE ONE WHO WAS NAMED (2.8, wpm157). A petition names whose
// marriage it is about, and a wrong yes puts the wrong marriage before a
// judge: whole words only, so "Fralia Gray-Mane" is not Olfina Gray-Mane,
// and "Ysolda's husband" is not Ysolda. Titles are passed over, so "Jarl
// Laila" is Laila Law-Giver. No game calls, so it can be tried outside it.
namespace SNRom::SpouseName {

    // The words of a name, in lower case, without titles. An apostrophe or a
    // hyphen is part of its word. Letters beyond ASCII are kept as they are.
    inline std::vector<std::string> Words(std::string_view a_text) {
        static constexpr std::string_view kPassedOver[]{ "the", "jarl", "thane", "lady", "lord", "priest",
                                                         "priestess", "housecarl", "captain", "steward", "legate" };
        std::vector<std::string> out;
        std::string              word;
        const auto               done = [&] {
            if (!word.empty() && std::ranges::find(kPassedOver, std::string_view{ word }) == std::end(kPassedOver)) {
                out.push_back(word);
            }
            word.clear();
        };
        for (const char c : a_text) {
            const auto u = static_cast<unsigned char>(c);
            if (u >= 'A' && u <= 'Z') {
                word += static_cast<char>(u - 'A' + 'a');
            } else if ((u >= 'a' && u <= 'z') || (u >= '0' && u <= '9') || u >= 0x80 || u == '\'' || u == '-') {
                word += c;
            } else {
                done();
            }
        }
        done();
        return out;
    }

    // Chinese, Japanese and Korean put no spaces between words.
    inline bool Unspaced(std::string_view a_text) {
        return std::ranges::any_of(a_text, [](char c) {
            const auto u = static_cast<unsigned char>(c);
            return u >= 0xE3 && u <= 0xED;
        });
    }

    // a_said names a_name: one holds all the words of the other, together and
    // in order ("Elisif", "my wife Ysolda").
    inline bool Names(std::string_view a_said, std::string_view a_name) {
        const auto said = Words(a_said);
        const auto name = Words(a_name);
        if (said.empty() || name.empty()) {
            return false;
        }
        const auto& longer = said.size() >= name.size() ? said : name;
        const auto& shorter = said.size() >= name.size() ? name : said;
        if (!std::ranges::search(longer, shorter).empty()) {
            return true;
        }
        return Unspaced(a_said) && Unspaced(a_name) &&
               (a_said.find(a_name) != std::string_view::npos || a_name.find(a_said) != std::string_view::npos);
    }

    // Which of a_spouses was named: its place, or -1 when it cannot be told.
    // A name that is no spouse's is NEVER taken for the only one there is: a
    // priestess divorcing two other people would have put the player's own
    // marriage before her (seen in play, Greta and Addvar, 2027-01-01).
    // Only with no name at all is the only spouse meant.
    inline int Which(std::string_view a_said, const std::vector<std::string>& a_spouses) {
        if (std::ranges::all_of(a_said, [](char c) { return c == ' ' || c == '\t'; })) {
            return a_spouses.size() == 1 ? 0 : -1;
        }
        int found = -1;
        for (std::size_t i = 0; i < a_spouses.size(); ++i) {
            if (!Names(a_said, a_spouses[i])) {
                continue;
            }
            if (Words(a_said) == Words(a_spouses[i])) {
                return static_cast<int>(i);
            }
            found = found == -1 ? static_cast<int>(i) : -2;
        }
        return found < 0 ? -1 : found;
    }
}
