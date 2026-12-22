#include "Divorce.h"

#include "PCH.h"

#include "Api.h"
#include "L10n.h"
#include "Marriage.h"
#include "Officiant.h"

#include <algorithm>
#include <format>
#include <map>
#include <mutex>
#include <vector>

namespace SNRom::Divorce {

    namespace {

        // Bump when the layout below changes, and keep reading the old one.
        constexpr std::uint32_t kRecordVersion = 1;
        constexpr std::size_t   kMaxText = 400;
        constexpr std::uint32_t kMaxRecords = 100000;

        struct Matter {
            Side         separatedBy = Side::kNone;
            float        separatedDay = 0.0f;
            Side         wishBy = Side::kNone;
            float        wishDay = 0.0f;
            std::int8_t  playerConsent = -1;   // 1 yes, 0 no, -1 not given
            std::int8_t  spouseConsent = -1;
            Verdict      verdict = Verdict::kNone;
            Side         petitioner = Side::kNone;
            float        verdictDay = 0.0f;
            std::int32_t judge = 0;            // form id; 0 unknown
            float        waitUntil = 0.0f;     // game day; no petition before it
            std::string  reason;               // the judge's, one sentence
            std::string  grievance;            // the petitioner's, as heard
        };

        std::mutex                      g_lock;
        std::map<std::uint32_t, Matter> g_matters;

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }

        void Truncate(std::string& a_text) {
            if (a_text.size() <= kMaxText) {
                return;
            }
            std::size_t cut = kMaxText;
            while (cut > 0 && (static_cast<unsigned char>(a_text[cut]) & 0xC0) == 0x80) {
                --cut;
            }
            a_text.resize(cut);
        }

        const char* Who(Side a_side) {
            return a_side == Side::kPlayer ? "you" : a_side == Side::kSpouse ? "them" : "";
        }

        // Who, for another mod (the moment signals): "player" or "spouse".
        const char* SideWord(Side a_side) {
            return a_side == Side::kPlayer ? "player" : a_side == Side::kSpouse ? "spouse" : "";
        }

        const char* ConsentWord(std::int8_t a_consent) {
            return a_consent == 1 ? "yes" : a_consent == 0 ? "no" : "";
        }

        const char* VerdictWord(Verdict a_verdict) {
            switch (a_verdict) {
            case Verdict::kGranted:
                return "granted";
            case Verdict::kRefused:
                return "refused";
            case Verdict::kDelayed:
                return "delayed";
            default:
                return "";
            }
        }

        bool KnownSide(std::int32_t a_value) {
            return a_value >= 0 && a_value <= static_cast<std::int32_t>(Side::kSpouse);
        }

        bool KnownVerdict(std::int32_t a_value) {
            return a_value >= 0 && a_value <= static_cast<std::int32_t>(Verdict::kDelayed);
        }

        // A PERSON'S NAME IS THEIR REFERENCE'S: TESForm::GetName() on an actor in
        // the world is "", so officiants were told the player was married to
        // nobody, and a ruling had no one's name on it (wpm126, 2026-12-21).
        std::string NameOf(std::int32_t a_formId) {
            auto*       form = a_formId ? RE::TESForm::LookupByID(static_cast<RE::FormID>(a_formId)) : nullptr;
            auto*       person = form ? form->As<RE::Actor>() : nullptr;
            const char* name = person ? person->GetDisplayFullName() : form ? form->GetName() : nullptr;
            return name ? name : "";
        }

        // THANE OF A HOLD, as the game itself records it: FavorJarlsMakeFriends
        // (Skyrim.esm 0x87E24) keeps, per hold and side of the war, the
        // thane's one pardon: 0 not a thane, 1 a thane, 2 a thane who has used
        // it. Every way to become one sets it (GetOutofJailCard), Whiterun's by
        // the main quest included. NOT the thane quests: none of them has a
        // stage that completes it, so "completed" was never true and nobody
        // was ever thane of anything; and their last stage, 200, is also where
        // a favour that ran out of time ends (wpm126, 2026-12-21). By
        // Officiant.h's hold numbers.
        constexpr RE::FormID  kThaneQuest = 0x00087E24;
        constexpr const char* kThaneScript = "FavorJarlsMakeFriendsScript";
        constexpr const char* kThaneHolds[Officiant::kHoldCount] = {
            "Whiterun", "Haafingar", "Eastmarch", "Rift", "Reach", "Falkreath", "Hjaalmarch", "Pale", "Winterhold",
        };

        RE::BSTSmartPointer<RE::BSScript::Object> ThaneRecord() {
            RE::BSTSmartPointer<RE::BSScript::Object> object;
            auto* quest = RE::TESForm::LookupByID<RE::TESQuest>(kThaneQuest);
            auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
            if (quest && vm) {
                const auto handle = vm->GetObjectHandlePolicy()->GetHandleForObject(RE::FormType::Quest, quest);
                if (!vm->FindBoundObject(handle, kThaneScript, object)) {
                    object.reset();
                }
            }
            return object;
        }

        // The pardon of one side: 0, 1 or 2 as above; -1 when it cannot be read.
        std::int32_t Pardon(const RE::BSTSmartPointer<RE::BSScript::Object>& a_record, int a_hold, const char* a_side) {
            const auto  name = std::format("{}{}GetOutofJail", kThaneHolds[a_hold], a_side);
            const auto* property = a_record ? a_record->GetProperty(name) : nullptr;
            return property && property->IsInt() ? property->GetSInt() : -1;
        }

        // THE DEEDS SKYRIM KNOWS THEM FOR: completed quests in Skyrim.esm.
        struct Deed {
            RE::FormID  quest;
            const char* words;
        };
        constexpr Deed kDeeds[] = {
            { 0x0002610C, "known as Dragonborn since slaying the dragon at the western watchtower" },  // MQ104
            { 0x00046EF2, "defeated Alduin, the World-Eater" },                                         // MQ305
            { 0x0001CEF6, "Harbinger of the Companions" },                                              // C06
            { 0x0001F258, "Arch-Mage of the College of Winterhold" },                                   // MG08
            { 0x00021555, "head of the Thieves Guild, which is not said openly" },                     // TG09
        };

        bool Completed(RE::FormID a_quest) {
            auto* quest = RE::TESForm::LookupByID<RE::TESQuest>(a_quest);
            if (!quest) {
                return false;
            }
            return quest->IsCompleted();
        }
    }

    void NoteSeparated(std::int32_t a_formId, Side a_by) {
        {
            const std::scoped_lock lock{ g_lock };
            auto&                  m = g_matters[static_cast<std::uint32_t>(a_formId)];
            m.separatedBy = a_by;
            m.separatedDay = GameDay();
        }
        SKSE::log::info("Divorce: {:08X} separated, declared by {}", static_cast<std::uint32_t>(a_formId),
                        a_by == Side::kPlayer ? "the player" : "the spouse");
        Api::Signal("SNRom_Separated", a_formId, { { "by", SideWord(a_by) } });
    }

    void Wish(std::int32_t a_formId, Side a_by) {
        bool already = false;
        {
            const std::scoped_lock lock{ g_lock };
            auto&                  m = g_matters[static_cast<std::uint32_t>(a_formId)];
            already = m.wishBy != Side::kNone;
            if (!already) {
                m.wishBy = a_by;
                m.wishDay = GameDay();
            }
            (a_by == Side::kPlayer ? m.playerConsent : m.spouseConsent) = 1;
        }
        SKSE::log::info("Divorce: {:08X} - {} wants a divorce{}", static_cast<std::uint32_t>(a_formId),
                        a_by == Side::kPlayer ? "the player" : "the spouse",
                        already ? " (a wish already stood; it keeps its day)" : "");
        if (!already) {
            Api::Signal("SNRom_DivorceAsked", a_formId, { { "by", SideWord(a_by) } });
        }
    }

    void Consent(std::int32_t a_formId, Side a_side, bool a_yes) {
        {
            const std::scoped_lock lock{ g_lock };
            auto&                  m = g_matters[static_cast<std::uint32_t>(a_formId)];
            (a_side == Side::kPlayer ? m.playerConsent : m.spouseConsent) = a_yes ? 1 : 0;
        }
        SKSE::log::info("Divorce: {:08X} - {} {} to the divorce", static_cast<std::uint32_t>(a_formId),
                        a_side == Side::kPlayer ? "the player" : "the spouse", a_yes ? "consents" : "does not consent");
    }

    void Reconciled(std::int32_t a_formId) {
        {
            const std::scoped_lock lock{ g_lock };
            const auto             it = g_matters.find(static_cast<std::uint32_t>(a_formId));
            if (it == g_matters.end()) {
                return;
            }
            auto& m = it->second;
            m.separatedBy = Side::kNone;
            m.separatedDay = 0.0f;
            m.wishBy = Side::kNone;
            m.wishDay = 0.0f;
            m.playerConsent = -1;
            m.spouseConsent = -1;
        }
        SKSE::log::info("Divorce: {:08X} reconciled; the wish and the separation are forgotten",
                        static_cast<std::uint32_t>(a_formId));
        Api::Signal("SNRom_Reconciled", a_formId);
    }

    void NewMarriage(std::int32_t a_formId) {
        std::size_t gone = 0;
        {
            const std::scoped_lock lock{ g_lock };
            gone = g_matters.erase(static_cast<std::uint32_t>(a_formId));
        }
        if (gone > 0) {
            SKSE::log::info("Divorce: {:08X} is married anew; what came of the last marriage is forgotten",
                            static_cast<std::uint32_t>(a_formId));
        }
    }

    void Rule(std::int32_t a_formId, Verdict a_verdict, Side a_petitioner, std::int32_t a_judge, float a_waitDays,
              std::string a_reason, std::string a_grievance) {
        Truncate(a_reason);
        Truncate(a_grievance);
        const auto day = GameDay();
        {
            const std::scoped_lock lock{ g_lock };
            auto&                  m = g_matters[static_cast<std::uint32_t>(a_formId)];
            m.verdict = a_verdict;
            m.petitioner = a_petitioner;
            m.verdictDay = day;
            m.judge = a_judge;
            m.waitUntil = a_verdict == Verdict::kGranted ? 0.0f : day + std::max(0.0f, a_waitDays);
            m.reason = std::move(a_reason);
            m.grievance = std::move(a_grievance);
        }
        SKSE::log::info("Divorce: {:08X} - petition by {} {} by {:08X}, wait {:.1f} days",
                        static_cast<std::uint32_t>(a_formId), a_petitioner == Side::kPlayer ? "the player" : "the spouse",
                        VerdictWord(a_verdict), static_cast<std::uint32_t>(a_judge), a_waitDays);
        Api::Signal("SNRom_PetitionRuled", a_formId,
                    { { "ruling", VerdictWord(a_verdict) },
                      { "by", SideWord(a_petitioner) },
                      { "other", static_cast<std::uint32_t>(a_judge) },
                      { "waitDays", a_verdict == Verdict::kGranted ? 0.0f : std::max(0.0f, a_waitDays) } });
    }

    std::string MayPetition(std::int32_t a_formId) {
        if (!Marriage::Married(a_formId)) {
            return "not married to the player";
        }
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_matters.find(static_cast<std::uint32_t>(a_formId));
        if (it != g_matters.end() && it->second.waitUntil > GameDay()) {
            const auto days = static_cast<std::int32_t>(it->second.waitUntil - GameDay() + 0.99f);
            // Shown to the player inside divorce.petition.wait, so in their
            // language; the log has the last ruling already.
            if (days == 1) {
                return L10n::Text("divorce.wait.day", "one more game day to wait");
            }
            return L10n::Text("divorce.wait.days", "{0} more game days to wait", std::to_string(days));
        }
        return "";
    }

    std::int32_t ConsentOf(std::int32_t a_formId, Side a_side) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_matters.find(static_cast<std::uint32_t>(a_formId));
        if (it == g_matters.end()) {
            return -1;
        }
        return a_side == Side::kPlayer ? it->second.playerConsent : it->second.spouseConsent;
    }

    Side WishedBy(std::int32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_matters.find(static_cast<std::uint32_t>(a_formId));
        return it == g_matters.end() ? Side::kNone : it->second.wishBy;
    }

    std::int32_t DuePetition() {
        const auto                                day = GameDay();
        std::vector<std::pair<float, std::int32_t>> due;
        {
            const std::scoped_lock lock{ g_lock };
            for (const auto& [formId, m] : g_matters) {
                if (m.wishBy == Side::kSpouse && m.spouseConsent == 1 && day - m.wishDay >= kDaysBeforeTheyPetition &&
                    m.waitUntil <= day) {
                    due.emplace_back(m.wishDay, static_cast<std::int32_t>(formId));
                }
            }
        }
        std::sort(due.begin(), due.end());
        for (const auto& [wishDay, formId] : due) {
            if (!Marriage::Married(formId)) {
                continue;
            }
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(formId));
            if (actor && !actor->IsDead()) {
                return formId;
            }
        }
        return 0;
    }

    float RemarryWait(std::int32_t a_formId) {
        if (Marriage::StateOf(a_formId) != Marriage::State::kDivorced) {
            return 0.0f;
        }
        const auto since = GameDay() - Marriage::Since(a_formId);
        return since >= kRemarryDays ? 0.0f : kRemarryDays - since;
    }

    nlohmann::json Of(std::int32_t a_formId) {
        Matter m;
        {
            const std::scoped_lock lock{ g_lock };
            const auto             it = g_matters.find(static_cast<std::uint32_t>(a_formId));
            if (it == g_matters.end()) {
                return nullptr;
            }
            m = it->second;
        }
        const auto day = GameDay();
        auto       days = [day](float a_then) {
            return a_then > 0.0f ? static_cast<std::int32_t>(std::max(0.0f, day - a_then)) : 0;
        };
        return nlohmann::json{
            { "wishedBy", Who(m.wishBy) },
            { "wishDays", days(m.wishDay) },
            { "yourConsent", ConsentWord(m.playerConsent) },
            { "theirConsent", ConsentWord(m.spouseConsent) },
            { "separatedBy", Who(m.separatedBy) },
            { "separatedDays", days(m.separatedDay) },
            { "verdict", VerdictWord(m.verdict) },
            { "verdictBy", NameOf(m.judge) },
            { "verdictDays", days(m.verdictDay) },
            { "waitDays", m.waitUntil > day ? static_cast<std::int32_t>(m.waitUntil - day + 0.99f) : 0 },
            { "reason", m.reason },
            { "petitionedBy", Who(m.petitioner) },
        };
    }

    nlohmann::json Standing(RE::Actor* a_judge) {
        nlohmann::json thane = nlohmann::json::array();
        nlohmann::json deeds = nlohmann::json::array();
        const int      hold = Officiant::HoldOf(a_judge);
        bool           here = false;
        const auto     record = ThaneRecord();
        if (!record) {
            SKSE::log::warn("Divorce: the game's record of thanes could not be read; the player is taken as no thane");
        }
        for (int i = 0; i < Officiant::kHoldCount; ++i) {
            if (Pardon(record, i, "Imp") > 0 || Pardon(record, i, "Sons") > 0) {
                thane.push_back(Officiant::HoldName(i));
                here = here || i == hold;
            }
        }
        for (const auto& deed : kDeeds) {
            if (Completed(deed.quest)) {
                deeds.push_back(deed.words);
            }
        }
        return nlohmann::json{ { "thaneOf", std::move(thane) },
                               { "deeds", std::move(deeds) },
                               { "judgeHold", Officiant::HoldName(hold) },
                               { "thaneHere", here ? 1 : 0 } };
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Divorce: could not open the co-save record; this save keeps no divorce matters");
            return;
        }
        auto writeString = [&](const std::string& a_text) {
            const auto length = static_cast<std::uint16_t>(a_text.size());
            a_intfc->WriteRecordData(length);
            if (length > 0) {
                a_intfc->WriteRecordData(a_text.data(), length);
            }
        };
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_matters.size()));
        for (const auto& [formId, m] : g_matters) {
            a_intfc->WriteRecordData(formId);
            a_intfc->WriteRecordData(static_cast<std::int32_t>(m.separatedBy));
            a_intfc->WriteRecordData(m.separatedDay);
            a_intfc->WriteRecordData(static_cast<std::int32_t>(m.wishBy));
            a_intfc->WriteRecordData(m.wishDay);
            a_intfc->WriteRecordData(m.playerConsent);
            a_intfc->WriteRecordData(m.spouseConsent);
            a_intfc->WriteRecordData(static_cast<std::int32_t>(m.verdict));
            a_intfc->WriteRecordData(static_cast<std::int32_t>(m.petitioner));
            a_intfc->WriteRecordData(m.verdictDay);
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(m.judge));
            a_intfc->WriteRecordData(m.waitUntil);
            writeString(m.reason);
            writeString(m.grievance);
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        if (a_version < 1 || a_version > kRecordVersion) {
            SKSE::log::warn("Divorce: co-save record version {} is not one this DLL reads; skipped", a_version);
            return;
        }
        auto readString = [&](std::string& a_text) {
            std::uint16_t length = 0;
            if (a_intfc->ReadRecordData(length) != sizeof(length)) {
                return false;
            }
            a_text.resize(length);
            return length == 0 || a_intfc->ReadRecordData(a_text.data(), length) == length;
        };
        std::uint32_t count = 0;
        if (a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxRecords) {
            SKSE::log::error("Divorce: the co-save record is damaged; this save's divorce matters are empty");
            return;
        }
        std::size_t dropped = 0;
        for (std::uint32_t i = 0; i < count; ++i) {
            std::uint32_t savedId = 0;
            std::int32_t  separatedBy = 0;
            std::int32_t  wishBy = 0;
            std::int32_t  verdict = 0;
            std::int32_t  petitioner = 0;
            std::uint32_t judge = 0;
            Matter        m;
            if (a_intfc->ReadRecordData(savedId) != sizeof(savedId) ||
                a_intfc->ReadRecordData(separatedBy) != sizeof(separatedBy) ||
                a_intfc->ReadRecordData(m.separatedDay) != sizeof(m.separatedDay) ||
                a_intfc->ReadRecordData(wishBy) != sizeof(wishBy) ||
                a_intfc->ReadRecordData(m.wishDay) != sizeof(m.wishDay) ||
                a_intfc->ReadRecordData(m.playerConsent) != sizeof(m.playerConsent) ||
                a_intfc->ReadRecordData(m.spouseConsent) != sizeof(m.spouseConsent) ||
                a_intfc->ReadRecordData(verdict) != sizeof(verdict) ||
                a_intfc->ReadRecordData(petitioner) != sizeof(petitioner) ||
                a_intfc->ReadRecordData(m.verdictDay) != sizeof(m.verdictDay) ||
                a_intfc->ReadRecordData(judge) != sizeof(judge) ||
                a_intfc->ReadRecordData(m.waitUntil) != sizeof(m.waitUntil) || !readString(m.reason) ||
                !readString(m.grievance) || !KnownSide(separatedBy) || !KnownSide(wishBy) || !KnownSide(petitioner) ||
                !KnownVerdict(verdict)) {
                SKSE::log::error("Divorce: the co-save record is damaged; this save's divorce matters are empty");
                g_matters.clear();
                return;
            }
            m.separatedBy = static_cast<Side>(separatedBy);
            m.wishBy = static_cast<Side>(wishBy);
            m.verdict = static_cast<Verdict>(verdict);
            m.petitioner = static_cast<Side>(petitioner);
            RE::FormID judgeNow = 0;
            m.judge = judge && a_intfc->ResolveFormID(judge, judgeNow) ? static_cast<std::int32_t>(judgeNow) : 0;
            RE::FormID now = 0;
            if (!a_intfc->ResolveFormID(savedId, now)) {
                ++dropped;
                continue;
            }
            // GRANTED, AND YET MARRIED: married again before NewMarriage was
            // there to forget it. The marriages are loaded first (Cosave.cpp
            // saves them first); were they not, this only finds nobody.
            if (m.verdict == Verdict::kGranted && Marriage::Married(static_cast<std::int32_t>(now))) {
                m.verdict = Verdict::kNone;
                m.petitioner = Side::kNone;
                m.verdictDay = 0.0f;
                m.judge = 0;
                m.waitUntil = 0.0f;
                m.reason.clear();
                m.grievance.clear();
                SKSE::log::info("Divorce: {:08X} is married, so the divorce once granted is forgotten", now);
            }
            g_matters[now] = std::move(m);
        }
        SKSE::log::info("Divorce: {} matters loaded from the save ({} dropped, their plugin gone)", g_matters.size(),
                        dropped);
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_matters.clear();
    }
}
