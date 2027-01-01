#pragma once

#include <algorithm>

// WHEN A WALK HAS ENDED BY ITSELF (2.8, W3), apart from a fight (Walk.cpp,
// Fighting): hours went by, a door they did not come through, or the two of
// them too far apart to be walking together. No game calls, so it can be
// tried outside the game.
namespace SNRom::Walk {

    struct Straying {
        float day = -1.0f;   // the game's clock at the last look
        float apart = 0.0f;  // seconds in different places
        float strayed = 0.0f;  // seconds too far from each other
    };

    constexpr float kHoursWentBy = 0.03f;  // game days at one stroke: 43 minutes
    constexpr float kTooFar = 2500.0f;     // about 36 m
    constexpr float kApartFor = 30.0f;
    constexpr float kFarFor = 20.0f;

    // A DOOR. They mostly come through by themselves, within a second, whether
    // they follow the player or not; but not always (Greta stayed inside the
    // inn, then came through two gates, 2027-01-01). Whoever has not is brought
    // out after the player: as long after as they were behind, and never at
    // once. Seconds of play, or less than none when they were too far behind to
    // have been coming.
    constexpr float kDoorAtLeast = 2.0f;
    constexpr float kDoorAtMost = 8.0f;
    constexpr float kDoorPace = 150.0f;  // units a second
    inline float ThroughDoorAfter(float a_behind) {
        return a_behind > kTooFar ? -1.0f : std::clamp(a_behind / kDoorPace, kDoorAtLeast, kDoorAtMost);
    }

    // Why it is over, or null. a_dt: seconds of play since the last look.
    // Waiting, sleeping, a carriage and most fast travel move the clock at one
    // stroke; nothing else does.
    inline const char* OverBy(float a_dt, bool a_samePlace, float a_away, float a_day, Straying& a_s) {
        const float dt = std::clamp(a_dt, 0.0f, 1.0f);
        const float before = a_s.day;
        a_s.day = a_day;
        if (before >= 0.0f && a_day - before > kHoursWentBy) {
            return "hours went by";
        }
        a_s.apart = a_samePlace ? 0.0f : a_s.apart + dt;
        a_s.strayed = a_samePlace && a_away > kTooFar ? a_s.strayed + dt : 0.0f;
        if (a_s.apart >= kApartFor) {
            return "they did not come along";
        }
        if (a_s.strayed >= kFarFor) {
            return "they lost each other";
        }
        return nullptr;
    }
}
