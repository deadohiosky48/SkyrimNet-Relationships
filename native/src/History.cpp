#include "History.h"

#include "PCH.h"

#include <deque>
#include <mutex>
#include <unordered_map>

namespace SNRom::History {

    namespace {

        // The co-save record (Cosave.cpp owns the callbacks and the unique id).
        // Bump kRecordVersion when the layout below changes, and keep reading
        // the old one.
        constexpr std::uint32_t kRecordVersion = 1;

        // Generous bounds: a reason is one sentence, and the dashboard shows
        // it on one line or a short paragraph. Also what a damaged co-save is
        // refused at, rather than allocated.
        constexpr std::size_t kMaxKind = 32;
        constexpr std::size_t kMaxReason = 600;
        constexpr std::uint32_t kMaxBonds = 100000;

        struct Entry {
            float        day = 0.0f;  // game days, as Utility.GetCurrentGameTime
            std::int32_t delta = 0;
            std::int32_t total = 0;
            std::string  kind;
            std::string  reason;
        };

        std::mutex                                                g_lock;
        std::unordered_map<std::uint32_t, std::deque<Entry>> g_bonds;  // newest at the front

        // Cut at a byte limit without splitting a UTF-8 sequence: back up over
        // continuation bytes (10xxxxxx) to the start of the character.
        void Truncate(std::string& a_text, std::size_t a_max) {
            if (a_text.size() <= a_max) {
                return;
            }
            std::size_t cut = a_max;
            while (cut > 0 && (static_cast<unsigned char>(a_text[cut]) & 0xC0) == 0x80) {
                --cut;
            }
            a_text.resize(cut);
        }

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }

        // About 70 minutes of game time: 3.6 real minutes at the game's own
        // time scale, 7 at half of it.
        constexpr float kSameDays = 0.05f;

        // How alike two reasons must be to be one moment. Measured on 1,921
        // pairs from play (2026-12-30): of 47 pairs of moments marked this
        // close together, the different ones reached 0.53; the same thing told
        // again began at about 0.6.
        constexpr float kSameText = 0.62f;

        // Each two neighbouring letters of a text, sorted. Letters and not
        // words, so that it holds in every language, spaces or none; spaces,
        // punctuation and ASCII case do not count.
        std::vector<std::uint64_t> Pairs(const std::string& a_text) {
            std::vector<std::uint64_t> out;
            std::uint32_t              last = 0;
            for (std::size_t i = 0; i < a_text.size();) {
                const auto    lead = static_cast<unsigned char>(a_text[i]);
                std::size_t   length = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1;
                std::uint32_t letter = 0;
                for (std::size_t j = 0; j < length && i + j < a_text.size(); ++j) {
                    letter = (letter << 8) | static_cast<unsigned char>(a_text[i + j]);
                }
                i += length;
                if (letter < 0x80) {
                    if (letter >= 'A' && letter <= 'Z') {
                        letter += 'a' - 'A';
                    }
                    if (!((letter >= 'a' && letter <= 'z') || (letter >= '0' && letter <= '9'))) {
                        continue;
                    }
                }
                if (last != 0) {
                    out.push_back((static_cast<std::uint64_t>(last) << 32) | letter);
                }
                last = letter;
            }
            std::ranges::sort(out);
            return out;
        }

        // 0 nothing in common, 1 the same: the share of letter pairs both have.
        float Alike(const std::string& a_one, const std::string& a_other) {
            const auto one = Pairs(a_one);
            const auto other = Pairs(a_other);
            if (one.empty() || other.empty()) {
                return 0.0f;
            }
            std::vector<std::uint64_t> both;
            std::ranges::set_intersection(one, other, std::back_inserter(both));
            return 2.0f * static_cast<float>(both.size()) / static_cast<float>(one.size() + other.size());
        }

        // The newest change from a_first on that tells of the same thing, moved
        // the same way and is recent enough; the size when there is none. Call
        // with the lock held.
        std::size_t FindSame(const std::deque<Entry>& a_entries, std::size_t a_first, const std::string& a_reason,
                             std::int32_t a_delta) {
            const float now = GameDay();
            for (std::size_t i = a_first; i < a_entries.size(); ++i) {
                const auto& e = a_entries[i];
                const float ago = now - e.day;
                if (ago > kSameDays) {
                    break;
                }
                if (ago < 0.0f || e.delta == 0 || (e.delta > 0) != (a_delta > 0) ||
                    (e.kind != "moment" && e.kind != "talk" && e.kind != "withheld")) {
                    continue;
                }
                if (Alike(e.reason, a_reason) >= kSameText) {
                    return i;
                }
            }
            return a_entries.size();
        }

        bool WriteString(SKSE::SerializationInterface* a_intfc, const std::string& a_text) {
            const auto length = static_cast<std::uint16_t>(a_text.size());
            return a_intfc->WriteRecordData(length) &&
                   (length == 0 || a_intfc->WriteRecordData(a_text.data(), length));
        }

        bool ReadString(SKSE::SerializationInterface* a_intfc, std::string& a_text) {
            std::uint16_t length = 0;
            if (a_intfc->ReadRecordData(length) != sizeof(length)) {
                return false;
            }
            a_text.resize(length);
            return length == 0 || a_intfc->ReadRecordData(a_text.data(), length) == length;
        }

        void SaveImpl(SKSE::SerializationInterface* a_intfc) {
            const std::scoped_lock lock{ g_lock };
            if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
                SKSE::log::error("History: could not open the co-save record; this save has no history");
                return;
            }
            const auto bonds = static_cast<std::uint32_t>(g_bonds.size());
            a_intfc->WriteRecordData(bonds);
            for (const auto& [formId, entries] : g_bonds) {
                a_intfc->WriteRecordData(formId);
                a_intfc->WriteRecordData(static_cast<std::uint32_t>(entries.size()));
                for (const auto& e : entries) {
                    a_intfc->WriteRecordData(e.day);
                    a_intfc->WriteRecordData(e.delta);
                    a_intfc->WriteRecordData(e.total);
                    WriteString(a_intfc, e.kind);
                    WriteString(a_intfc, e.reason);
                }
            }
        }

        // One HIST record's body; Cosave.cpp has read its header.
        void LoadImpl(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
            const std::scoped_lock lock{ g_lock };
            std::size_t kept = 0;
            std::size_t dropped = 0;
            {
                if (a_version != kRecordVersion) {
                    SKSE::log::warn("History: co-save record version {} is not one this DLL reads; skipped", a_version);
                    return;
                }
                std::uint32_t bonds = 0;
                if (a_intfc->ReadRecordData(bonds) != sizeof(bonds) || bonds > kMaxBonds) {
                    SKSE::log::error("History: the co-save record is damaged; this save's history is empty");
                    g_bonds.clear();
                    return;
                }
                for (std::uint32_t b = 0; b < bonds; ++b) {
                    std::uint32_t savedId = 0;
                    std::uint32_t count = 0;
                    if (a_intfc->ReadRecordData(savedId) != sizeof(savedId) ||
                        a_intfc->ReadRecordData(count) != sizeof(count) || count > kKeep * 4) {
                        SKSE::log::error("History: the co-save record is damaged; this save's history is empty");
                        g_bonds.clear();
                        return;
                    }
                    std::deque<Entry> entries;
                    for (std::uint32_t i = 0; i < count; ++i) {
                        Entry e;
                        if (a_intfc->ReadRecordData(e.day) != sizeof(e.day) ||
                            a_intfc->ReadRecordData(e.delta) != sizeof(e.delta) ||
                            a_intfc->ReadRecordData(e.total) != sizeof(e.total) || !ReadString(a_intfc, e.kind) ||
                            !ReadString(a_intfc, e.reason)) {
                            SKSE::log::error("History: the co-save record is damaged; this save's history is empty");
                            g_bonds.clear();
                            return;
                        }
                        entries.push_back(std::move(e));
                    }
                    // A FormID moves when the load order does; SKSE maps the
                    // saved one to today's. A plugin that is gone takes its
                    // characters' history with it.
                    RE::FormID now = 0;
                    if (!a_intfc->ResolveFormID(savedId, now)) {
                        dropped += entries.size();
                        continue;
                    }
                    while (entries.size() > kKeep) {
                        entries.pop_back();
                    }
                    kept += entries.size();
                    g_bonds[now] = std::move(entries);
                }
            }
            SKSE::log::info("History: {} changes for {} bonds loaded from the save; {} dropped, their "
                            "characters' plugin gone",
                            kept, g_bonds.size(), dropped);
        }

    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        SaveImpl(a_intfc);
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        LoadImpl(a_intfc, a_version);
    }

    // A new game, and before any load: the history belongs to the save
    // being left (design 6.4 - nothing outlives its timeline).
    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_bonds.clear();
    }

    void Record(std::int32_t a_formId, std::string a_kind, std::int32_t a_delta, std::int32_t a_total,
                std::string a_reason) {
        if (a_formId == 0) {
            return;
        }
        Truncate(a_kind, kMaxKind);
        // Papyrus keeps one copy of each string whatever its case, so "talk"
        // can arrive as "Talk" (seen in play 2026-10-01). Kinds are ASCII
        // words; the page looks them up in lower case.
        for (auto& c : a_kind) {
            if (c >= 'A' && c <= 'Z') {
                c = static_cast<char>(c - 'A' + 'a');
            }
        }
        Truncate(a_reason, kMaxReason);
        Entry e{ GameDay(), a_delta, a_total, std::move(a_kind), std::move(a_reason) };
        const std::scoped_lock lock{ g_lock };
        auto& entries = g_bonds[static_cast<std::uint32_t>(a_formId)];
        entries.push_front(std::move(e));
        while (entries.size() > kKeep) {
            entries.pop_back();
        }
    }

    bool Remove(std::int32_t a_formId, std::int32_t a_index, std::int32_t a_delta, std::int32_t a_total) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_bonds.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_bonds.end() || a_index < 0 || static_cast<std::size_t>(a_index) >= it->second.size()) {
            return false;
        }
        auto&       entries = it->second;
        const auto& e = entries[static_cast<std::size_t>(a_index)];
        if (e.delta != a_delta || e.total != a_total || e.kind == "withheld") {
            return false;
        }
        for (std::int32_t i = 0; i < a_index; ++i) {
            entries[static_cast<std::size_t>(i)].total -= a_delta;
        }
        SKSE::log::info("History: {:08X}'s change of {} ({}) removed by the player", static_cast<std::uint32_t>(a_formId),
                        a_delta, e.kind);
        entries.erase(entries.begin() + a_index);
        return true;
    }

    std::int32_t SameMoment(std::int32_t a_formId, const std::string& a_reason, std::int32_t a_delta) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_bonds.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_bonds.end() || a_delta == 0) {
            return 0;
        }
        const auto i = FindSame(it->second, 0, a_reason, a_delta);
        return i < it->second.size() ? it->second[i].delta : 0;
    }

    bool JoinMoment(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_bonds.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_bonds.end() || it->second.size() < 2) {
            return false;
        }
        auto&      entries = it->second;
        const auto rest = entries.front();
        const auto i = FindSame(entries, 1, rest.reason, rest.delta);
        // A withheld change moved no points and one that landed did: those two
        // stay apart, each true as it stands.
        if (i >= entries.size() || (entries[i].kind == "withheld") != (rest.kind == "withheld")) {
            return false;
        }
        entries[i].delta += rest.delta;
        if (rest.kind != "withheld") {
            // As if it had been the full value then: every total since is that
            // much more.
            for (std::size_t j = 1; j <= i; ++j) {
                entries[j].total += rest.delta;
            }
        }
        entries.pop_front();
        return true;
    }

    std::optional<float> Oldest(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_bonds.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_bonds.end() || it->second.empty()) {
            return std::nullopt;
        }
        float oldest = it->second.front().day;
        for (const auto& e : it->second) {
            oldest = std::min(oldest, e.day);
        }
        return oldest;
    }

    bool Move(std::uint32_t a_from, std::uint32_t a_to) {
        const std::scoped_lock lock{ g_lock };
        if (!g_bonds.contains(a_from) || g_bonds.contains(a_to)) {
            return false;
        }
        auto node = g_bonds.extract(a_from);
        node.key() = a_to;
        g_bonds.insert(std::move(node));
        return true;
    }

    std::string AlreadyWeighed(std::int32_t a_formId) {
        constexpr float       kDays = 3.0f;
        constexpr std::size_t kMost = 5;
        auto                  out = nlohmann::json::array();
        const float           now = GameDay();
        const std::scoped_lock lock{ g_lock };
        if (const auto it = g_bonds.find(static_cast<std::uint32_t>(a_formId)); it != g_bonds.end()) {
            for (const auto& e : it->second) {
                const float ago = now - e.day;
                if (out.size() >= kMost || ago > kDays) {
                    break;
                }
                if (ago < 0.0f || e.reason.empty() || (e.kind != "talk" && e.kind != "moment")) {
                    continue;
                }
                const auto days = static_cast<int>(ago + 0.5f);
                out.push_back({ { "what", e.reason },
                                { "when", days == 0 ? std::string("within the last half day") :
                                          days == 1 ? std::string("about a day ago") : std::format("about {} days ago", days) } });
            }
        }
        return out.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
    }

    nlohmann::json Recent(std::int32_t a_formId) {
        auto out = nlohmann::json::array();
        const std::scoped_lock lock{ g_lock };
        const auto it = g_bonds.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_bonds.end()) {
            return out;
        }
        for (const auto& e : it->second) {
            out.push_back({ { "day", e.day },
                            { "delta", e.delta },
                            { "total", e.total },
                            { "kind", e.kind },
                            { "reason", e.reason } });
        }
        return out;
    }

}
