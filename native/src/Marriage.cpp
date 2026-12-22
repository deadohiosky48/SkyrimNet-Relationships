#include "Marriage.h"

#include "PCH.h"

#include "OurPlugin.h"

#include <atomic>

#include "Api.h"
#include "Divorce.h"
#include "Model.h"
#include "Rings.h"

#include <algorithm>
#include <map>
#include <mutex>
#include <set>

namespace SNRom::Marriage {

    namespace {

        // Bump when the layout below changes, and keep reading the old one.
        // 2: the rings, and the declines after the records (Build A).
        // 3 (2.5, wpm27): each no keeps the tier it was given at.
        // 4 (2.6): who is left to their own mod's marriage, after the declines.
        constexpr std::uint32_t kRecordVersion = 4;
        constexpr std::size_t   kMaxWhy = 400;
        constexpr std::uint32_t kMaxRecords = 100000;

        struct Record {
            State        state = State::kNone;
            State        previous = State::kNone;
            float        since = 0.0f;       // game day the state was entered
            float        weddingDay = 0.0f;  // game day they married; 0 never
            bool         eloped = false;
            std::int32_t officiant = 0;      // form id; 0 none or unknown
            std::string  why;
            std::int32_t ringFromPlayer = 0;  // the item the player gave them; 0 none
            float        ringFromPlayerDay = 0.0f;
            std::int32_t ringToPlayer = 0;    // the item they gave the player; 0 none
            float        ringToPlayerDay = 0.0f;
        };

        std::mutex                         g_lock;
        std::map<std::uint32_t, Record>    g_records;
        // The last no: the game day, and the bond's tier then (-1 unknown: a
        // save from before the tier was kept).
        struct Declined {
            float        day = 0.0f;
            std::int32_t tier = -1;
        };
        std::map<std::uint32_t, Declined> g_declined;  // form id -> the last no
        bool                               g_exception = false;
        std::int32_t                       g_spouses = 0;
        float                              g_cooldownDays = 3.0f;
        // Left to their own mod's marriage (Elsewhere): form ids.
        std::set<std::uint32_t>            g_elsewhere;
        // What NoteOutsideMarriages writes, and reads back.
        constexpr std::string_view         kOutside = "married outside Relationships";

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }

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

        // The steps a marriage can take of itself (STANDALONE_PLAN_2.5, M1).
        // Anything else needs a_force: the developer repair, an import from
        // MARAS, a marriage another mod made.
        bool Legal(State a_from, State a_to) {
            switch (a_to) {
            case State::kEngaged:
                return a_from == State::kNone || a_from == State::kBrokenOff || a_from == State::kDivorced ||
                       a_from == State::kWidowed;
            case State::kMarried:
                return a_from == State::kEngaged || a_from == State::kSeparated;
            case State::kBrokenOff:
                return a_from == State::kEngaged;
            case State::kSeparated:
                return a_from == State::kMarried;
            case State::kDivorced:
                return a_from == State::kMarried || a_from == State::kSeparated;
            case State::kWidowed:
                return a_from == State::kEngaged || a_from == State::kMarried || a_from == State::kSeparated;
            case State::kNone:
            default:
                return false;
            }
        }

        bool Known(std::int32_t a_value) {
            return a_value >= 0 && a_value <= static_cast<std::int32_t>(State::kSeparated);
        }

        RE::TESFaction* StateFaction() {
            static auto* f = [] {
                auto* data = RE::TESDataHandler::GetSingleton();
                return data ? data->LookupForm<RE::TESFaction>(0xD70, OurPlugin()) : nullptr;
            }();
            return f;
        }

        // Main thread.
        void SyncFaction(std::int32_t a_formId, State a_state) {
            auto* faction = StateFaction();
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(a_formId));
            if (faction && actor) {
                bool elsewhere = false;
                {
                    const std::scoped_lock lock{ g_lock };
                    elsewhere = g_elsewhere.contains(static_cast<std::uint32_t>(a_formId));
                }
                // Left to their own mod: a rank no marriage action allows,
                // unless they are engaged, married or separated.
                const bool bound = a_state == State::kEngaged || a_state == State::kMarried ||
                                   a_state == State::kSeparated;
                const auto rank = elsewhere && !bound    ? kElsewhereRank :
                                  a_state == State::kNone ? -1 :
                                                            static_cast<std::int32_t>(a_state);
                actor->AddToFaction(faction, static_cast<std::int8_t>(rank));
            }
        }

        // SNRom_MarriageChanged: strArg the new state's name, numArg its
        // number, sender the person. Papyrus and other mods listen for it.
        void Announce(std::int32_t a_formId, State a_to) {
            SKSE::GetTaskInterface()->AddTask([a_formId, a_to]() {
                auto* form = RE::TESForm::LookupByID(static_cast<RE::FormID>(a_formId));
                SKSE::ModCallbackEvent event{ "SNRom_MarriageChanged", RE::BSFixedString(Name(a_to)),
                                              static_cast<float>(static_cast<std::int32_t>(a_to)), form };
                if (auto* source = SKSE::GetModCallbackEventSource()) {
                    source->SendEvent(&event);
                }
                SyncFaction(a_formId, a_to);
                Rings::UpdateSpouseHere();   // a new spouse here, or one gone
                Api::FamilyChanged();        // spouses and in-laws (API v2)
            });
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
    }

    const char* Name(State a_state) {
        switch (a_state) {
        case State::kEngaged:
            return "engaged";
        case State::kMarried:
            return "married";
        case State::kBrokenOff:
            return "broken_off";
        case State::kDivorced:
            return "divorced";
        case State::kWidowed:
            return "widowed";
        case State::kSeparated:
            return "separated";
        case State::kNone:
        default:
            return "none";
        }
    }

    State StateOf(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_records.find(static_cast<std::uint32_t>(a_formId));
        return it == g_records.end() ? State::kNone : it->second.state;
    }

    float Since(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto it = g_records.find(static_cast<std::uint32_t>(a_formId));
        return it == g_records.end() ? 0.0f : it->second.since;
    }

    bool Married(std::int32_t a_formId) {
        const auto state = StateOf(a_formId);
        return state == State::kMarried || state == State::kSeparated;
    }

    bool Engaged(std::int32_t a_formId) {
        return StateOf(a_formId) == State::kEngaged;
    }

    bool Set(std::int32_t a_formId, State a_to, std::string a_why, bool a_force, std::int32_t a_officiant,
             bool a_eloped) {
        if (a_formId == 0 || !Known(static_cast<std::int32_t>(a_to))) {
            SKSE::log::warn("Marriage: refused a state {} for {:08X}", static_cast<std::int32_t>(a_to),
                            static_cast<std::uint32_t>(a_formId));
            return false;
        }
        Truncate(a_why, kMaxWhy);
        State from = State::kNone;
        {
            const std::scoped_lock lock{ g_lock };
            auto& record = g_records[static_cast<std::uint32_t>(a_formId)];
            from = record.state;
            if (from == a_to) {
                return false;
            }
            if (!a_force && !Legal(from, a_to)) {
                SKSE::log::warn("Marriage: {:08X} cannot go from {} to {} ({}); refused",
                                static_cast<std::uint32_t>(a_formId), Name(from), Name(a_to), a_why);
                if (from == State::kNone && record.why.empty()) {
                    g_records.erase(static_cast<std::uint32_t>(a_formId));
                }
                return false;
            }
            record.previous = from;
            record.state = a_to;
            record.since = GameDay();
            record.why = a_why;
            if (a_to == State::kMarried && from != State::kSeparated) {
                // A WEDDING DAY ONLY FOR A WEDDING (2026-10-26). A forced
                // record (the MARAS import, a developer repair) is not one:
                // all fourteen of the author's imported marriages showed the
                // day of the import as their wedding, and as an anniversary.
                // A marriage made outside Relationships is dated the day it
                // was first seen, its nearest known day (2.6).
                record.weddingDay = a_force && a_why != kOutside ? 0.0f : record.since;
                record.eloped = a_eloped;
                record.officiant = a_officiant;
            }
            if (a_to == State::kNone) {
                g_records.erase(static_cast<std::uint32_t>(a_formId));
            }
            // A yes ends any wait after an earlier no.
            if (a_to == State::kEngaged) {
                g_declined.erase(static_cast<std::uint32_t>(a_formId));
            }
        }
        SKSE::log::info("Marriage: {:08X} {} -> {}{}: {}", static_cast<std::uint32_t>(a_formId), Name(from), Name(a_to),
                        a_force ? " (forced)" : "", a_why);
        if (a_to == State::kMarried && from != State::kSeparated) {
            Divorce::NewMarriage(a_formId);
        }
        Announce(a_formId, a_to);
        return true;
    }

    std::vector<std::int32_t> WithState(State a_state) {
        std::vector<std::int32_t> out;
        const std::scoped_lock    lock{ g_lock };
        for (const auto& [formId, record] : g_records) {
            if (record.state == a_state) {
                out.push_back(static_cast<std::int32_t>(formId));
            }
        }
        return out;
    }

    bool Exception() {
        const std::scoped_lock lock{ g_lock };
        return g_exception;
    }

    void SetException(bool a_granted) {
        {
            const std::scoped_lock lock{ g_lock };
            if (g_exception == a_granted) {
                return;
            }
            g_exception = a_granted;
        }
        SKSE::log::info("Marriage: more than one spouse {} (the setting)", a_granted ? "allowed" : "not allowed");
    }

    nlohmann::json Of(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_records.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_records.end()) {
            return nullptr;
        }
        const auto& r = it->second;
        return nlohmann::json{ { "state", Name(r.state) },
                               { "previous", Name(r.previous) },
                               { "since", r.since },
                               { "weddingDay", r.weddingDay },
                               { "eloped", r.eloped },
                               { "officiant", r.officiant },
                               { "why", r.why },
                               { "ringFromPlayer", r.ringFromPlayer },
                               { "ringFromPlayerDay", r.ringFromPlayerDay },
                               { "ringToPlayer", r.ringToPlayer },
                               { "ringToPlayerDay", r.ringToPlayerDay } };
    }

    bool SetRing(std::int32_t a_formId, bool a_fromPlayer, std::int32_t a_item) {
        {
            const std::scoped_lock lock{ g_lock };
            const auto             it = g_records.find(static_cast<std::uint32_t>(a_formId));
            if (it == g_records.end() || (it->second.state != State::kEngaged && it->second.state != State::kMarried &&
                                          it->second.state != State::kSeparated)) {
                SKSE::log::warn("Marriage: a ring for {:08X}, who is not engaged or married; refused",
                                static_cast<std::uint32_t>(a_formId));
                return false;
            }
            auto& r = it->second;
            (a_fromPlayer ? r.ringFromPlayer : r.ringToPlayer) = a_item;
            (a_fromPlayer ? r.ringFromPlayerDay : r.ringToPlayerDay) = a_item ? GameDay() : 0.0f;
        }
        SKSE::log::info("Marriage: {:08X} ring {} the player: item {:08X}", static_cast<std::uint32_t>(a_formId),
                        a_fromPlayer ? "from" : "to", static_cast<std::uint32_t>(a_item));
        return true;
    }

    std::int32_t Ring(std::int32_t a_formId, bool a_fromPlayer) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_records.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_records.end()) {
            return 0;
        }
        return a_fromPlayer ? it->second.ringFromPlayer : it->second.ringToPlayer;
    }

    void NoteDeclined(std::int32_t a_formId, std::int32_t a_tier) {
        const auto day = GameDay();
        bool       restarted = true;
        {
            const std::scoped_lock lock{ g_lock };
            auto&                  no = g_declined[static_cast<std::uint32_t>(a_formId)];
            // A NO REPEATED DURING THE WAIT DOES NOT RESTART IT (2026-10-23):
            // Aia Arria, asked again inside it, said what she had said, and the
            // three days began again. The first no keeps its day.
            if (no.day > 0.0f && day - no.day < g_cooldownDays) {
                restarted = false;
                if (no.tier < 0) {
                    no.tier = a_tier;
                }
            } else {
                no = Declined{ day, a_tier };
            }
        }
        SKSE::log::info("Marriage: {:08X} declined a proposal at tier {}{}", static_cast<std::uint32_t>(a_formId),
                        a_tier, restarted ? "" : " (within the wait after the last; it keeps its day)");
    }

    void ClearDeclined(std::int32_t a_formId) {
        bool had = false;
        {
            const std::scoped_lock lock{ g_lock };
            had = g_declined.erase(static_cast<std::uint32_t>(a_formId)) > 0;
        }
        if (had) {
            SKSE::log::info("Marriage: {:08X}'s last no is lifted: the bond has deepened since",
                            static_cast<std::uint32_t>(a_formId));
        }
    }

    float DaysSinceDeclined(std::int32_t a_formId) {
        const auto             day = GameDay();
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_declined.find(static_cast<std::uint32_t>(a_formId));
        return it == g_declined.end() ? -1.0f : std::max(0.0f, day - it->second.day);
    }

    void SetFacts(std::int32_t a_spouses, float a_cooldownDays) {
        const std::scoped_lock lock{ g_lock };
        g_spouses = std::max(a_spouses, 0);
        g_cooldownDays = a_cooldownDays > 0.0f ? a_cooldownDays : 3.0f;
    }

    std::int32_t Spouses() {
        const std::scoped_lock lock{ g_lock };
        return g_spouses;
    }

    bool InCooldown(std::int32_t a_formId, std::int32_t a_tierNow) {
        const auto             since = DaysSinceDeclined(a_formId);
        const std::scoped_lock lock{ g_lock };
        if (since < 0.0f || since >= g_cooldownDays) {
            return false;
        }
        // A DEEPER BOND LIFTS A NO, whenever it deepened: the tier now above
        // the tier of the no. A no from a save that kept no tier is lifted at
        // Spouse, the tier a proposal is answered at (Aia Arria's "not yet"
        // came at Tier 4, 2026-10-22).
        const auto it = g_declined.find(static_cast<std::uint32_t>(a_formId));
        const auto then = it == g_declined.end() ? -1 : it->second.tier;
        if (a_tierNow >= 0 && (then >= 0 ? a_tierNow > then : a_tierNow >= 5)) {
            return false;
        }
        return true;
    }

    namespace {
        std::atomic<bool> g_marasOwns{ false };
    }

    bool MarasInstalled() {
        // Neither can change within a session; asked once, logged once.
        static const bool installed = [] {
            auto*      data   = RE::TESDataHandler::GetSingleton();
            const bool listed = data && data->LookupModByName("TT_MARAS.esp") != nullptr;
            const bool loaded = GetModuleHandleW(L"MARAS.dll") != nullptr;
            if (listed && !loaded) {
                SKSE::log::info("Marriage: TT_MARAS.esp is listed but MARAS.dll is not loaded: a stub, so MARAS "
                                "is not installed");
            } else {
                SKSE::log::info("Marriage: MARAS is {}installed", listed && loaded ? "" : "not ");
            }
            return listed && loaded;
        }();
        return installed;
    }

    void DetectMaras() {
        g_marasOwns = MarasInstalled();
    }

    bool MarasOwns() {
        return g_marasOwns.load();
    }

    void SetMarasOwns(bool a_owns) {
        if (g_marasOwns.exchange(a_owns) != a_owns) {
            SKSE::log::info("Marriage: {}", a_owns ? "MARAS runs marriage until its marriages are imported"
                                                   : "Relationships runs marriage");
        }
    }

    bool MayMarryAnother() {
        const std::scoped_lock lock{ g_lock };
        return g_spouses == 0 || g_exception;
    }

    std::vector<std::int32_t> AllEngaged() {
        return WithState(State::kEngaged);
    }

    bool Elsewhere(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        return g_elsewhere.contains(static_cast<std::uint32_t>(a_formId));
    }

    bool SetElsewhere(std::int32_t a_formId, bool a_on, std::string& a_why) {
        if (a_formId == 0) {
            return false;
        }
        const auto id = static_cast<std::uint32_t>(a_formId);
        State      state = State::kNone;
        {
            const std::scoped_lock lock{ g_lock };
            if (g_elsewhere.contains(id) == a_on) {
                return true;
            }
            const auto it = g_records.find(id);
            state = it == g_records.end() ? State::kNone : it->second.state;
            // Ours already: a Relationships engagement, or a wedding of ours.
            const bool ours = it != g_records.end() &&
                              (state == State::kEngaged ||
                               ((state == State::kMarried || state == State::kSeparated) && it->second.why != kOutside));
            if (a_on && ours) {
                a_why = state == State::kEngaged ? "engaged" : "married";
                return false;
            }
            if (a_on) {
                g_elsewhere.insert(id);
            } else {
                g_elsewhere.erase(id);
            }
        }
        SKSE::log::info("Marriage: {:08X}'s marriage {}", id,
                        a_on ? "is left to their own mod" : "is Relationships' again");
        SKSE::GetTaskInterface()->AddTask([a_formId, state]() { SyncFaction(a_formId, state); });
        return true;
    }

    void NoteOutsideMarriages() {
        if (MarasOwns()) {
            return;   // MARAS's marriages come over by its import
        }
        auto* married = RE::TESForm::LookupByID<RE::TESFaction>(0x000C6472);   // PlayerMarriedFaction
        if (!married) {
            return;
        }
        std::size_t noted = 0;
        std::size_t ended = 0;
        for (const auto id : Model::Get().FormIds()) {
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(id));
            if (!actor || actor->IsDead()) {
                continue;
            }
            const auto formId = static_cast<std::int32_t>(id);
            const auto state = StateOf(formId);
            const bool inFaction = actor->IsInFaction(married);
            // Engaged to the player here: our own wedding is under way or
            // to come, and its record is written when it is over.
            if (inFaction && state != State::kEngaged && !Married(formId)) {
                noted += Set(formId, State::kMarried, std::string(kOutside), true, 0, false) ? 1 : 0;
            } else if (!inFaction && state == State::kMarried && Elsewhere(formId)) {
                bool outside = false;
                {
                    const std::scoped_lock lock{ g_lock };
                    const auto it = g_records.find(static_cast<std::uint32_t>(id));
                    outside = it != g_records.end() && it->second.why == kOutside;
                }
                if (outside) {
                    ended += Set(formId, State::kDivorced, "their own mod ended the marriage", true, 0, false) ? 1 : 0;
                }
            }
        }
        if (noted + ended > 0) {
            SKSE::log::info("Marriage: {} married outside Relationships recorded, {} ended by their own mod", noted,
                            ended);
        }
    }

    void SyncFactionsSoon() {
        std::vector<std::pair<std::int32_t, State>> all;
        {
            const std::scoped_lock lock{ g_lock };
            for (const auto& [formId, r] : g_records) {
                all.emplace_back(static_cast<std::int32_t>(formId), r.state);
            }
            // Left to their own mod with no record: their rank all the same.
            for (const auto formId : g_elsewhere) {
                if (!g_records.contains(formId)) {
                    all.emplace_back(static_cast<std::int32_t>(formId), State::kNone);
                }
            }
        }
        SKSE::GetTaskInterface()->AddTask([all = std::move(all)]() {
            for (const auto& [formId, state] : all) {
                SyncFaction(formId, state);
            }
            SKSE::log::info("Marriage: {} states set as SNRom_Marriage ranks", all.size());
            NoteOutsideMarriages();
        });
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Marriage: could not open the co-save record; this save keeps no marriages");
            return;
        }
        a_intfc->WriteRecordData(static_cast<std::uint8_t>(g_exception ? 1 : 0));
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_records.size()));
        for (const auto& [formId, r] : g_records) {
            a_intfc->WriteRecordData(formId);
            a_intfc->WriteRecordData(static_cast<std::int32_t>(r.state));
            a_intfc->WriteRecordData(static_cast<std::int32_t>(r.previous));
            a_intfc->WriteRecordData(r.since);
            a_intfc->WriteRecordData(r.weddingDay);
            a_intfc->WriteRecordData(static_cast<std::uint8_t>(r.eloped ? 1 : 0));
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(r.officiant));
            WriteString(a_intfc, r.why);
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(r.ringFromPlayer));
            a_intfc->WriteRecordData(r.ringFromPlayerDay);
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(r.ringToPlayer));
            a_intfc->WriteRecordData(r.ringToPlayerDay);
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_declined.size()));
        for (const auto& [formId, no] : g_declined) {
            a_intfc->WriteRecordData(formId);
            a_intfc->WriteRecordData(no.day);
            a_intfc->WriteRecordData(no.tier);
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_elsewhere.size()));
        for (const auto formId : g_elsewhere) {
            a_intfc->WriteRecordData(formId);
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        if (a_version < 1 || a_version > kRecordVersion) {
            SKSE::log::warn("Marriage: co-save record version {} is not one this DLL reads; skipped", a_version);
            return;
        }
        auto damaged = [&]() {
            SKSE::log::error("Marriage: the co-save record is damaged; this save's marriages are empty");
            g_records.clear();
            g_declined.clear();
        };
        // An item or person from a plugin that is gone is simply not there.
        auto resolve = [&](std::uint32_t a_saved) -> std::int32_t {
            RE::FormID now = 0;
            return a_saved && a_intfc->ResolveFormID(a_saved, now) ? static_cast<std::int32_t>(now) : 0;
        };
        std::uint8_t  exception = 0;
        std::uint32_t count = 0;
        if (a_intfc->ReadRecordData(exception) != sizeof(exception) ||
            a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxRecords) {
            return damaged();
        }
        // THE SETTING DECIDES (2.5; the author, 2026-11-04): Mara's exception
        // is the plugin setting marriagePolygamy until a quest earns it, so
        // what a save recorded is read past, not used.
        std::size_t dropped = 0;
        std::size_t repaired = 0;
        for (std::uint32_t i = 0; i < count; ++i) {
            std::uint32_t savedId = 0;
            std::int32_t  state = 0;
            std::int32_t  previous = 0;
            std::uint8_t  eloped = 0;
            std::uint32_t officiant = 0;
            Record        r;
            if (a_intfc->ReadRecordData(savedId) != sizeof(savedId) ||
                a_intfc->ReadRecordData(state) != sizeof(state) ||
                a_intfc->ReadRecordData(previous) != sizeof(previous) ||
                a_intfc->ReadRecordData(r.since) != sizeof(r.since) ||
                a_intfc->ReadRecordData(r.weddingDay) != sizeof(r.weddingDay) ||
                a_intfc->ReadRecordData(eloped) != sizeof(eloped) ||
                a_intfc->ReadRecordData(officiant) != sizeof(officiant) || !ReadString(a_intfc, r.why) ||
                !Known(state) || !Known(previous)) {
                return damaged();
            }
            if (a_version >= 2) {
                std::uint32_t fromPlayer = 0;
                std::uint32_t toPlayer = 0;
                if (a_intfc->ReadRecordData(fromPlayer) != sizeof(fromPlayer) ||
                    a_intfc->ReadRecordData(r.ringFromPlayerDay) != sizeof(r.ringFromPlayerDay) ||
                    a_intfc->ReadRecordData(toPlayer) != sizeof(toPlayer) ||
                    a_intfc->ReadRecordData(r.ringToPlayerDay) != sizeof(r.ringToPlayerDay)) {
                    return damaged();
                }
                r.ringFromPlayer = resolve(fromPlayer);
                r.ringToPlayer = resolve(toPlayer);
            }
            // Records the MARAS import made before 2.5 wpm41 carry the day of
            // the import as their wedding day: unknown, as it always was. Only
            // that day, so a wedding day given since survives the next load.
            if (r.why.starts_with("imported from MARAS") && r.weddingDay > 0.0f && r.weddingDay == r.since) {
                r.weddingDay = 0.0f;
                ++repaired;
            }
            r.state = static_cast<State>(state);
            r.previous = static_cast<State>(previous);
            r.eloped = eloped == 1;
            // An officiant from a plugin that is gone is simply unknown.
            RE::FormID officiantNow = 0;
            r.officiant = officiant && a_intfc->ResolveFormID(officiant, officiantNow)
                              ? static_cast<std::int32_t>(officiantNow)
                              : 0;
            RE::FormID now = 0;
            if (!a_intfc->ResolveFormID(savedId, now)) {
                ++dropped;
                continue;
            }
            g_records[now] = std::move(r);
        }
        if (a_version >= 2) {
            std::uint32_t declines = 0;
            if (a_intfc->ReadRecordData(declines) != sizeof(declines) || declines > kMaxRecords) {
                return damaged();
            }
            for (std::uint32_t i = 0; i < declines; ++i) {
                std::uint32_t savedId = 0;
                Declined      no;
                if (a_intfc->ReadRecordData(savedId) != sizeof(savedId) ||
                    a_intfc->ReadRecordData(no.day) != sizeof(no.day)) {
                    return damaged();
                }
                if (a_version >= 3 && a_intfc->ReadRecordData(no.tier) != sizeof(no.tier)) {
                    return damaged();
                }
                if (const auto now = resolve(savedId)) {
                    g_declined[static_cast<std::uint32_t>(now)] = no;
                }
            }
        }
        if (a_version >= 4) {
            std::uint32_t elsewhere = 0;
            if (a_intfc->ReadRecordData(elsewhere) != sizeof(elsewhere) || elsewhere > kMaxRecords) {
                return damaged();
            }
            for (std::uint32_t i = 0; i < elsewhere; ++i) {
                std::uint32_t savedId = 0;
                if (a_intfc->ReadRecordData(savedId) != sizeof(savedId)) {
                    return damaged();
                }
                if (const auto now = resolve(savedId)) {
                    g_elsewhere.insert(static_cast<std::uint32_t>(now));
                }
            }
        }
        SKSE::log::info("Marriage: {} records loaded from the save ({} dropped, their plugin gone); more than one "
                        "spouse {} (the setting)",
                        g_records.size(), dropped, g_exception ? "allowed" : "not allowed");
        if (repaired > 0) {
            SKSE::log::info("Marriage: {} imported marriages lose the import's day as their wedding day (unknown)",
                            repaired);
        }
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_records.clear();
        g_declined.clear();
        g_elsewhere.clear();
        g_spouses = 0;
    }
}
