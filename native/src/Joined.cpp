#include "Joined.h"

#include "PCH.h"

#include "History.h"

#include <ctime>
#include <mutex>
#include <unordered_map>

namespace SNRom::Joined {

    namespace {

        // Bump when the layout below changes, and keep reading the old one.
        constexpr std::uint32_t kRecordVersion = 1;
        constexpr std::uint32_t kMaxBonds = 100000;

        std::mutex                                g_lock;
        std::unordered_map<std::uint32_t, Record> g_joined;

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }
    }

    bool Note(std::int32_t a_formId) {
        if (a_formId == 0) {
            return false;
        }
        const Record record{ GameDay(), static_cast<std::int64_t>(std::time(nullptr)), false };
        const std::scoped_lock lock{ g_lock };
        const bool added = g_joined.try_emplace(static_cast<std::uint32_t>(a_formId), record).second;
        if (added) {
            SKSE::log::info("Joined: {:08X} on game day {:.3f}", static_cast<std::uint32_t>(a_formId), record.day);
        }
        return added;
    }

    bool NoteAbout(std::int32_t a_formId, float a_earliestDay) {
        if (a_formId == 0) {
            return false;
        }
        {
            const std::scoped_lock lock{ g_lock };
            if (g_joined.contains(static_cast<std::uint32_t>(a_formId))) {
                return false;
            }
        }
        // History has its own lock; asked outside ours.
        float day = a_earliestDay > 0.0f ? a_earliestDay : 0.0f;
        if (const auto oldest = History::Oldest(a_formId); oldest && *oldest > 0.0f) {
            day = day > 0.0f ? std::min(day, *oldest) : *oldest;
        }
        if (day <= 0.0f) {
            SKSE::log::info("Joined: {:08X} has no day anything remembers; left without a join date",
                            static_cast<std::uint32_t>(a_formId));
            return false;
        }
        const std::scoped_lock lock{ g_lock };
        const bool added = g_joined.try_emplace(static_cast<std::uint32_t>(a_formId), Record{ day, 0, true }).second;
        if (added) {
            SKSE::log::info("Joined: {:08X} about game day {:.3f} (estimated; given {:.3f})",
                            static_cast<std::uint32_t>(a_formId), day, a_earliestDay);
        }
        return added;
    }

    std::optional<Record> Of(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_joined.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_joined.end()) {
            return std::nullopt;
        }
        return it->second;
    }

    bool Move(std::uint32_t a_from, std::uint32_t a_to) {
        const std::scoped_lock lock{ g_lock };
        if (!g_joined.contains(a_from) || g_joined.contains(a_to)) {
            return false;
        }
        auto node = g_joined.extract(a_from);
        node.key() = a_to;
        g_joined.insert(std::move(node));
        return true;
    }

    std::int32_t DaysKnown(std::int32_t a_formId) {
        const auto record = Of(a_formId);
        if (!record) {
            return -1;
        }
        const auto days = GameDay() - record->day;
        return days > 0.0f ? static_cast<std::int32_t>(days) : 0;
    }

    std::vector<std::pair<std::uint32_t, Record>> All() {
        const std::scoped_lock lock{ g_lock };
        return { g_joined.begin(), g_joined.end() };
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Joined: could not open the co-save record; this save keeps no join dates");
            return;
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_joined.size()));
        for (const auto& [formId, r] : g_joined) {
            a_intfc->WriteRecordData(formId);
            a_intfc->WriteRecordData(r.day);
            a_intfc->WriteRecordData(r.real);
            a_intfc->WriteRecordData(static_cast<std::uint8_t>(r.estimated ? 1 : 0));
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        if (a_version != kRecordVersion) {
            SKSE::log::warn("Joined: co-save record version {} is not one this DLL reads; skipped", a_version);
            return;
        }
        std::uint32_t count = 0;
        if (a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxBonds) {
            SKSE::log::error("Joined: the co-save record is damaged; this save's join dates are empty");
            return;
        }
        std::size_t dropped = 0;
        for (std::uint32_t i = 0; i < count; ++i) {
            std::uint32_t savedId = 0;
            Record        r;
            std::uint8_t  estimated = 0;
            if (a_intfc->ReadRecordData(savedId) != sizeof(savedId) ||
                a_intfc->ReadRecordData(r.day) != sizeof(r.day) ||
                a_intfc->ReadRecordData(r.real) != sizeof(r.real) ||
                a_intfc->ReadRecordData(estimated) != sizeof(estimated)) {
                SKSE::log::error("Joined: the co-save record is damaged; this save's join dates are empty");
                g_joined.clear();
                return;
            }
            r.estimated = estimated != 0;
            // A FormID moves when the load order does; SKSE maps the saved one
            // to today's. A plugin that is gone takes its characters with it.
            RE::FormID now = 0;
            if (!a_intfc->ResolveFormID(savedId, now)) {
                ++dropped;
                continue;
            }
            g_joined[now] = r;
        }
        SKSE::log::info("Joined: {} join dates loaded from the save; {} dropped, their characters' plugin gone",
                        g_joined.size(), dropped);
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_joined.clear();
    }
}
