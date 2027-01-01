#include "Stories.h"

#include "PCH.h"

#include "IntelEngine.h"
#include "StoryBook.h"
#include "Together.h"

#include <mutex>

namespace SNRom::Stories {

    namespace {

        constexpr std::uint32_t kRecordVersion = 1;
        constexpr std::uint32_t kMaxStories = 1000;
        constexpr std::uint32_t kMaxCast = 100;
        constexpr std::uint32_t kMaxText = 200;
        // There at the end of it: in the same room, or near enough outdoors.
        constexpr float kThere = 1500.0f;

        std::mutex g_lock;
        Book       g_book;
        // What each person's question was last held for, so the log has it once.
        std::unordered_map<std::uint32_t, std::string> g_said;

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }

        RE::Actor* ActorOf(std::uint32_t a_formId) {
            auto* form = a_formId ? RE::TESForm::LookupByID(a_formId) : nullptr;
            return form ? form->As<RE::Actor>() : nullptr;
        }

        std::string NameOf(std::uint32_t a_formId) {
            auto* actor = ActorOf(a_formId);
            return actor ? actor->GetDisplayFullName() : std::format("{:08X}", a_formId);
        }

        // Main thread: whoever was in it and is there now.
        void Over(const Book::Ended& a_story) {
            auto* player = RE::PlayerCharacter::GetSingleton();
            SKSE::log::info("Stories: {} ({}) ended: {}{}", a_story.id, a_story.kind,
                            a_story.outcome.empty() ? "no word how" : a_story.outcome,
                            a_story.played ? "" : ", not one the player saw through");
            if (!a_story.played || !player) {
                return;
            }
            for (const auto& part : a_story.cast) {
                auto* actor = ActorOf(part.actor);
                const char* why = !actor || actor->IsDead()                        ? "not alive"
                                  : !Book::Company(a_story.kind, part.role)        ? "not in the player's company"
                                  : !actor->Is3DLoaded() ||
                                          actor->GetPosition().GetDistance(player->GetPosition()) > kThere
                                      ? "not there at the end"
                                      : nullptr;
                SKSE::log::info("Stories:   {} ({}): {}", NameOf(part.actor), part.role,
                                why ? why : "a moment together, and their conversation check comes forward");
                if (why) {
                    continue;
                }
                // Both ask for themselves whether the person is enrolled.
                Together::Note(part.actor, "a story of theirs ended");
                SKSE::ModCallbackEvent event{ "SNRom_AssessSoon", "a story of theirs ended", 0.0f, actor };
                if (auto* source = SKSE::GetModCallbackEventSource()) {
                    source->SendEvent(&event);
                }
            }
        }

        bool WriteText(SKSE::SerializationInterface* a_intfc, const std::string& a_text) {
            const auto length = static_cast<std::uint32_t>((std::min)(a_text.size(), std::size_t{ kMaxText }));
            return a_intfc->WriteRecordData(length) && (length == 0 || a_intfc->WriteRecordData(a_text.data(), length));
        }

        bool ReadText(SKSE::SerializationInterface* a_intfc, std::string& a_text) {
            std::uint32_t length = 0;
            if (a_intfc->ReadRecordData(length) != sizeof(length) || length > kMaxText) {
                return false;
            }
            a_text.resize(length);
            return length == 0 || a_intfc->ReadRecordData(a_text.data(), length) == length;
        }
    }

    void HeardEvent(const char* a_name, const char* a_text) {
        // Compared without case: SKSE hands over whichever spelling the game
        // met first.
        const bool story = a_name && _stricmp(a_name, "IntelEngine_Story") == 0;
        const bool approach = a_name && _stricmp(a_name, "IntelEngine_Approach") == 0;
        if (!story && !approach) {
            return;
        }
        SKSE::log::debug("Stories: heard {}: {}", a_name, std::string_view(a_text ? a_text : "").substr(0, 500));
        const auto  day = GameDay();
        Book::Ended ended;
        {
            const std::scoped_lock lock{ g_lock };
            if (approach) {
                g_book.HeardApproach(a_text, day);
                return;
            }
            if (!g_book.HeardStory(a_text, day, ended)) {
                return;
            }
        }
        // Not inside another mod's announcement: ours is sent from here.
        if (auto* tasks = SKSE::GetTaskInterface()) {
            tasks->AddTask([ended = std::move(ended)]() { Over(ended); });
        }
    }

    std::string WhyNoQuestion(std::uint32_t a_formId) {
        std::string why;
        {
            const std::scoped_lock lock{ g_lock };
            why = g_book.Why(a_formId, GameDay());
        }
        if (why.empty()) {
            if (const auto doing = IntelEngine::Doing(a_formId); !doing.empty()) {
                why = "IntelEngine has them on something (" + doing + ")";
            }
        }
        const std::scoped_lock lock{ g_lock };
        auto&                  said = g_said[a_formId];
        if (said != why) {
            if (why.empty()) {
                SKSE::log::info("Stories: {}'s question need not wait any more", NameOf(a_formId));
            } else {
                SKSE::log::info("Stories: {}'s question waits: {}", NameOf(a_formId), why);
            }
            said = why;
        }
        return why;
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Stories: could not open the co-save record; this save keeps no stories under way");
            return;
        }
        const auto& all = g_book.All();
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(all.size()));
        for (const auto& [id, story] : all) {
            WriteText(a_intfc, id);
            WriteText(a_intfc, story.kind);
            a_intfc->WriteRecordData(story.heard);
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(story.cast.size()));
            for (const auto actor : story.cast) {
                a_intfc->WriteRecordData(actor);
            }
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        if (a_version != kRecordVersion) {
            SKSE::log::warn("Stories: co-save record version {} is not one this DLL reads; skipped", a_version);
            return;
        }
        const auto damaged = []() {
            SKSE::log::error("Stories: the co-save record is damaged; this save's stories under way are forgotten");
            g_book.Clear();
        };
        std::uint32_t count = 0;
        if (a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxStories) {
            damaged();
            return;
        }
        for (std::uint32_t i = 0; i < count; ++i) {
            std::string   id;
            Book::Story   story;
            std::uint32_t people = 0;
            if (!ReadText(a_intfc, id) || !ReadText(a_intfc, story.kind) ||
                a_intfc->ReadRecordData(story.heard) != sizeof(story.heard) ||
                a_intfc->ReadRecordData(people) != sizeof(people) || people > kMaxCast) {
                damaged();
                return;
            }
            for (std::uint32_t p = 0; p < people; ++p) {
                std::uint32_t savedId = 0;
                if (a_intfc->ReadRecordData(savedId) != sizeof(savedId)) {
                    damaged();
                    return;
                }
                RE::FormID now = 0;
                if (a_intfc->ResolveFormID(savedId, now)) {
                    story.cast.push_back(now);
                }
            }
            g_book.Put(id, std::move(story));
        }
        SKSE::log::info("Stories: {} under way in this save", g_book.All().size());
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_book.Clear();
        g_said.clear();
    }
}
