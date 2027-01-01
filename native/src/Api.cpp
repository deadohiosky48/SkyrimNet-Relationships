#include "Api.h"

#include "PCH.h"

#include "GrownUp.h"
#include "Stories.h"
#include "Together.h"
#include "Upbringing.h"

#include "Dashboard.h"
#include "Dates.h"
#include "Display.h"
#include "Family.h"
#include "Model.h"
#include "Settings.h"

#define SNREL_API_NO_LOADER
#include "SkyrimNetRelationships/SNRelationships_API.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <shared_mutex>
#include <thread>
#include <unordered_map>
#include <vector>

namespace SNRom::Api {

    namespace {

        namespace P = SNREL_API;

        // ---- state ----------------------------------------------------------
        // ANY-THREAD READS (2.7). Written only on the game thread (SKSE tasks,
        // and Reset at the load message), read from anywhere: g_last under
        // g_valuesLock, the family copy under g_kinLock, the listeners under
        // g_listenersLock. No lock is held while a listener runs.
        std::atomic<bool>                     g_ready{ false };
        std::shared_mutex                     g_valuesLock;
        std::map<std::uint32_t, P::Values>    g_last;  // what listeners last saw
        struct Listener {
            std::uint32_t handle;
            P::ChangeFn   fn;
            void*         user;
        };
        std::mutex            g_listenersLock;
        std::vector<Listener> g_listeners;
        std::uint32_t         g_nextHandle = 1;

        // What each person is to the player (KinToPlayer), as the JSON text
        // the caller gets. Built from Family::Tree on the game thread.
        std::shared_mutex                               g_kinLock;
        std::unordered_map<std::uint32_t, std::string>  g_kinText;
        bool                                            g_kinBuilt = false;
        // The significant dates (ListDates, 2.7), as the JSON text the caller
        // gets; built with the family copy, under the same lock.
        std::string                                     g_datesText;
        std::atomic<bool>                               g_kinQueued{ false };

        // MOMENT SIGNALS (2.7), for other mods to hear. A name once sent is
        // never changed; this turns them all off at once if one ever must
        // not ship.
        constexpr bool kSignalsOn = true;

        void Notify(std::uint32_t a_formId, std::uint32_t a_changed) {
            std::vector<Listener> listeners;
            {
                const std::scoped_lock lock{ g_listenersLock };
                listeners = g_listeners;  // a listener may remove itself
            }
            for (const auto& l : listeners) {
                l.fn(a_formId, a_changed, l.user);
            }
        }

        void Post(std::function<void()> a_task) {
            if (auto* tasks = SKSE::GetTaskInterface()) {
                tasks->AddTask(std::move(a_task));
            }
        }

        // SNRom_Decorators.PhysicalOk, from the pushed values: the gate is
        // closed by anything that forecloses romance, opens at the tier the
        // disposition asks for (Confidant for ROMANTIC, and then only once
        // sparked or engaged), by points banked short of Lover, or by
        // attraction above the bypass bar.
        bool Gate(const Model::Numbers& n, std::int32_t a_applicability, std::int32_t a_commitment) {
            if (a_applicability != 0) {
                return false;
            }
            std::int32_t minTier = n[Model::kPhysMinTier];
            if (minTier < 0) {
                return false;
            }
            // Closed below Stranger, attraction or not (2.2, WP-N).
            if (n[Model::kTier] < 0) {
                return false;
            }
            const auto rank = n[Model::kIntimacy];
            if (rank >= 1) {
                if (n[Model::kSparked] != 1 && a_commitment < 2) {
                    return false;
                }
                if (rank == 1) {
                    minTier = 3;
                }
            }
            if (n[Model::kTier] >= minTier) {
                return true;
            }
            const auto banked = n[Model::kBanked];
            if (banked > 0 && (n[Model::kPoints] + banked) / 500 >= minTier) {
                return true;
            }
            if (n[Model::kAttrBypass] == 1) {
                const float ratio = static_cast<float>(n[Model::kAttractionMilli]) / 1000.0f;
                if (ratio > 0.0f && ratio >= Settings::AttractionBypassRatio()) {
                    return true;
                }
            }
            return false;
        }

        std::optional<P::Values> Compute(std::uint32_t a_formId) {
            const auto id = static_cast<std::int32_t>(a_formId);
            const auto numbers = Model::Get().NumbersOf(id);
            if (!numbers) {
                return std::nullopt;
            }
            const auto& n = *numbers;
            const auto  engine = Dashboard::EngineFactsOf(id);
            const auto  batch = Model::Get().Facts();
            const Display::StoredFacts stored{ n[Model::kOrientation], n[Model::kOrientationBasis],
                                               n[Model::kPlayerKin] != 0 };
            const auto commitment = Display::Commitment(id, engine, batch);
            const auto applicability = Display::Applicability(id, engine, batch, stored, Dashboard::PlayerSexNow());

            P::Values v{};
            v.size = sizeof(P::Values);
            v.formId = a_formId;
            // 0-5, as the header promises: a reader may look names up by
            // tier. Below Stranger (2.2) points go negative and tier reads 0.
            v.tier = std::clamp(n[Model::kTier], 0, 5);
            v.points = n[Model::kPoints];
            v.sparked = n[Model::kSparked];
            v.stance = n[Model::kStance];
            v.romanceEnded = n[Model::kEndedAt] >= 0 ? 1 : 0;
            v.endedAtMinutes = n[Model::kEndedAt];
            v.commitment = commitment;
            v.orientation = n[Model::kOrientation];
            v.orientationBasis = n[Model::kOrientationBasis];
            v.intimacyRank = n[Model::kIntimacy];
            v.intimacyGate = Gate(n, applicability, commitment) ? 1 : 0;
            v.followingSinceMinutes = n[Model::kFirstSeenFollowing];
            // 2.2 (WP-N): the signed tier, -3 Enemy to 5. tier stays 0-5.
            v.standing = std::clamp(n[Model::kTier], -3, 5);
            return v;
        }

        std::uint32_t Diff(const P::Values& a, const P::Values& b) {
            std::uint32_t m = 0;
            if (a.tier != b.tier) m |= P::kTier;
            if (a.points != b.points) m |= P::kPoints;
            if (a.sparked != b.sparked) m |= P::kSparked;
            if (a.stance != b.stance) m |= P::kStance;
            if (a.romanceEnded != b.romanceEnded || a.endedAtMinutes != b.endedAtMinutes) m |= P::kRomanceEnded;
            if (a.commitment != b.commitment) m |= P::kCommitment;
            if (a.orientation != b.orientation || a.orientationBasis != b.orientationBasis) m |= P::kOrientation;
            if (a.intimacyRank != b.intimacyRank) m |= P::kIntimacyRank;
            if (a.intimacyGate != b.intimacyGate) m |= P::kIntimacyGate;
            if (a.followingSinceMinutes != b.followingSinceMinutes) m |= P::kFollowingSince;
            if (a.standing != b.standing) m |= P::kStanding;
            return m;
        }

        constexpr std::uint32_t kAllValues = P::kTier | P::kPoints | P::kSparked | P::kStance | P::kRomanceEnded |
                                             P::kCommitment | P::kOrientation | P::kIntimacyRank | P::kIntimacyGate |
                                             P::kFollowingSince | P::kStanding;

        // Brings g_last up to date for one person and says what changed. Quiet
        // until Loaded: the load-time publish is announced once, as kReloaded.
        // The moments a change of values means (plan I2): a spark, the
        // romantic question answered, the bond crossing a tier, a romance
        // ended. Only for someone already enrolled, and never in the publish
        // after a load (g_ready is false then).
        void SignalsFrom(std::uint32_t a_formId, const P::Values& a_was, const P::Values& a_now) {
            const auto id = static_cast<std::int32_t>(a_formId);
            if (a_was.sparked != 1 && a_now.sparked == 1) {
                Signal("SNRom_Spark", id);
            }
            if (a_now.stance != a_was.stance && a_now.stance != 0) {
                Signal("SNRom_QuestionAnswered", id,
                       { { "question", "romance" }, { "answer", a_now.stance > 0 ? "yes" : "no" } });
            }
            if (a_now.standing != a_was.standing) {
                Signal("SNRom_TierChanged", id, { { "tier", a_now.standing }, { "was", a_was.standing } });
            }
            if (a_was.romanceEnded != 1 && a_now.romanceEnded == 1) {
                Signal("SNRom_RomanceEnded", id);
            }
        }

        void Recompute(std::uint32_t a_formId) {
            auto                     now = Compute(a_formId);
            std::uint32_t            changed = 0;
            std::optional<P::Values> was;
            {
                const std::unique_lock lock{ g_valuesLock };
                const auto             it = g_last.find(a_formId);
                if (now && it == g_last.end()) {
                    changed = P::kEnrolled | kAllValues;
                    g_last.emplace(a_formId, *now);
                } else if (!now && it != g_last.end()) {
                    changed = P::kUnenrolled;
                    g_last.erase(it);
                } else if (now) {
                    changed = Diff(it->second, *now);
                    was = it->second;
                    it->second = *now;
                }
            }
            if (changed && g_ready) {
                if (was && now) {
                    SignalsFrom(a_formId, *was, *now);
                }
                Notify(a_formId, changed);
            }
        }

        void RecomputeAll() {
            std::vector<std::uint32_t> ids;
            {
                const std::shared_lock lock{ g_valuesLock };
                for (const auto& [id, values] : g_last) {
                    ids.push_back(id);
                }
            }
            for (const auto id : Model::Get().FormIds()) {
                ids.push_back(static_cast<std::uint32_t>(id));
            }
            std::sort(ids.begin(), ids.end());
            ids.erase(std::unique(ids.begin(), ids.end()), ids.end());
            for (const auto id : ids) {
                Recompute(id);
            }
        }

        // ---- the family copy (version 2) ------------------------------------

        struct Relation {
            int           rank;        // closest first
            const char*   relation;
            std::uint32_t via;
            int           generation;
            bool          adopted;
            std::string   status;
        };

        std::uint32_t IdOf(const nlohmann::json& a_person) {
            return a_person.is_object() ? a_person.value("formId", std::uint32_t{ 0 }) : 0;
        }

        // What everyone in the family tree is to the player, from
        // Family::Tree: the same record the dashboard's tree draws, so the API
        // and the tree never disagree. Game thread.
        std::unordered_map<std::uint32_t, std::vector<Relation>> Relations() {
            std::unordered_map<std::uint32_t, std::vector<Relation>> out;
            const auto add = [&](std::uint32_t a_id, Relation a_r) {
                if (a_id && a_id != 0x14) {
                    out[a_id].push_back(std::move(a_r));
                }
            };
            const auto late = [](const nlohmann::json& a_person) {
                return a_person.value("dead", false) ? "late" : "";
            };
            // The player's descendants, as deep as the tree goes.
            std::function<void(const nlohmann::json&, int, std::uint32_t)> walk =
                [&](const nlohmann::json& a_person, int a_generation, std::uint32_t a_via) {
                    const auto id = IdOf(a_person);
                    add(id, { a_generation == 1 ? 2 : 3, a_generation == 1 ? "child" : "grandchild", a_via, a_generation,
                              a_generation == 1 && a_person.value("kind", std::string{}) == "adopted", late(a_person) });
                    if (const auto kids = a_person.find("children"); kids != a_person.end() && kids->is_array()) {
                        for (const auto& k : *kids) {
                            walk(k, a_generation + 1, id);
                        }
                    }
                };
            const auto tree = Family::Tree(false);
            const auto partners = tree.find("partners");
            if (partners == tree.end() || !partners->is_array()) {
                return out;
            }
            for (const auto& p : *partners) {
                const auto pid = IdOf(p);
                const auto status = p.value("status", std::string{});
                const bool wed = status == "married" || status == "separated";
                // "late" in the tree: died while married (or engaged).
                if (wed || status == "late") {
                    add(pid, { 0, "spouse", 0, 1, false, status });
                } else if (status == "engaged") {
                    add(pid, { 1, "engaged", 0, 1, false, p.value("dead", false) ? "late" : "engaged" });
                } else if (status == "divorced") {
                    add(pid, { 8, "former_spouse", 0, 1, false, late(p)[0] ? "late" : "divorced" });
                }
                std::uint32_t shared = 0;
                bool          anyChild = false;
                if (const auto kids = p.find("children"); kids != p.end() && kids->is_array()) {
                    for (const auto& k : *kids) {
                        anyChild = true;
                        if (!shared) {
                            shared = IdOf(k);
                        }
                        walk(k, 1, pid);
                    }
                }
                if (anyChild) {
                    add(pid, { 4, "coparent", shared, 1, false, late(p) });
                }
                if (!wed) {
                    continue;
                }
                if (const auto theirs = p.find("theirs"); theirs != p.end() && theirs->is_array()) {
                    for (const auto& t : *theirs) {
                        add(IdOf(t), { 5, "stepchild", pid, 1, false, late(t) });
                    }
                }
                if (const auto elders = p.find("elders"); elders != p.end() && elders->is_array() && !elders->empty() &&
                                                          (*elders)[0].is_array()) {
                    for (const auto& e : (*elders)[0]) {
                        add(IdOf(e), { 6, "parent_in_law", pid, 1, false, late(e) });
                    }
                }
                if (const auto sibs = p.find("siblings"); sibs != p.end() && sibs->is_array()) {
                    for (const auto& x : *sibs) {
                        add(IdOf(x), { 7, "sibling_in_law", pid, 1, false, late(x) });
                    }
                }
            }
            return out;
        }

        void RebuildFamily() {
            auto relations = Relations();
            std::unordered_map<std::uint32_t, std::string> text;
            for (auto& [id, list] : relations) {
                std::stable_sort(list.begin(), list.end(), [](const Relation& a, const Relation& b) {
                    return a.rank != b.rank ? a.rank < b.rank : a.generation < b.generation;
                });
                auto arr = nlohmann::json::array();
                std::vector<std::pair<std::string, std::uint32_t>> seen;
                for (const auto& r : list) {
                    if (std::ranges::find(seen, std::pair{ std::string{ r.relation }, r.via }) != seen.end()) {
                        continue;
                    }
                    seen.emplace_back(r.relation, r.via);
                    arr.push_back({ { "relation", r.relation },
                                    { "via", r.via },
                                    { "generation", r.generation },
                                    { "adopted", r.adopted },
                                    { "status", r.status } });
                }
                text.emplace(id, arr.dump());
            }
            const auto count = text.size();
            const auto dates = Dates::Significant();
            auto       datesText = dates.dump();
            {
                const std::unique_lock lock{ g_kinLock };
                g_kinText = std::move(text);
                g_datesText = std::move(datesText);
                g_kinBuilt = true;
            }
            SKSE::log::info("Read API: the family copy rebuilt, {} people related to the player, {} dates", count,
                            dates.size());
        }

        // ---- the exported interface ----------------------------------------
        bool IsReady() { return g_ready.load(); }

        bool GetValues(std::uint32_t a_formId, P::Values* a_out) {
            if (!g_ready || !a_out || a_out->size < sizeof(std::uint32_t) * 2) {
                return false;
            }
            const std::shared_lock lock{ g_valuesLock };
            const auto             it = g_last.find(a_formId);
            if (it == g_last.end()) {
                return false;
            }
            const auto size = std::min<std::size_t>(a_out->size, sizeof(P::Values));
            const auto keep = a_out->size;
            std::memcpy(a_out, &it->second, size);
            a_out->size = keep;
            return true;
        }

        std::uint32_t ListEnrolled(std::uint32_t* a_out, std::uint32_t a_capacity) {
            if (!g_ready) {
                return 0;
            }
            const std::shared_lock lock{ g_valuesLock };
            std::uint32_t          i = 0;
            for (const auto& [id, values] : g_last) {
                if (a_out && i < a_capacity) {
                    a_out[i] = id;
                }
                ++i;
            }
            return i;
        }

        std::uint32_t AddListener(P::ChangeFn a_fn, void* a_user) {
            if (!a_fn) {
                return 0;
            }
            const std::scoped_lock lock{ g_listenersLock };
            const auto             handle = g_nextHandle++;
            g_listeners.push_back({ handle, a_fn, a_user });
            return handle;
        }

        void RemoveListener(std::uint32_t a_handle) {
            const std::scoped_lock lock{ g_listenersLock };
            std::erase_if(g_listeners, [a_handle](const Listener& l) { return l.handle == a_handle; });
        }

        std::uint32_t KinToPlayer(std::uint32_t a_formId, char* a_out, std::uint32_t a_size) {
            if (!g_ready) {
                return 0;
            }
            static const std::string kNone = "[]";
            const std::shared_lock lock{ g_kinLock };
            if (!g_kinBuilt) {
                return 0;
            }
            const auto  it = g_kinText.find(a_formId);
            const auto& text = it == g_kinText.end() ? kNone : it->second;
            const auto  need = static_cast<std::uint32_t>(text.size() + 1);
            if (a_out && a_size >= need) {
                std::memcpy(a_out, text.c_str(), need);
            } else if (a_out && a_size > 0) {
                a_out[0] = '\0';  // never half an answer
            }
            return need;
        }

        std::uint32_t ListDates(char* a_out, std::uint32_t a_size) {
            if (!g_ready) {
                return 0;
            }
            const std::shared_lock lock{ g_kinLock };
            if (!g_kinBuilt) {
                return 0;
            }
            const auto need = static_cast<std::uint32_t>(g_datesText.size() + 1);
            if (a_out && a_size >= need) {
                std::memcpy(a_out, g_datesText.c_str(), need);
            } else if (a_out && a_size > 0) {
                a_out[0] = '\0';  // never half an answer
            }
            return need;
        }

        const P::Api1 g_api1{ P::kApiVersion1, IsReady, GetValues, ListEnrolled, AddListener, RemoveListener };
        const P::Api2 g_api2{ P::kApiVersion2, IsReady,        GetValues, ListEnrolled,
                              AddListener,     RemoveListener, KinToPlayer, ListDates };

        // KINSHIP'S FAMILY EVENTS rebuild the family copy: a child recorded,
        // or grown up. Any SNKin_ event but the bio refresh, so names Kinship
        // adds later (its working SNKin_BirthRecorded, SNKin_StageReached)
        // are heard without a change here.
        class KinshipSink final : public RE::BSTEventSink<SKSE::ModCallbackEvent> {
        public:
            RE::BSEventNotifyControl ProcessEvent(const SKSE::ModCallbackEvent* a_event,
                                                  RE::BSTEventSource<SKSE::ModCallbackEvent>*) override {
                if (a_event) {
                    const std::string_view name{ a_event->eventName.c_str() };
                    if (name.starts_with("SNKin_") && name != "SNKin_RefreshBio") {
                        FamilyChanged();
                        // 2.8. The bond first: the child's body is about to be
                        // deleted. NOTHING ESCAPES into whoever sent it.
                        try {
                            GrownUp::HeardKinship(name.data(), a_event->strArg.c_str());
                            Upbringing::HeardKinship(name.data(), a_event->strArg.c_str());
                        } catch (const std::exception& e) {
                            SKSE::log::error("Kinship's {} could not be read: {}", name, e.what());
                        }
                    } else {
                        try {
                            Stories::HeardEvent(name.data(), a_event->strArg.c_str());
                        } catch (const std::exception& e) {
                            SKSE::log::error("{} could not be read: {}", name, e.what());
                        }
                        Together::HeardEvent(name.data(), a_event->strArg.c_str(), a_event->numArg);
                    }
                }
                return RE::BSEventNotifyControl::kContinue;
            }
        };
    }

    void Register() {
        static KinshipSink sink;
        if (auto* source = SKSE::GetModCallbackEventSource()) {
            source->AddEventSink(&sink);
        }
    }

    void FamilyChanged() {
        if (g_kinQueued.exchange(true)) {
            return;  // a rebuild is already on its way
        }
        Post([]() {
            g_kinQueued = false;
            if (g_ready) {
                RebuildFamily();
            }
        });
    }

    void Signal(const char* a_name, std::int32_t a_formId, nlohmann::json a_facts) {
        if constexpr (!kSignalsOn) {
            return;
        }
        auto text = a_facts.is_null() ? std::string{ "{}" } : a_facts.dump();
        Post([name = std::string(a_name), a_formId, text = std::move(text)]() {
            auto* form = a_formId ? RE::TESForm::LookupByID(static_cast<RE::FormID>(a_formId)) : nullptr;
            SKSE::ModCallbackEvent event{ RE::BSFixedString(name), RE::BSFixedString(text), 0.0f, form };
            if (auto* source = SKSE::GetModCallbackEventSource()) {
                source->SendEvent(&event);
            }
        });
    }

    void Changed(std::int32_t a_formId) {
        Post([id = static_cast<std::uint32_t>(a_formId)]() { Recompute(id); });
    }

    void ChangedAll() {
        Post([]() { RecomputeAll(); });
        FamilyChanged();
    }

    void Loaded(std::int32_t a_count) {
        Post([a_count]() {
            g_ready = false;  // the publish is announced once, not per person
            RecomputeAll();
            g_ready = true;
            RebuildFamily();
            std::size_t enrolled = 0;
            std::size_t listeners = 0;
            std::vector<std::uint32_t> everyone;
            {
                const std::shared_lock lock{ g_valuesLock };
                enrolled = g_last.size();
                for (const auto& [id, values] : g_last) {
                    everyone.push_back(static_cast<std::uint32_t>(id));
                }
            }
            // 2.8: moments together start now for a bond from before them.
            Together::BeginAll(everyone);
            Upbringing::Refresh();
            {
                const std::scoped_lock lock{ g_listenersLock };
                listeners = g_listeners.size();
            }
            SKSE::log::info("Read API: {} enrolled published ({} pushed), {} listener(s) told", enrolled, a_count,
                            listeners);
            Notify(0, P::kReloaded);
        });
    }

    const void* Request(std::uint32_t a_version) {
        return a_version == SNREL_API::kApiVersion1   ? static_cast<const void*>(&g_api1) :
               a_version == SNREL_API::kApiVersion2   ? static_cast<const void*>(&g_api2) :
                                                        nullptr;
    }

    void SelfTest() {
        Post([]() {
            const HMODULE mod = GetModuleHandleW(L"SkyrimNetRelationships.dll");
            using RequestFn = const void* (*)(std::uint32_t);
            const auto request = mod ? reinterpret_cast<RequestFn>(GetProcAddress(mod, "SNRelationships_RequestApi"))
                                     : nullptr;
            const auto* api = request ? static_cast<const P::Api1*>(request(P::kApiVersion1)) : nullptr;
            if (!api) {
                SKSE::log::error("API self-test: SNRelationships_RequestApi(1) not found or null");
                return;
            }
            const auto count = api->ListEnrolled(nullptr, 0);
            std::vector<std::uint32_t> ids(count);
            api->ListEnrolled(ids.data(), count);
            SKSE::log::info("API self-test: IsReady {}, {} enrolled", api->IsReady(), count);
            for (std::size_t i = 0; i < ids.size() && i < 5; ++i) {
                P::Values v{};
                v.size = sizeof(v);
                if (api->GetValues(ids[i], &v)) {
                    const auto facts = Dashboard::EngineFactsOf(static_cast<std::int32_t>(ids[i]));
                    SKSE::log::info("API self-test: {:08X} {} tier {} points {} sparked {} stance {} ended {} "
                                    "commitment {} orientation {}/{} intimacy {} gate {} followingSince {}",
                                    v.formId, facts.name, v.tier, v.points, v.sparked, v.stance, v.romanceEnded,
                                    v.commitment, v.orientation, v.orientationBasis, v.intimacyRank, v.intimacyGate,
                                    v.followingSinceMinutes);
                }
            }
            static std::uint32_t listener = 0;
            if (!listener) {
                listener = api->AddListener(
                    [](std::uint32_t a_formId, std::uint32_t a_changed, void*) {
                        const auto name = a_formId ? Dashboard::EngineFactsOf(static_cast<std::int32_t>(a_formId)).name
                                                   : std::string{ "(everyone)" };
                        SKSE::log::info("API self-test listener: {:08X} {} changed 0x{:X}", a_formId, name, a_changed);
                    },
                    nullptr);
                SKSE::log::info("API self-test: listener {} installed; changes are logged from now on", listener);
            }
            // VERSION 2 FROM A THREAD OF ITS OWN (2.7): as a background caller
            // would read it. Names are looked up here, on the game thread.
            std::vector<std::pair<std::uint32_t, std::string>> family;
            {
                const std::shared_lock lock{ g_kinLock };
                for (const auto& [id, text] : g_kinText) {
                    family.emplace_back(id, "");
                }
            }
            std::ranges::sort(family);
            if (family.size() > 60) {
                family.resize(60);
            }
            for (auto& [id, name] : family) {
                auto*       form = RE::TESForm::LookupByID(static_cast<RE::FormID>(id));
                auto*       person = form ? form->As<RE::Actor>() : nullptr;
                const char* n = person ? person->GetDisplayFullName() : form ? form->GetName() : nullptr;
                name = n ? n : "";
            }
            std::thread([request, family = std::move(family)]() {
                const auto* api2 = static_cast<const P::Api2*>(request(P::kApiVersion2));
                if (!api2) {
                    SKSE::log::error("API self-test: SNRelationships_RequestApi(2) is null");
                    return;
                }
                const auto count = api2->ListEnrolled(nullptr, 0);
                SKSE::log::info("API self-test v2 (own thread): IsReady {}, {} enrolled, {} in the family copy",
                                api2->IsReady(), count, family.size());
                std::string text;
                for (const auto& [id, name] : family) {
                    const auto need = api2->KinToPlayer(id, nullptr, 0);
                    text.assign(need, '\0');
                    const auto got = need ? api2->KinToPlayer(id, text.data(), need) : 0;
                    if (got != need) {
                        SKSE::log::warn("API self-test v2: {:08X} {} changed between the calls", id, name);
                        continue;
                    }
                    text.resize(need ? need - 1 : 0);
                    SKSE::log::info("API self-test v2: {:08X} {}: {}", id, name, text);
                }
                const auto stranger = api2->KinToPlayer(0x14, nullptr, 0);
                SKSE::log::info("API self-test v2: the player asked about themselves needs {} bytes (\"[]\" is 3)",
                                stranger);
                const auto dateNeed = api2->ListDates(nullptr, 0);
                std::string dates(dateNeed, '\0');
                if (dateNeed && api2->ListDates(dates.data(), dateNeed) == dateNeed) {
                    dates.resize(dateNeed - 1);
                    SKSE::log::info("API self-test v2: ListDates {} bytes: {}", dateNeed - 1, dates);
                } else {
                    SKSE::log::warn("API self-test v2: ListDates answered {} bytes and no list", dateNeed);
                }
            }).detach();
        });
    }

    void Reset() {
        // Called from the load message, which need not be the thread SKSE
        // tasks run on (seen on SE): hence the locks.
        bool had = g_ready;
        g_ready = false;
        {
            const std::unique_lock lock{ g_valuesLock };
            had = had || !g_last.empty();
            g_last.clear();
        }
        {
            const std::unique_lock lock{ g_kinLock };
            g_kinText.clear();
            g_datesText.clear();
            g_kinBuilt = false;
        }
        if (had) {
            Notify(0, P::kUnloaded);
        }
    }
}

// The one export other plugins look up (SNREL_API::RequestApi1). An unknown
// version is null, never a guess.
extern "C" __declspec(dllexport) const void* SNRelationships_RequestApi(std::uint32_t a_version) {
    return SNRom::Api::Request(a_version);
}
