#pragma once

#include <optional>
#include <string>

// THE DASHBOARD'S LOOK (2.7, the shared theme with Kinship): which theme is on
// and the player's Size, chosen in the window's settings popover and kept by
// the DLL in Data/SKSE/Plugins/SkyrimNet Relationships/dashboard.json, the same
// in every save. Our own file: Kinship keeps its own choice, never read here.
//
// Not in SkyrimNet's settings page, by the author's choice: the choice lives
// where its result can be seen. The old settings dashboardScale and
// dashboardTextSize are carried over ONCE, when this file does not yet exist
// (MigrateFrom), and are otherwise ignored.
//
// Every snapshot carries settings.theme and settings.scale, so the page has
// them on its first frame and never asks.
namespace SNRom::UiPrefs {

    // The themes theme.css defines; anything else is taken as the first.
    inline constexpr const char* kThemes[] = { "hearth", "ember", "dusk", "frost", "grove", "vellum" };
    inline constexpr double      kMinScale = 0.7;
    inline constexpr double      kMaxScale = 1.6;

    // At kDataLoaded: reads the file, if there is one.
    void Load();

    std::string Theme();
    double      Scale();

    // From the page. Either may be absent. Unknown themes are refused, sizes
    // clamped; the file is rewritten when anything changed. Returns "" when
    // taken, else why not.
    std::string Set(std::optional<std::string> a_theme, std::optional<double> a_scale);

    // The old settings, as Settings reads them (Dashboard::SetDisplay): scale 0
    // for Auto or a percent, text size 0 Normal, 1 Large, 2 Larger. Used only
    // while there is no file yet, then written to one.
    void MigrateFrom(std::int32_t a_scale, std::int32_t a_textSize);
}
