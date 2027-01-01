#pragma once

#include <nlohmann/json.hpp>

#include <algorithm>
#include <array>
#include <cstdint>
#include <map>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

// WHICH STORIES ARE UNDER WAY, AND WHOSE (2.8). The reckoning only: no game
// calls, so it can be tried outside the game. Stories.cpp gives it what
// IntelEngine announces and the day it is.
namespace SNRom::Stories {

    class Book {
    public:
        using Id = std::uint32_t;

        // Nothing heard of a story for this many game days: it no longer holds
        // a question back. An ending can go unheard (IntelEngine taken out).
        static constexpr float kForgotten = 3.0f;
        // Someone who just came to the player with something of their own: they
        // are offering it, and no story has begun until it is taken on.
        static constexpr float kArrived = 1.0f / 24.0f;
        // The last words of a story, before a question of ours.
        static constexpr float kAfter = 0.25f / 24.0f;

        struct Part {
            Id          actor = 0;
            std::string role;
        };

        struct Story {
            std::string     kind;
            std::vector<Id> cast;          // without the player
            float           heard = 0.0f;  // game day of the last word of it
        };

        struct Ended {
            std::string       id;
            std::string       kind;
            std::string       outcome;
            bool              played = false;  // the player saw it through, well or badly
            std::vector<Part> cast;            // without the player
        };

        // IntelEngine_Story. True, and a_ended filled in, when a story ended.
        bool HeardStory(const char* a_text, float a_day, Ended& a_ended) {
            const auto j = Read(a_text);
            const auto id = Text(j, "id");
            const auto phase = Text(j, "phase");
            if (id.empty() || phase.empty()) {
                return false;
            }
            std::vector<Part> cast;
            if (const auto it = j.find("cast"); it != j.end() && it->is_array()) {
                for (const auto& one : *it) {
                    const Part part{ Number(one, "actor"), Text(one, "role") };
                    if (part.actor != 0 && part.actor != 0x14) {
                        cast.push_back(part);
                    }
                }
            }
            if (phase == "ended") {
                _stories.erase(id);
                const auto outcome = Text(j, "outcome");
                const bool played = std::ranges::any_of(kPlayed, [&](std::string_view a) { return a == outcome; });
                for (const auto& part : cast) {
                    // Over, taken up or not: whatever they came with is settled.
                    _until[part.actor] = a_day + kAfter;
                }
                a_ended = Ended{ id, Text(j, "kind"), outcome, played, std::move(cast) };
                return true;
            }
            if (phase != "started" && phase != "step") {
                return false;  // a word we do not know says nothing
            }
            auto& story = _stories[id];
            story.kind = Text(j, "kind");
            story.heard = a_day;
            story.cast.clear();
            for (const auto& part : cast) {
                story.cast.push_back(part.actor);
            }
            return false;
        }

        // IntelEngine_Approach. The person it is about, or 0.
        Id HeardApproach(const char* a_text, float a_day) {
            const auto j = Read(a_text);
            const auto actor = Number(j, "actor");
            const auto phase = Text(j, "phase");
            if (actor == 0) {
                return 0;
            }
            if (phase == "arrived") {
                _until[actor] = a_day + kArrived;
            } else if (phase == "released" || phase == "release" || phase == "expired") {
                _until.erase(actor);
            } else {
                return 0;
            }
            return actor;
        }

        // Why a question of ours to a_actor should wait; "" when nothing is in
        // its way.
        std::string Why(Id a_actor, float a_day) const {
            for (const auto& [id, story] : _stories) {
                // a_day before heard: an older save than the one it was heard in.
                if (a_day >= story.heard - 0.01f && a_day - story.heard < kForgotten &&
                    std::ranges::find(story.cast, a_actor) != story.cast.end()) {
                    return "a story of theirs is under way (" + story.kind + ", " + id + ")";
                }
            }
            if (const auto it = _until.find(a_actor); it != _until.end() && a_day < it->second &&
                                                      it->second - a_day <= kArrived + 0.001f) {
                return "they have just come with something of their own, or just finished it";
            }
            return {};
        }

        const std::map<std::string, Story>& All() const { return _stories; }
        void Put(const std::string& a_id, Story a_story) { _stories[a_id] = std::move(a_story); }
        void Clear() {
            _stories.clear();
            _until.clear();
        }

        // The roles that are the player's company in a story. A tale names its
        // own roles, so there everybody who has a part counts.
        static bool Company(const std::string& a_kind, const std::string& a_role) {
            static constexpr std::array<std::string_view, 4> kWith{ "asker", "ally", "companion", "visitor" };
            return a_kind == "tale" || std::ranges::any_of(kWith, [&](std::string_view a) { return a == a_role; });
        }

    private:
        // Endings of a story the player took part in. Declined, ignored,
        // lapsed and the like are none.
        static constexpr std::array<std::string_view, 5> kPlayed{ "done", "settled", "kept", "failed", "wrong_accused" };

        static nlohmann::json Read(const char* a_text) {
            auto j = nlohmann::json::parse(a_text ? a_text : "", nullptr, false);
            return j.is_object() ? j : nlohmann::json::object();
        }
        static std::string Text(const nlohmann::json& a_from, const char* a_key) {
            if (!a_from.is_object()) {
                return {};
            }
            const auto it = a_from.find(a_key);
            return it != a_from.end() && it->is_string() ? it->get<std::string>() : std::string{};
        }
        static Id Number(const nlohmann::json& a_from, const char* a_key) {
            if (!a_from.is_object()) {
                return 0;
            }
            const auto it = a_from.find(a_key);
            return it != a_from.end() && it->is_number_unsigned() ? static_cast<Id>(it->get<std::uint64_t>()) : 0;
        }

        std::map<std::string, Story>  _stories;  // by IntelEngine's own id
        std::unordered_map<Id, float> _until;    // a short wait, to this game day
    };
}
