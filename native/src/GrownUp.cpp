#include "GrownUp.h"

#include "PCH.h"

#include "History.h"
#include "Joined.h"
#include "OurPlugin.h"
#include "Together.h"

namespace SNRom::GrownUp {

    void HeardKinship(const char* a_name, const char* a_json) {
        if (!a_name || _stricmp(a_name, "SNKin_GrewUp") != 0) {
            return;
        }
        const auto facts = nlohmann::json::parse(a_json ? a_json : "", nullptr, false);
        if (!facts.is_object()) {
            return;
        }
        const auto now = facts.value("refId", 0u);
        const auto was = facts.value("wasRefId", 0u);
        if (now == 0 || was == 0 || now == was) {
            SKSE::log::info("Grown up: {:08X} keeps the same body (was {:08X}); nothing moves", now, was);
            return;
        }
        auto* form = RE::TESForm::LookupByID(now);
        auto* adult = form ? form->As<RE::Actor>() : nullptr;
        auto* old = RE::TESForm::LookupByID(was);
        auto* child = old ? old->As<RE::Actor>() : nullptr;
        if (!adult) {
            SKSE::log::error("Grown up: {:08X} is no actor; the bond with {:08X} is left where it is", now, was);
            return;
        }
        RE::TESFaction* bond = nullptr;
        if (auto* data = RE::TESDataHandler::GetSingleton()) {
            bond = data->LookupForm<RE::TESFaction>(0xD63, OurPlugin());
        }
        // Someone who already has a bond as an adult keeps that one.
        if (bond && adult->IsInFaction(bond)) {
            SKSE::log::warn("Grown up: {} ({:08X}) already has a bond of their own; the child's ({:08X}) is not moved",
                            adult->GetDisplayFullName(), now, was);
            return;
        }
        const bool history = History::Move(was, now);
        const bool joined = Joined::Move(was, now);
        Together::Move(was, now);
        SKSE::log::info("Grown up: {} is {:08X} now, was {:08X} ({}): enrolled as a child {}, history {}, joining day {}",
                        adult->GetDisplayFullName(), now, was, child ? "still here" : "ALREADY GONE",
                        child && bond && child->IsInFaction(bond) ? "yes" : "no", history ? "moved" : "none",
                        joined ? "moved" : "none");
        if (!child) {
            SKSE::log::error("Grown up: the child's body was gone before Papyrus could be told; their points and "
                             "character stay behind");
            return;
        }
        SKSE::ModCallbackEvent event{ "SNRom_BondMoves", RE::BSFixedString(std::to_string(static_cast<std::int32_t>(now))),
                                      0.0f, child };
        if (auto* source = SKSE::GetModCallbackEventSource()) {
            source->SendEvent(&event);
        }
    }
}
