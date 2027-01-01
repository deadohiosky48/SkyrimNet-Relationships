#include "IntelEngine.h"

#include "PCH.h"

#include <Windows.h>

namespace SNRom::IntelEngine {

    namespace {

        using json = nlohmann::json;
        using Id = std::uint32_t;

        // The first version of its table; a version is never changed in place.
        struct Api1 {
            Id version;
            Id (*Query)(Id, Id, Id, char*, Id) noexcept;
            Id (*Submit)(const char*, Id) noexcept;
        };
        constexpr Id kTask = 1;

        const Api1* Find() {
            const auto dll = GetModuleHandleW(L"IntelEngine.dll");
            using RequestFn = const void* (*)(Id);
            const auto  request = dll ? reinterpret_cast<RequestFn>(GetProcAddress(dll, "IntelEngine_RequestApi")) : nullptr;
            const auto* api = request ? static_cast<const Api1*>(request(1)) : nullptr;
            const bool  usable = api && api->version == 1 && api->Query;
            SKSE::log::info("IntelEngine: {}",
                            usable ? "asked who is busy with a story" : dll ? "too old to be asked (before 4.3)" : "not installed");
            return usable ? api : nullptr;
        }

        json Ask(Id a_what, Id a_actor) {
            static const Api1* api = Find();
            if (!api) {
                return {};
            }
            char       text[2048]{};
            const auto need = api->Query(a_what, a_actor, 0, text, sizeof(text));
            if (need == 0 || need > sizeof(text)) {
                return {};
            }
            auto answer = json::parse(text, nullptr, false);
            return answer.is_object() ? answer : json{};
        }
    }

    std::string Doing(std::uint32_t a_formId) {
        const auto answer = Ask(kTask, a_formId);
        const auto it = answer.find("status");
        const auto status = it != answer.end() && it->is_string() ? it->get<std::string>() : std::string{};
        return status == "free" ? std::string{} : status;
    }
}
