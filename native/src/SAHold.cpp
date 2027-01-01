#include "SAHold.h"

#include "PCH.h"

#include <algorithm>
#include <atomic>
#include <map>
#include <mutex>
#include <string>

#include <Windows.h>

namespace SNRom::SAHold {

    namespace {

        // SeverActions' API/NATIVE_API.md: frozen signatures, any thread.
        using VersionFn = std::uint32_t (*)();
        using HoldFn = std::uint32_t (*)(std::uint32_t, const char*, const char*);
        using ReleaseFn = std::uint32_t (*)(std::uint32_t, const char*);

        // Our name on SA's page ("relationships", as SA shows owners in
        // lower case).
        constexpr const char* kOwner = "Relationships";

        std::atomic<std::uint32_t> g_version{ 0 };
        HoldFn                     g_hold = nullptr;
        ReleaseFn                  g_release = nullptr;

        struct Entry {
            std::uint32_t why = 0;     // Reason bits
            bool          held = false;  // SA said yes
        };
        std::mutex                        g_lock;
        std::map<std::uint32_t, Entry>    g_entries;

        constexpr std::uint32_t kVersion = 1;

        // The reason the player reads, the one that matters most.
        const char* Words(std::uint32_t a_why) {
            if (a_why & kWatching) {
                return "at the wedding";
            }
            if (a_why & kBrought) {
                return "brought along to the wedding";
            }
            if (a_why & kReception) {
                return "staying for the wedding reception";
            }
            if (a_why & kGoing) {
                return "on their way to the wedding";
            }
            if (a_why & kWalking) {
                return "walking with you";
            }
            return "";
        }

        std::string NameOf(std::uint32_t a_formId) {
            auto*       form = RE::TESForm::LookupByID(a_formId);
            auto*       person = form ? form->As<RE::Actor>() : nullptr;
            const char* name = person ? person->GetDisplayFullName() : form ? form->GetName() : nullptr;
            return name && *name ? name : "someone";
        }

        // SA told, under the lock. Logged each time.
        bool Tell(std::uint32_t a_formId, Entry& a_entry) {
            if (!g_hold) {
                return false;
            }
            const auto rc = g_hold(a_formId, kOwner, Words(a_entry.why));
            a_entry.held = rc != 0;
            SKSE::log::info("SA hold: {} ({:08X}) {} - {} (rc {})", NameOf(a_formId), a_formId,
                            a_entry.held ? "held" : "REFUSED", Words(a_entry.why), rc);
            return a_entry.held;
        }

        void LetGo(std::uint32_t a_formId, const Entry& a_entry, const char* a_when) {
            if (!a_entry.held || !g_release) {
                return;
            }
            const auto rc = g_release(a_formId, kOwner);
            SKSE::log::info("SA hold: {} ({:08X}) released{} (rc {})", NameOf(a_formId), a_formId, a_when, rc);
        }
    }

    void Resolve() {
        const HMODULE sa = GetModuleHandleW(L"SeverActionsNative.dll");
        const auto    version = sa ? reinterpret_cast<VersionFn>(GetProcAddress(sa, "SAAPI_GetVersion")) : nullptr;
        const auto    v = version ? version() : 0u;
        g_version = v;
        if (v >= 4) {
            g_hold = reinterpret_cast<HoldFn>(GetProcAddress(sa, "SAAPI_HoldActor"));
            g_release = reinterpret_cast<ReleaseFn>(GetProcAddress(sa, "SAAPI_ReleaseActor"));
        }
        if (!sa) {
            SKSE::log::info("SA hold: SeverActions is not installed; wedding guests are not held from it");
        } else if (!g_hold || !g_release) {
            SKSE::log::info("SA hold: SeverActions' native API is version {}; the hold needs 4 (SeverActions 4.9.2 "
                            "or later), so wedding guests are not held from it",
                            v);
            g_hold = nullptr;
            g_release = nullptr;
        } else {
            SKSE::log::info("SA hold: SeverActions' native API {}; wedding guests are held from it", v);
        }
    }

    std::uint32_t Version() {
        return g_version.load();
    }

    bool Available() {
        return g_hold != nullptr && g_release != nullptr;
    }

    bool Hold(std::uint32_t a_formId, std::uint32_t a_why) {
        if (!a_formId || !a_why || !Available()) {
            return false;
        }
        const std::scoped_lock lock{ g_lock };
        auto&                  entry = g_entries[a_formId];
        const auto             was = entry.why;
        entry.why |= a_why;
        // Already held for this, and the words the player reads unchanged.
        if (entry.held && std::string_view(Words(was)) == Words(entry.why)) {
            return true;
        }
        const bool before = entry.held;
        if (!Tell(a_formId, entry)) {
            if (!before) {
                g_entries.erase(a_formId);
                return false;
            }
            entry.held = true;  // a new reason refused; the hold SA has stands
        }
        return true;
    }

    void Release(std::uint32_t a_formId, std::uint32_t a_why) {
        if (!a_formId) {
            return;
        }
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_entries.find(a_formId);
        if (it == g_entries.end()) {
            return;
        }
        const auto was = it->second.why;
        it->second.why &= ~a_why;
        if (it->second.why == 0) {
            LetGo(a_formId, it->second, "");
            g_entries.erase(it);
        } else if (std::string_view(Words(was)) != Words(it->second.why)) {
            Tell(a_formId, it->second);
        }
    }

    void Sweep(const std::vector<std::uint32_t>& a_goers) {
        const std::scoped_lock lock{ g_lock };
        std::uint32_t          released = 0;
        std::uint32_t          kept = 0;
        for (auto it = g_entries.begin(); it != g_entries.end();) {
            const bool goer = std::ranges::find(a_goers, it->first) != a_goers.end();
            const auto keep = goer ? (it->second.why & (kGoing | kReception)) : 0u;
            if (keep == 0) {
                LetGo(it->first, it->second, " by the load sweep");
                it = g_entries.erase(it);
                ++released;
                continue;
            }
            if (keep != it->second.why) {
                it->second.why = keep;
                Tell(it->first, it->second);
            }
            ++kept;
            ++it;
        }
        SKSE::log::info("SA hold: load sweep released {}, kept {} on their way or at the reception", released, kept);
    }

    std::uint32_t HeldCount() {
        const std::scoped_lock lock{ g_lock };
        return static_cast<std::uint32_t>(
            std::ranges::count_if(g_entries, [](const auto& a_entry) { return a_entry.second.held; }));
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kVersion)) {
            SKSE::log::error("SA hold: the co-save record could not be opened");
            return;
        }
        const auto count = static_cast<std::uint32_t>(g_entries.size());
        a_intfc->WriteRecordData(count);
        for (const auto& [formId, entry] : g_entries) {
            a_intfc->WriteRecordData(formId);
            a_intfc->WriteRecordData(entry.why);
            a_intfc->WriteRecordData(entry.held);
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        g_entries.clear();
        if (a_version != kVersion) {
            SKSE::log::warn("SA hold: co-save record version {} is not {}; skipped", a_version, kVersion);
            return;
        }
        std::uint32_t count = 0;
        if (a_intfc->ReadRecordData(count) != sizeof(count)) {
            return;
        }
        for (std::uint32_t i = 0; i < count; ++i) {
            std::uint32_t formId = 0;
            Entry         entry;
            if (a_intfc->ReadRecordData(formId) != sizeof(formId) ||
                a_intfc->ReadRecordData(entry.why) != sizeof(entry.why) ||
                a_intfc->ReadRecordData(entry.held) != sizeof(entry.held)) {
                SKSE::log::error("SA hold: the co-save record ends early, after {} of {}", i, count);
                return;
            }
            RE::FormID resolved = 0;
            if (!a_intfc->ResolveFormID(formId, resolved) || resolved == 0) {
                continue;  // their plugin left the load order: SA drops its own hold too
            }
            g_entries[resolved] = entry;
        }
        SKSE::log::info("SA hold: {} held for a wedding when the game was saved", g_entries.size());
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        g_entries.clear();
    }
}
