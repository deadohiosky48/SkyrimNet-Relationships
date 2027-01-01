#include "May.h"

#include "PCH.h"

#include "Divorce.h"
#include "Marriage.h"
#include "Walk.h"

#include <atomic>
#include <chrono>
#include <functional>
#include <map>
#include <mutex>
#include <utility>

#include <Windows.h>

namespace SNRom::May {

    namespace {

        using json = nlohmann::json;

        // SkyrimNet's PublicAPI.h, v18: a decorator called with several
        // arguments, as one JSON array; usable in eligibility rules.
        using RegisterArgsFn = bool (*)(const char*, const char*, std::function<std::string(const char*)>);
        // v3: thread-safe, as every data query.
        using UuidToFormIdFn = std::uint32_t (*)(std::uint64_t);

        UuidToFormIdFn g_uuidToFormId = nullptr;

        // ---- the rules, one per action ------------------------------------

        bool Wed(std::uint32_t a_id) {
            const auto id = static_cast<std::int32_t>(a_id);
            return Marriage::Married(id) && !Marriage::Elsewhere(id);
        }

        Divorce::Side Wished(std::uint32_t a_id) {
            return Divorce::WishedBy(static_cast<std::int32_t>(a_id));
        }

        // MarriageWantDivorce: no divorce wished for yet, by either. When
        // the other has asked, wanting it too is agreeing (MarriageDivorceAgree).
        bool WantDivorce(std::uint32_t a_id) {
            return Wed(a_id) && Wished(a_id) == Divorce::Side::kNone;
        }

        // MarriageDivorceAgree: a divorce asked for, and not both agreed yet.
        bool DivorceAgree(std::uint32_t a_id) {
            if (!Wed(a_id) || Wished(a_id) == Divorce::Side::kNone) {
                return false;
            }
            const auto id = static_cast<std::int32_t>(a_id);
            return !(Divorce::ConsentOf(id, Divorce::Side::kPlayer) == 1 &&
                     Divorce::ConsentOf(id, Divorce::Side::kSpouse) == 1);
        }

        // MarriageDivorceRefuse: a divorce asked for, and the other side has
        // not already refused it (SNRom_Bridge.RefuseDivorce: whose refusal
        // follows from whose wish).
        bool DivorceRefuse(std::uint32_t a_id) {
            const auto wish = Wished(a_id);
            if (!Wed(a_id) || wish == Divorce::Side::kNone) {
                return false;
            }
            const auto refuser = wish == Divorce::Side::kSpouse ? Divorce::Side::kPlayer : Divorce::Side::kSpouse;
            return Divorce::ConsentOf(static_cast<std::int32_t>(a_id), refuser) != 0;
        }

        // MarriageReconcile: separated, or a divorce wished for.
        bool Reconcile(std::uint32_t a_id) {
            const auto id = static_cast<std::int32_t>(a_id);
            if (Marriage::Elsewhere(id)) {
                return false;
            }
            return Marriage::StateOf(id) == Marriage::State::kSeparated ||
                   (Marriage::Married(id) && Wished(a_id) != Divorce::Side::kNone);
        }

        // DivorcePetition: the actor is the judge. Someone the player is
        // married to whose petition may be heard now: not within the wait
        // after a refusal or a delay (Divorce::MayPetition).
        // Never their own marriage: a jarl married to the player (Laila,
        // wpm117) hears anyone's petition but her own (DivorceSpouseNamed
        // skips her).
        bool Petition(std::uint32_t a_judge) {
            for (const auto state : { Marriage::State::kMarried, Marriage::State::kSeparated }) {
                for (const auto id : Marriage::WithState(state)) {
                    if (static_cast<std::uint32_t>(id) != a_judge && !Marriage::Elsewhere(id) &&
                        Divorce::MayPetition(id).empty()) {
                        return true;
                    }
                }
            }
            return false;
        }

        // WalkTogether: nothing in the way of setting off now (Walk.h).
        bool WalkTogether(std::uint32_t a_id) {
            return Walk::WhyNot(a_id).empty();
        }

        // WalkTogetherEnd: only for whoever is walking with the player.
        bool WalkTogetherEnd(std::uint32_t a_id) {
            return a_id != 0 && Walk::With() == a_id;
        }

        using RuleFn = bool (*)(std::uint32_t);
        const std::map<std::string, RuleFn, std::less<>> kRules{
            { "MarriageWantDivorce", WantDivorce },   { "MarriageDivorceAgree", DivorceAgree },
            { "MarriageDivorceRefuse", DivorceRefuse }, { "MarriageReconcile", Reconcile },
            { "DivorcePetition", Petition },          { "WalkTogether", WalkTogether },
            { "WalkTogetherEnd", WalkTogetherEnd },
        };

        // ---- logging, at debug level ---------------------------------------
        // One line when an (actor, action) answer changes, not per call; and
        // the calls per minute, to see the cost.
        std::mutex                                             g_logLock;
        std::map<std::pair<std::uint32_t, std::string>, bool>  g_last;
        std::uint32_t                                          g_calls = 0;
        std::chrono::steady_clock::time_point                  g_since = std::chrono::steady_clock::now();

        void Note(std::uint32_t a_formId, const std::string& a_action, bool a_may, bool a_known) {
            const std::scoped_lock lock{ g_logLock };
            ++g_calls;
            const auto now = std::chrono::steady_clock::now();
            if (now - g_since >= std::chrono::minutes{ 1 }) {
                SKSE::log::debug("snrom_may: {} calls in the last minute", g_calls);
                g_calls = 0;
                g_since = now;
            }
            const auto key = std::pair{ a_formId, a_action };
            const auto it = g_last.find(key);
            if (it == g_last.end() || it->second != a_may) {
                g_last[key] = a_may;
                SKSE::log::debug("snrom_may: {:08X} {} -> {}{}", a_formId, a_action, a_may ? "yes" : "no",
                                a_known ? "" : " (not in the table: its faction rules decide)");
            }
        }

        // The actor's form id from an argument: a UUID (a number, as
        // "currentActor" arrives), or a "0x..." form id.
        std::uint32_t ActorOf(const json& a_arg) {
            if (a_arg.is_number_unsigned() || a_arg.is_number_integer()) {
                const auto uuid = a_arg.get<std::uint64_t>();
                return g_uuidToFormId ? g_uuidToFormId(uuid) : 0;
            }
            if (a_arg.is_string()) {
                const auto text = a_arg.get<std::string>();
                try {
                    return static_cast<std::uint32_t>(std::stoul(text, nullptr, 0));
                } catch (...) {
                    return 0;
                }
            }
            return 0;
        }

        std::string Answer(const char* a_args) {
            const auto args = json::parse(a_args ? a_args : "", nullptr, false);
            if (!args.is_array() || args.size() < 2 || !args[1].is_string()) {
                SKSE::log::warn("snrom_may: arguments {} are not [actor, \"ActionName\"]; false", a_args ? a_args : "");
                return "no";
            }
            const auto formId = ActorOf(args[0]);
            const auto action = args[1].get<std::string>();
            if (!formId) {
                Note(0, action, false, true);
                return "no";
            }
            const auto it = kRules.find(action);
            const bool may = it == kRules.end() ? true : it->second(formId);
            Note(formId, action, may, it != kRules.end());
            return may ? "yes" : "no";
        }
    }

    bool May(std::uint32_t a_formId, const std::string& a_action) {
        const auto it = kRules.find(a_action);
        return it == kRules.end() ? true : it->second(a_formId);
    }

    bool Register(int a_api) {
        const auto mod = GetModuleHandleW(L"SkyrimNet.dll");
        if (a_api < 18 || !mod) {
            SKSE::log::warn("snrom_may: SkyrimNet API v{} is older than 18 (SkyrimNet 1.4). Relationships 2.7 needs "
                            "SkyrimNet 1.4 or later: the divorce actions that ask snrom_may are never offered here",
                            a_api);
            return false;
        }
        const auto reg = reinterpret_cast<RegisterArgsFn>(GetProcAddress(mod, "PublicRegisterDecoratorArgs"));
        g_uuidToFormId = reinterpret_cast<UuidToFormIdFn>(GetProcAddress(mod, "PublicUUIDToFormID"));
        const bool ok = reg && g_uuidToFormId &&
                        reg("snrom_may", "Relationships: whether this person may take the named action now",
                            [](const char* a_args) { return Answer(a_args); });
        SKSE::log::info("Decorators: native snrom_may {} (SkyrimNet API v{}, {} actions in its table)",
                        ok ? "registered" : "REFUSED", a_api, kRules.size());
        return ok;
    }
}
