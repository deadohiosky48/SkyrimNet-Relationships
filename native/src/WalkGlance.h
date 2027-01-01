#pragma once

// When someone walking with the player looks over at them. Their head only:
// the body stays the way they are going (WalkSpot.h). No game types, so it can
// be tried outside the game.
//
// Speaking to the player, or being spoken to, brings a look soon and then on
// and off, as people do who are also watching the road. Walking in silence, a
// short one now and then. At a run, only while talking, and briefly.
//
// The rest of the time their head is held the way they are going. Left to the
// game they never took their eyes off the player (seen in play, 2026-12-23).
namespace SNRom::Walk {

    struct Glance {
        bool  looking{ false };
        float left{ 6.0f };       // seconds of this look, or until the next
        bool  wasTalking{ false };
    };

    // a_random gives 0 to 1. Returns whether they are looking over now.
    template <class Random>
    bool GlanceFor(float a_dt, bool a_talking, bool a_running, Glance& a_keep, Random&& a_random) {
        const auto between = [&](float a_least, float a_most) { return a_least + (a_most - a_least) * a_random(); };
        // Most lines begin with a look; some do not.
        if (a_talking && !a_keep.wasTalking && !a_keep.looking) {
            a_keep.left = a_random() < 0.8f ? between(0.1f, 0.8f) : between(1.5f, 3.5f);
        }
        a_keep.wasTalking = a_talking;
        a_keep.left -= a_dt;
        if (a_keep.left > 0.0f) {
            return a_keep.looking;
        }
        a_keep.looking = !a_keep.looking && (a_talking || !a_running);
        if (a_keep.looking) {
            a_keep.left = a_running ? between(0.6f, 1.2f) : a_talking ? between(1.4f, 3.2f) : between(0.8f, 1.8f);
        } else {
            a_keep.left = a_talking ? (a_running ? between(2.5f, 5.0f) : between(1.5f, 4.0f)) : between(10.0f, 28.0f);
        }
        return a_keep.looking;
    }

    // About how long a line takes to say, with a moment for the voice to begin.
    inline float SecondsToSay(float a_letters) {
        const float say = 1.0f + a_letters / 14.0f;
        return say > 30.0f ? 30.0f : say;
    }
}
