#include "RingCatalog.h"

#include "PCH.h"

#include "OurPlugin.h"

#include <algorithm>
#include <array>
#include <mutex>
#include <unordered_set>

namespace SNRom::RingCatalog {

    namespace {


        struct Entry {
            RE::FormID local;   // the ARMO's FormID in our plugin
            Kind       kind;
            Metal      metal;
        };

        // As tools/rings/add_ring_records.py, RING_TABLE.
        constexpr std::array kRings{
            Entry{ 0xD66, Kind::kEngagement, Metal::kGold },   Entry{ 0xD76, Kind::kEngagement, Metal::kSilver },
            Entry{ 0xD78, Kind::kEngagement, Metal::kEbony },  Entry{ 0xD68, Kind::kWedding, Metal::kGold },
            Entry{ 0xD7A, Kind::kWedding, Metal::kSilver },    Entry{ 0xD7C, Kind::kWedding, Metal::kEbony },
            Entry{ 0xD74, Kind::kBand, Metal::kGold },         Entry{ 0xD7E, Kind::kBand, Metal::kSilver },
            Entry{ 0xD80, Kind::kBand, Metal::kEbony },        Entry{ 0xD82, Kind::kWideBand, Metal::kGold },
            Entry{ 0xD84, Kind::kWideBand, Metal::kSilver },   Entry{ 0xD86, Kind::kWideBand, Metal::kEbony },
        };

        const Entry* EntryOf(const RE::TESForm* a_form) {
            const auto* file = a_form ? a_form->GetFile(0) : nullptr;
            if (!file || std::string_view(file->GetFilename()) != OurPlugin()) {
                return nullptr;
            }
            const auto local = a_form->GetLocalFormID();
            for (const auto& e : kRings) {
                if (e.local == local) {
                    return &e;
                }
            }
            return nullptr;
        }

        RE::TESForm* FormOf(const Entry& a_entry) {
            auto* data = RE::TESDataHandler::GetSingleton();
            return data ? data->LookupForm(a_entry.local, OurPlugin()) : nullptr;
        }

        // The jewelers StockJewelers stocked, and the people FindVendors found
        // for them. Factions are written once at kDataLoaded; the vendors
        // after each load, and read from SkyrimNet's threads.
        std::vector<RE::TESFaction*> g_jewelerFactions;
        std::mutex                   g_vendorLock;
        std::vector<Vendor>          g_vendors;

        RE::BGSKeyword* Keyword(const char* a_editorId) {
            return RE::TESForm::LookupByEditorID<RE::BGSKeyword>(a_editorId);
        }

        bool Has(const RE::BGSLocation* a_loc, const RE::BGSKeyword* a_kw) {
            return a_loc && a_kw && a_loc->HasKeyword(a_kw);
        }

        // "Radiant Raiment, Solitude", "Riften", "Hestra's Nest": the shop
        // when they keep one, then the city, town or settlement it is in.
        // Their own house is left out - Fralia sells at her stall in the
        // market, not at home. Out in the wilds, the worldspace.
        std::string PlaceOf(RE::Actor* a_actor) {
            static auto* city = Keyword("LocTypeCity");
            static auto* town = Keyword("LocTypeTown");
            static auto* settlement = Keyword("LocTypeSettlement");
            static auto* dwelling = Keyword("LocTypeDwelling");
            static auto* house = Keyword("LocTypeHouse");

            auto*       editor = a_actor->GetEditorLocation();
            std::string shop, home;
            for (auto* loc = editor; loc; loc = loc->parentLoc) {
                const char* name = loc->GetFullName();
                if (Has(loc, city) || Has(loc, town) || Has(loc, settlement)) {
                    home = name ? name : "";
                    break;
                }
                if (loc == editor && !Has(loc, dwelling) && !Has(loc, house) && name && *name) {
                    shop = name;
                }
            }
            if (home.empty()) {
                RE::NiPoint3   pos, rot;
                RE::TESForm*   worldOrCell = nullptr;
                if (a_actor->GetEditorLocation(pos, rot, worldOrCell, nullptr) && worldOrCell) {
                    if (const auto* world = worldOrCell->As<RE::TESWorldSpace>(); world && world->GetFullName()) {
                        home = world->GetFullName();
                    } else if (const auto* cell = worldOrCell->As<RE::TESObjectCELL>(); cell && cell->GetFullName()) {
                        home = cell->GetFullName();
                    }
                }
            }
            if (shop == home) {
                shop.clear();
            }
            if (shop.empty()) {
                return home;
            }
            return home.empty() ? shop : shop + ", " + home;
        }

        bool ListHas(const RE::BGSListForm* a_list, RE::FormID a_id) {
            if (!a_list) {
                return false;
            }
            for (const auto* form : a_list->forms) {
                if (form && form->GetFormID() == a_id) {
                    return true;
                }
            }
            return false;
        }
    }

    bool IsOurs(const RE::TESForm* a_form) {
        return EntryOf(a_form) != nullptr;
    }

    std::int32_t KindOf(const RE::TESForm* a_form) {
        const auto* e = EntryOf(a_form);
        return e ? static_cast<std::int32_t>(e->kind) : -1;
    }

    std::int32_t MetalOf(const RE::TESForm* a_form) {
        const auto* e = EntryOf(a_form);
        return e ? static_cast<std::int32_t>(e->metal) : -1;
    }

    RE::TESForm* Find(Kind a_kind, Metal a_metal) {
        for (const auto& e : kRings) {
            if (e.kind == a_kind && e.metal == a_metal) {
                return FormOf(e);
            }
        }
        return nullptr;
    }

    std::vector<RE::TESForm*> All() {
        std::vector<RE::TESForm*> out;
        for (const auto& e : kRings) {
            if (auto* form = FormOf(e)) {
                out.push_back(form);
            }
        }
        return out;
    }

    void StockJewelers() {
        auto* data = RE::TESDataHandler::GetSingleton();
        if (!data) {
            return;
        }
        constexpr RE::FormID kJewelry = 0x0008F95A;    // KYWD VendorItemJewelry (Skyrim.esm)
        constexpr RE::FormID kSpellTome = 0x000937A5;  // KYWD VendorItemSpellTome
        std::vector<RE::TESBoundObject*> stock;
        for (const auto& e : kRings) {
            if (e.kind == Kind::kWedding) {
                continue;   // made at a wedding, never sold
            }
            if (auto* armor = data->LookupForm<RE::TESObjectARMO>(e.local, OurPlugin())) {
                stock.push_back(armor);
            }
        }
        std::unordered_set<RE::TESObjectCONT*> done;
        std::size_t                            merchants = 0;
        for (auto* faction : data->GetFormArray<RE::TESFaction>()) {
            const auto* list = faction ? faction->vendorData.vendorSellBuyList : nullptr;
            auto*       chest = faction ? faction->vendorData.merchantContainer : nullptr;
            if (!list || !chest || !ListHas(list, kJewelry) || ListHas(list, kSpellTome)) {
                continue;
            }
            auto* base = chest->GetBaseObject();
            auto* container = base ? base->As<RE::TESObjectCONT>() : nullptr;
            if (!container || !done.insert(container).second) {
                continue;
            }
            for (auto* ring : stock) {
                if (container->GetObjectCount(ring) == 0) {
                    container->AddObjectToContainer(ring, 1, nullptr);
                }
            }
            ++merchants;
            g_jewelerFactions.push_back(faction);
            SKSE::log::info("Rings: stocked merchant {:08X} (chest {:08X})", faction->GetFormID(),
                            container->GetFormID());
        }
        SKSE::log::info("Rings: {} rings for sale at {} jewelers", stock.size(), merchants);
    }

    void FindVendors() {
        auto* data = RE::TESDataHandler::GetSingleton();
        if (!data || g_jewelerFactions.empty()) {
            return;
        }
        // Who is in a jeweler's faction. A shop's faction can hold its
        // whole household, but children never sell.
        std::unordered_set<const RE::TESNPC*> members;
        for (const auto* npc : data->GetFormArray<RE::TESNPC>()) {
            if (!npc || (npc->race && npc->race->IsChildRace())) {
                continue;
            }
            for (const auto& rank : npc->factions) {
                if (rank.faction && rank.rank >= 0 &&
                    std::find(g_jewelerFactions.begin(), g_jewelerFactions.end(), rank.faction) !=
                        g_jewelerFactions.end()) {
                    members.insert(npc);
                    break;
                }
            }
        }
        // Their references, for a name and a place. Each merchant is a
        // persistent reference, so all of them are in the form map once a
        // game has loaded, wherever the player is.
        std::vector<Vendor>                   found;
        std::unordered_set<const RE::TESNPC*> placed;
        {
            const auto& [map, lock] = RE::TESForm::GetAllForms();
            RE::BSReadLockGuard guard(lock);
            if (map) {
                for (const auto& [id, form] : *map) {
                    auto* actor = form ? form->As<RE::Actor>() : nullptr;
                    auto* base = actor ? actor->GetActorBase() : nullptr;
                    if (!base || !members.contains(base) || placed.contains(base) || actor->IsDeleted()) {
                        continue;
                    }
                    const char* name = actor->GetDisplayFullName();
                    if (!name || !*name) {
                        continue;
                    }
                    placed.insert(base);
                    found.push_back({ name, PlaceOf(actor), base->GetFormID() });
                }
            }
        }
        std::sort(found.begin(), found.end(),
                  [](const Vendor& a, const Vendor& b) { return a.place == b.place ? a.name < b.name : a.place < b.place; });
        for (const auto& v : found) {
            SKSE::log::info("Rings: {} sells them ({})", v.name, v.place.empty() ? "place unknown" : v.place);
        }
        std::scoped_lock lock(g_vendorLock);
        g_vendors = std::move(found);
    }

    std::vector<Vendor> Vendors() {
        std::scoped_lock lock(g_vendorLock);
        return g_vendors;
    }

    bool IsVendor(const RE::Actor* a_actor) {
        const auto* base = a_actor ? a_actor->GetActorBase() : nullptr;
        if (!base) {
            return false;
        }
        std::scoped_lock lock(g_vendorLock);
        return std::any_of(g_vendors.begin(), g_vendors.end(),
                           [&](const Vendor& v) { return v.npc == base->GetFormID(); });
    }
}
