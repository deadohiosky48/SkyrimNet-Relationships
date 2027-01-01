#pragma once

#include <algorithm>
#include <cmath>

// Where someone walking with the player should be, by the player's own right
// and ahead. No game types, so it can be tried outside the game.
//
// The game moves someone to their spot without turning them to face it: seen in
// play (2026-12-23), they kept their place beside the player walking sideways
// and backwards. So facing is ours too (FacingFor): the way they are going.
//
// Where the spot goes:
//   - she keeps the side she is on. The player turning round swings a fixed
//     spot to their other side; hers stays where she stands.
//   - while the player is turning sharply she keeps her ground, and takes the
//     side she turns out to be on when the turn is done. Pulled to a side
//     halfway round, she cuts across in front of the player.
//   - she is never asked back. When a turn leaves her in front, her spot is
//     where she is, and the player draws level by walking on.
namespace SNRom::Walk {

    struct Spot {
        float right{ 70.0f };
        float ahead{ 25.0f };
    };

    inline constexpr float kBeside = 70.0f;
    // On the move they trail their spot by about 60 (measured in play,
    // 2026-12-23), so this is what puts them level.
    inline constexpr float kLeadMoving = 50.0f;
    inline constexpr float kLeadStill = 10.0f;
    inline constexpr float kMostAhead = 140.0f;
    inline constexpr float kOtherSide = 20.0f;  // this far over before the side changes

    inline constexpr float kSharp = 1.0f;       // radians a second
    inline constexpr float kComing = 150.0f;    // further off than this they are still on their way
    inline constexpr float kHere = 110.0f;      // and this close they have come
    inline constexpr float kOtherSideComing = 90.0f;

    struct Keeping {
        float side{ 1.0f };  // +1 the player's right, -1 their left
        bool  turning{ false };
        bool  coming{ false };  // on their way over, not yet walking together
    };

    // a_turn is how fast the player is turning, radians a second. a_keep is
    // kept between calls.
    inline Spot SpotFor(float a_right, float a_ahead, bool a_playerMoving, float a_turn, Keeping& a_keep) {
        const float lead = a_playerMoving ? kLeadMoving : kLeadStill;
        const float ahead = std::clamp(a_ahead, lead, kMostAhead);
        // On their way over, one side and no swinging with the player's turns:
        // a spot that jumps across has them weaving (seen in play, 2026-12-23).
        a_keep.coming = std::hypot(a_right, a_ahead) > (a_keep.coming ? kHere : kComing);
        if (a_keep.coming) {
            if (a_right * a_keep.side < -kOtherSideComing) {
                a_keep.side = -a_keep.side;
            }
            a_keep.turning = false;
            return { a_keep.side * kBeside, ahead };
        }
        if (std::abs(a_turn) > kSharp) {
            a_keep.turning = true;
            return { std::clamp(a_right, -kMostAhead, kMostAhead), ahead };
        }
        if (a_keep.turning ? a_right * a_keep.side < 0.0f : a_right * a_keep.side < -kOtherSide) {
            a_keep.side = -a_keep.side;
        }
        a_keep.turning = false;
        return { a_keep.side * kBeside, ahead };
    }

    inline constexpr float kTurnRate = 7.0f;     // radians a second, at most
    inline constexpr float kTurnEase = 12.0f;    // slows into the last of a turn
    inline constexpr float kGoing = 45.0f;       // a second: this fast is going somewhere
    inline constexpr float kNotGoing = 25.0f;
    inline constexpr float kComingRate = 3.0f;   // on their way over: slower, and
    inline constexpr float kComingEase = 5.0f;   // straight at their spot unless
    inline constexpr float kComingRound = 0.9f;  // they are going round something

    struct Facing {
        float vx{ 0.0f };  // their own speed, smoothed
        float vy{ 0.0f };
        bool  going{ false };
        bool  round{ false };
    };

    inline float AngleBetween(float a_from, float a_to) {
        return std::remainder(a_to - a_from, 6.2831853f);
    }

    // The heading they should have now, from the one they have. a_dx and a_dy
    // are how far they moved in a_dt. a_aim is where they are turning to.
    // a_coming: still on their way over, with their spot at a_toSpot. Their
    // path then sways from side to side, and a body that follows every sway
    // pivots; so they face where they are going to, unless the way there leads
    // well round something.
    inline float FacingFor(float a_dx, float a_dy, float a_dt, float a_facing, float a_playerHeading,
                           bool a_playerMoving, bool a_coming, float a_toSpot, Facing& a_keep, float& a_aim) {
        const float blend = 1.0f - std::exp(-a_dt / (a_coming ? 0.6f : 0.15f));
        a_keep.vx += (a_dx / a_dt - a_keep.vx) * blend;
        a_keep.vy += (a_dy / a_dt - a_keep.vy) * blend;
        const float speed = std::hypot(a_keep.vx, a_keep.vy);
        a_keep.going = speed > (a_keep.going ? kNotGoing : kGoing);
        if (a_keep.going) {
            a_aim = std::atan2(a_keep.vx, a_keep.vy);
            if (a_coming) {
                const float aside = std::abs(AngleBetween(a_toSpot, a_aim));
                a_keep.round = aside > (a_keep.round ? kComingRound * 0.6f : kComingRound);
                if (!a_keep.round) {
                    a_aim = a_toSpot;
                }
            }
        } else if (a_playerMoving) {
            a_aim = a_playerHeading;
        } else {
            a_aim = a_facing;  // both standing: as they are
        }
        const float off = AngleBetween(a_facing, a_aim);
        const float most = (a_coming ? kComingRate : kTurnRate) * a_dt;
        const float ease = a_coming ? kComingEase : kTurnEase;
        return a_facing + std::clamp(off * std::min(1.0f, ease * a_dt), -most, most);
    }
}
