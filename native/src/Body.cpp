#include "Body.h"

#include "PCH.h"

#include <map>
#include <mutex>

namespace SNRom::Body {

    namespace {

        constexpr std::uint32_t kRecordVersion = 1;
        constexpr std::uint32_t kMaxBodies = 1024;

        struct Choice {
            std::uint32_t cls = 0;
            std::uint32_t style = 0;
        };
        struct Original {
            RE::TESClass*       cls = nullptr;
            RE::TESCombatStyle* style = nullptr;
        };

        std::mutex                        g_lock;
        std::map<std::uint32_t, Choice>   g_chosen;     // by base record
        std::map<std::uint32_t, Original> g_originals;  // the plugin's, for as long as the game runs

        bool OurBase(const RE::TESNPC* a_base) {
            if (!a_base) {
                return false;
            }
            static const auto first = []() -> RE::FormID {
                auto* data = RE::TESDataHandler::GetSingleton();
                auto* npc = data ? data->LookupForm<RE::TESNPC>(0xD63, "SNKin_Integration.esp") : nullptr;
                return npc ? npc->GetFormID() : 0;
            }();
            const auto id = a_base->GetFormID();
            return first != 0 && id >= first && id < first + 256;
        }

        // Under the lock.
        bool Apply(std::uint32_t a_base, const Choice& a_choice) {
            auto* form = RE::TESForm::LookupByID(a_base);
            auto* base = form ? form->As<RE::TESNPC>() : nullptr;
            auto* clsForm = RE::TESForm::LookupByID(a_choice.cls);
            auto* cls = clsForm ? clsForm->As<RE::TESClass>() : nullptr;
            auto* styleForm = a_choice.style ? RE::TESForm::LookupByID(a_choice.style) : nullptr;
            auto* style = styleForm ? styleForm->As<RE::TESCombatStyle>() : nullptr;
            if (!OurBase(base) || !cls || (a_choice.style && !style)) {
                SKSE::log::warn("Body: {:08X} is not a grown body of Kinship's, or class {:08X} / style {:08X} is not one",
                                a_base, a_choice.cls, a_choice.style);
                return false;
            }
            g_originals.try_emplace(a_base, Original{ base->npcClass, base->combatStyle });
            base->npcClass = cls;
            base->SetCombatStyle(style);
            return true;
        }

        void Undo(std::uint32_t a_base) {
            const auto it = g_originals.find(a_base);
            auto*      form = RE::TESForm::LookupByID(a_base);
            auto*      base = form ? form->As<RE::TESNPC>() : nullptr;
            if (it != g_originals.end() && base) {
                base->npcClass = it->second.cls;
                base->SetCombatStyle(it->second.style);
            }
        }
    }

    bool Ours(RE::Actor* a_actor) {
        return a_actor && OurBase(a_actor->GetActorBase());
    }

    bool Set(RE::Actor* a_actor, std::uint32_t a_class, std::uint32_t a_style) {
        if (!Ours(a_actor)) {
            return false;
        }
        const auto             id = a_actor->GetActorBase()->GetFormID();
        const Choice           choice{ a_class, a_style };
        const std::scoped_lock lock{ g_lock };
        if (!Apply(id, choice)) {
            return false;
        }
        g_chosen[id] = choice;
        return true;
    }

    void Clear(RE::Actor* a_actor) {
        if (!Ours(a_actor)) {
            return;
        }
        const auto             id = a_actor->GetActorBase()->GetFormID();
        const std::scoped_lock lock{ g_lock };
        Undo(id);
        g_chosen.erase(id);
    }

    std::string Describe(RE::Actor* a_actor) {
        auto* base = a_actor ? a_actor->GetActorBase() : nullptr;
        auto* values = a_actor ? a_actor->AsActorValueOwner() : nullptr;
        if (!base || !values) {
            return "nobody";
        }
        using AV = RE::ActorValue;
        static constexpr std::array<std::pair<AV, const char*>, 21> kValues{ {
            { AV::kOneHanded, "1H" },       { AV::kTwoHanded, "2H" },     { AV::kArchery, "Arch" },
            { AV::kBlock, "Block" },        { AV::kSmithing, "Smith" },   { AV::kHeavyArmor, "Heavy" },
            { AV::kLightArmor, "Light" },   { AV::kPickpocket, "Pick" },  { AV::kLockpicking, "Lock" },
            { AV::kSneak, "Sneak" },        { AV::kAlchemy, "Alch" },     { AV::kSpeech, "Speech" },
            { AV::kAlteration, "Alter" },   { AV::kConjuration, "Conj" }, { AV::kDestruction, "Destr" },
            { AV::kIllusion, "Illus" },     { AV::kRestoration, "Rest" }, { AV::kEnchanting, "Ench" },
            { AV::kHealth, "Health" },      { AV::kMagicka, "Magicka" },  { AV::kStamina, "Stamina" },
        } };
        std::string out = std::format("class {} ({:08X}), style {:08X}, level {}:", base->npcClass ? base->npcClass->GetFullName() : "none",
                                      base->npcClass ? base->npcClass->GetFormID() : 0u,
                                      base->combatStyle ? base->combatStyle->GetFormID() : 0u, a_actor->GetLevel());
        for (const auto& [value, name] : kValues) {
            out += std::format(" {} {:.0f}/{:.0f}", name, values->GetBaseActorValue(value), values->GetActorValue(value));
        }
        return out;
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Body: could not open the co-save record; this save keeps no classes");
            return;
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_chosen.size()));
        for (const auto& [base, c] : g_chosen) {
            a_intfc->WriteRecordData(base);
            a_intfc->WriteRecordData(c.cls);
            a_intfc->WriteRecordData(c.style);
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        std::uint32_t          count = 0;
        if (a_version != kRecordVersion || a_intfc->ReadRecordData(count) != sizeof(count) || count > kMaxBodies) {
            SKSE::log::warn("Body: the co-save record could not be read (version {})", a_version);
            return;
        }
        std::size_t applied = 0;
        for (std::uint32_t i = 0; i < count; ++i) {
            std::uint32_t base = 0;
            Choice        c;
            if (a_intfc->ReadRecordData(base) != sizeof(base) || a_intfc->ReadRecordData(c.cls) != sizeof(c.cls) ||
                a_intfc->ReadRecordData(c.style) != sizeof(c.style)) {
                SKSE::log::error("Body: the co-save record ends early");
                return;
            }
            RE::FormID b = 0;
            RE::FormID k = 0;
            RE::FormID s = 0;
            if (!a_intfc->ResolveFormID(base, b) || !a_intfc->ResolveFormID(c.cls, k) ||
                (c.style && !a_intfc->ResolveFormID(c.style, s))) {
                continue;
            }
            if (Apply(b, { k, s })) {
                g_chosen[b] = { k, s };
                ++applied;
            }
        }
        SKSE::log::info("Body: {} of {} classes put back from the save", applied, count);
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        for (const auto& [base, choice] : g_chosen) {
            Undo(base);
        }
        g_chosen.clear();
    }
}
