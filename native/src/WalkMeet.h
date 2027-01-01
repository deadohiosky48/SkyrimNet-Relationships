#pragma once

#include "WalkSpot.h"

// When the two of them stop on a walk: they turn to face each other, and go on
// side by side when the player does (the author, 2026-12-23). No game types,
// so it can be tried outside the game.
//
// A pause in the road is not a stop, so it waits a moment; they turn first and
// the player just after. While they stand there the walker keeps to where they
// are, not to a spot by the player's shoulder: that spot would swing round
// them as the player turned.
namespace SNRom::Walk {

    inline constexpr float kStopped = 1.2f;       // seconds standing before they turn
    inline constexpr float kPlayerAfter = 0.35f;  // and the player this much later
    inline constexpr float kMeetNear = 30.0f;     // closer than this has no direction
    inline constexpr float kMeetFar = 130.0f;
    inline constexpr float kMeetRate = 2.6f;      // radians a second, at most
    inline constexpr float kMeetEase = 5.0f;
    inline constexpr float kMeetStart = 0.2f;     // less than this is facing already
    inline constexpr float kMeetDone = 0.03f;

    struct Meeting {
        float stillFor{ 0.0f };
        bool  met{ false };
        float metFor{ 0.0f };
    };

    // a_playerStill: not moving, nor asking to. a_busy: with something or
    // someone else. Returns whether they are standing together.
    inline bool MeetFor(float a_dt, bool a_playerStill, bool a_going, float a_away, bool a_busy, Meeting& a_keep) {
        if (!a_playerStill) {
            a_keep = Meeting{};
            return false;
        }
        if (a_keep.met) {
            a_keep.metFor += a_dt;
            return true;
        }
        a_keep.stillFor = a_going || a_busy ? 0.0f : a_keep.stillFor + a_dt;
        a_keep.met = a_keep.stillFor > kStopped && a_away > kMeetNear && a_away < kMeetFar;
        return a_keep.met;
    }

    // One step of a turn on the spot. a_turning is kept between calls: a turn
    // once begun is finished, and none begins for a few degrees.
    inline float TurnFor(float a_dt, float a_facing, float a_to, bool& a_turning) {
        const float off = AngleBetween(a_facing, a_to);
        a_turning = std::abs(off) > (a_turning ? kMeetDone : kMeetStart);
        if (!a_turning) {
            return a_facing;
        }
        const float most = kMeetRate * a_dt;
        return a_facing + std::clamp(off * std::min(1.0f, kMeetEase * a_dt), -most, most);
    }
}
