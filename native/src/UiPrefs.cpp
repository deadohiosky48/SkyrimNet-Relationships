#include "UiPrefs.h"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <mutex>

namespace SNRom::UiPrefs {

    namespace {

        namespace fs = std::filesystem;
        using json = nlohmann::json;

        // Relative to the game's folder, as blocked_factions.json is. No
        // release ships this file.
        const fs::path kFile{ "Data/SKSE/Plugins/SkyrimNet Relationships/dashboard.json" };

        std::mutex  g_lock;
        std::string g_theme{ kThemes[0] };
        double      g_scale = 1.0;
        bool        g_haveFile = false;  // read from disk, or written once

        bool Known(const std::string& a_theme) {
            return std::any_of(std::begin(kThemes), std::end(kThemes),
                               [&](const char* t) { return a_theme == t; });
        }

        double Clamp(double a_scale) {
            if (!std::isfinite(a_scale)) {
                return 1.0;
            }
            return std::clamp(a_scale, kMinScale, kMaxScale);
        }

        // Under g_lock.
        void SaveLocked() {
            std::error_code ec;
            fs::create_directories(kFile.parent_path(), ec);
            std::ofstream out(kFile, std::ios::binary | std::ios::trunc);
            if (!out) {
                SKSE::log::warn("Dashboard look: could not write {}", kFile.generic_string());
                return;
            }
            out << json{ { "theme", g_theme }, { "scale", g_scale } }.dump(2);
            g_haveFile = true;
        }
    }

    void Load() {
        const std::scoped_lock lock{ g_lock };
        std::ifstream          in(kFile, std::ios::binary);
        if (!in) {
            SKSE::log::info("Dashboard look: no dashboard.json yet; Hearth at 100% until one is chosen");
            return;
        }
        const auto j = json::parse(in, nullptr, false);
        if (j.is_discarded() || !j.is_object()) {
            SKSE::log::warn("Dashboard look: dashboard.json could not be read; Hearth at 100%");
            return;
        }
        const auto theme = j.value("theme", std::string{});
        g_theme = Known(theme) ? theme : kThemes[0];
        const auto scale = j.find("scale");
        g_scale = scale != j.end() && scale->is_number() ? Clamp(scale->get<double>()) : 1.0;
        g_haveFile = true;
        SKSE::log::info("Dashboard look: {} at {}%", g_theme, std::lround(g_scale * 100));
    }

    std::string Theme() {
        const std::scoped_lock lock{ g_lock };
        return g_theme;
    }

    double Scale() {
        const std::scoped_lock lock{ g_lock };
        return g_scale;
    }

    std::string Set(std::optional<std::string> a_theme, std::optional<double> a_scale) {
        const std::scoped_lock lock{ g_lock };
        bool                   changed = false;
        if (a_theme) {
            if (!Known(*a_theme)) {
                return "That theme is not one this dashboard knows.";
            }
            if (*a_theme != g_theme) {
                g_theme = *a_theme;
                changed = true;
            }
        }
        if (a_scale) {
            const auto scale = Clamp(*a_scale);
            if (std::abs(scale - g_scale) > 0.001) {
                g_scale = scale;
                changed = true;
            }
        }
        if (changed || !g_haveFile) {
            SaveLocked();
            SKSE::log::info("Dashboard look: {} at {}%", g_theme, std::lround(g_scale * 100));
        }
        return {};
    }

    void MigrateFrom(std::int32_t a_scale, std::int32_t a_textSize) {
        const std::scoped_lock lock{ g_lock };
        // ON DISK, not g_haveFile: the settings may be read before Load runs
        // at kDataLoaded, and a file the player's choice is in must never be
        // overwritten by the old settings on the next launch.
        std::error_code ec;
        if (g_haveFile || fs::exists(kFile, ec)) {
            return;
        }
        // Auto followed the screen, as the new scale always does, so it is
        // 100%; a fixed percent is kept as it was. The text size multiplied
        // the text on top, which the one Size now does for everything.
        const double scale = a_scale > 0 ? a_scale / 100.0 : 1.0;
        const double text = a_textSize == 2 ? 1.3 : a_textSize == 1 ? 1.15 : 1.0;
        g_scale = Clamp(scale * text);
        SaveLocked();
        SKSE::log::info("Dashboard look: carried over from the old settings (scale {}, text size {}) as {}%",
                        a_scale > 0 ? std::to_string(a_scale) + "%" : std::string("Auto"),
                        a_textSize == 2 ? "Larger" : a_textSize == 1 ? "Large" : "Normal", std::lround(g_scale * 100));
    }
}
