#include "Together.h"

#include "PCH.h"

#include "Notices.h"
#include "OurPlugin.h"
#include "Upbringing.h"

#include <chrono>
#include <cmath>
#include <map>
#include <mutex>
#include <string_view>
#include <thread>
#include <unordered_map>

namespace SNRom::Together {

    namespace {

        // 2 added quiet and seen.
        constexpr std::uint32_t kRecordVersion = 2;
        constexpr std::uint32_t kMaxRecords = 100000;
        // Lines of one conversation are one moment in the log.
        constexpr float kLogGap = 1.0f / 24.0f;

        // How soon after the player's line one of theirs is an answer to it,
        // the time it takes to be written included.
        constexpr auto kAnswer = std::chrono::seconds{ 60 };

        // When the player last spoke. Main thread.
        std::optional<std::chrono::steady_clock::time_point> g_playerSpoke;

        std::mutex                                g_lock;
        std::unordered_map<std::uint32_t, Record> g_people;
        std::map<std::int32_t, ChildRecord>       g_children;  // by Kinship's record id

        // One look at a time: a scene start can be announced three ways.
        std::atomic_bool g_lookQueued{ false };

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }

        bool Enrolled(const RE::Actor* a_actor) {
            static RE::TESFaction* bond = nullptr;
            if (!bond) {
                if (auto* data = RE::TESDataHandler::GetSingleton()) {
                    bond = data->LookupForm<RE::TESFaction>(0xD63, OurPlugin());
                }
            }
            return bond && a_actor && a_actor->IsInFaction(bond);
        }

        // Main thread: whoever is in the player's scene, each a moment.
        void LookAtScene() {
            g_lookQueued = false;
            if (!Notices::PlayerInScene()) {
                SKSE::log::debug("Together: a scene started, but not one the player is in");
                return;
            }
            const auto with = Notices::InSceneWithPlayer();
            SKSE::log::debug("Together: the player is in a scene with {} other(s)", with.size());
            for (const auto id : with) {
                auto* form = RE::TESForm::LookupByID(id);
                SKSE::log::debug("Together:   {} ({:08X})", form ? form->GetName() : "?", id);
                Note(id, "a scene together");
            }
        }
    }

    void Note(std::uint32_t a_formId, const char* a_kind) {
        if (a_formId == 0 || a_formId == 0x14) {
            return;
        }
        auto* form = RE::TESForm::LookupByID(a_formId);
        auto* actor = form ? form->As<RE::Actor>() : nullptr;
        if (!actor) {
            return;
        }
        const auto child = Upbringing::RecordOf(a_formId);
        const bool enrolled = Enrolled(actor);
        if (!enrolled && child == 0) {
            return;
        }
        const float now = GameDay();
        const std::scoped_lock lock{ g_lock };
        if (enrolled) {
            const auto it = g_people.find(a_formId);
            const bool first = it == g_people.end();
            auto&      r = first ? g_people[a_formId] : it->second;
            // After a load of an older save the clock can be behind the stamp.
            if (first || now - r.last > kLogGap || now < r.last) {
                SKSE::log::info("Together: {} ({:08X}), {}; the last moment was {}", actor->GetDisplayFullName(),
                                a_formId, a_kind, first ? "never recorded" : std::format("{:.1f} days ago", now - r.last));
            }
            r.last = now;
        }
        if (child != 0) {
            auto&      c = g_children[child];
            const auto day = static_cast<std::int32_t>(std::floor(now));
            if (c.lastDay != day) {
                c.lastDay = day;
                ++c.days;
                SKSE::log::info("Together: your child {} (record {}), {}; {} day(s) together so far",
                                actor->GetDisplayFullName(), child, a_kind, c.days);
            }
            c.last = now;
        }
    }

    // SPOKE TO EACH OTHER. SkyrimNet's GameMaster had Frea offer a remark, and
    // it alone took her from 2.1 days without the player to none (2026-12-30).
    // Whoever it prompts often would never have missed them.
    void Said(std::uint32_t a_speaker, std::uint32_t a_target) {
        const auto now = std::chrono::steady_clock::now();
        if (a_speaker == 0x14) {
            g_playerSpoke = now;
            Note(a_target, "you spoke to them");
        } else if (a_target == 0x14 && g_playerSpoke && now - *g_playerSpoke < kAnswer) {
            Note(a_speaker, "they answered you");
        }
    }

    void Begin(std::uint32_t a_formId) {
        if (a_formId == 0) {
            return;
        }
        const Record           fresh{ GameDay() };
        const std::scoped_lock lock{ g_lock };
        g_people.try_emplace(a_formId, fresh);
    }

    void BeginAll(const std::vector<std::uint32_t>& a_formIds) {
        const Record           fresh{ GameDay() };
        std::size_t            added = 0;
        const std::scoped_lock lock{ g_lock };
        for (const auto id : a_formIds) {
            if (id != 0 && g_people.try_emplace(id, fresh).second) {
                ++added;
            }
        }
        SKSE::log::info("Together: {} people kept, {} of them starting now; {} children", g_people.size(), added,
                        g_children.size());
    }

    std::optional<Record> Of(std::uint32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_people.find(a_formId);
        return it == g_people.end() ? std::nullopt : std::optional<Record>{ it->second };
    }

    ChildRecord OfChild(std::int32_t a_record) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_children.find(a_record);
        return it == g_children.end() ? ChildRecord{} : it->second;
    }

    void Move(std::uint32_t a_from, std::uint32_t a_to) {
        const std::scoped_lock lock{ g_lock };
        if (auto node = g_people.extract(a_from); !node.empty()) {
            node.key() = a_to;
            g_people.erase(a_to);
            g_people.insert(std::move(node));
        }
    }

    void HeardEvent(const char* a_name, const char* a_text, float a_number) {
        if (!a_name) {
            return;
        }
        // Compared without case: SKSE hands over whichever spelling the game
        // met first.
        static constexpr std::array<const char*, 5> kStarts{ "ostim_thread_start", "ostim_start", "ostimnet_start",
                                                             "AnimationStart", "HookAnimationStart" };
        const bool start = std::ranges::any_of(kStarts, [&](const char* a) { return _stricmp(a, a_name) == 0; });
        if (!start) {
            return;
        }
        SKSE::log::debug("Together: heard {} (number {}): {}", a_name, a_number,
                        std::string_view(a_text ? a_text : "").substr(0, 400));
        if (g_lookQueued.exchange(true)) {
            return;
        }
        // The frameworks put people in their factions while the scene is being
        // set up, which can be after the announcement.
        std::thread([]() {
            std::this_thread::sleep_for(std::chrono::seconds(4));
            if (auto* tasks = SKSE::GetTaskInterface()) {
                tasks->AddTask([]() { LookAtScene(); });
            } else {
                g_lookQueued = false;
            }
        }).detach();
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Together: could not open the co-save record; this save keeps no moments together");
            return;
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_people.size()));
        for (const auto& [id, r] : g_people) {
            a_intfc->WriteRecordData(id);
            a_intfc->WriteRecordData(r.last);
            a_intfc->WriteRecordData(r.reached);
            a_intfc->WriteRecordData(r.refused);
            a_intfc->WriteRecordData(r.quiet);
            a_intfc->WriteRecordData(r.seen);
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_children.size()));
        for (const auto& [record, c] : g_children) {
            a_intfc->WriteRecordData(record);
            a_intfc->WriteRecordData(c.last);
            a_intfc->WriteRecordData(c.days);
            a_intfc->WriteRecordData(c.lastDay);
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        if (a_version < 1 || a_version > kRecordVersion) {
            SKSE::log::warn("Together: co-save record version {} is not one this DLL reads; skipped", a_version);
            return;
        }
        const auto damaged = []() {
            SKSE::log::error("Together: the co-save record is damaged; this save's moments together are empty");
            g_people.clear();
            g_children.clear();
        };
        std::uint32_t count = 0;
        if (a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxRecords) {
            damaged();
            return;
        }
        for (std::uint32_t i = 0; i < count; ++i) {
            std::uint32_t savedId = 0;
            Record        r;
            if (a_intfc->ReadRecordData(savedId) != sizeof(savedId) || a_intfc->ReadRecordData(r.last) != sizeof(r.last) ||
                a_intfc->ReadRecordData(r.reached) != sizeof(r.reached) ||
                a_intfc->ReadRecordData(r.refused) != sizeof(r.refused) ||
                (a_version >= 2 && (a_intfc->ReadRecordData(r.quiet) != sizeof(r.quiet) ||
                                    a_intfc->ReadRecordData(r.seen) != sizeof(r.seen)))) {
                damaged();
                return;
            }
            RE::FormID now = 0;
            if (a_intfc->ResolveFormID(savedId, now)) {
                g_people[now] = r;
            }
        }
        if (a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxRecords) {
            damaged();
            return;
        }
        for (std::uint32_t i = 0; i < count; ++i) {
            std::int32_t record = 0;
            ChildRecord  c;
            if (a_intfc->ReadRecordData(record) != sizeof(record) || a_intfc->ReadRecordData(c.last) != sizeof(c.last) ||
                a_intfc->ReadRecordData(c.days) != sizeof(c.days) ||
                a_intfc->ReadRecordData(c.lastDay) != sizeof(c.lastDay)) {
                damaged();
                return;
            }
            g_children[record] = c;
        }
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_people.clear();
        g_children.clear();
        g_playerSpoke.reset();
    }
}
