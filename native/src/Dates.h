#pragma once

#include <cstdint>
#include <optional>
#include <string>

#include <nlohmann/json.hpp>

// SIGNIFICANT DATES (2.7; the author, 2026-12-13). Everything the dashboard's
// calendar shows, for other mods to read and the people concerned to know:
// "we need a way to expose all significant dates with a way to indicate what
// type of date/event it is", so a story can be keyed off an anniversary or a
// birthday. Kinds are only ever added.
//
// Tamriel's reckoning, as calendar.js keeps it: twelve months of 31, 28, 31,
// 30, 31, 30, 31, 31, 30, 31, 30 and 31 days, no leap years, months counted
// from 0 (Morning Star). A game day (Calendar::GetCurrentGameTime) is placed
// by counting whole days from today.
namespace SNRom::Dates {

    struct Date {
        std::int32_t year = 0;   // 201 for 4E 201
        std::int32_t month = 0;  // 0 Morning Star .. 11 Evening Star
        std::int32_t day = 1;    // 1 .. 31
    };

    // Today and the game day it is, from the game's calendar; nothing
    // without one. Any thread: it reads the calendar's globals, as the
    // decorators already do.
    struct Now {
        Date  date;
        float gameDay = 0.0f;
    };
    std::optional<Now> Today();

    // The date of a game day, counted from a_now.
    Date OfGameDay(float a_gameDay, const Now& a_now);

    // "the 17th of Last Seed, 4E 201".
    std::string Words(const Date& a_date);

    // Whole years from a_from to a_to, counting a year only once its day has
    // come round: a wedding on the 17th of Last Seed 201 is 0 years old on
    // the 16th of Last Seed 202, and 1 on the 17th.
    std::int32_t YearsBetween(const Date& a_from, const Date& a_to);

    // Days from a_today until a_date's month and day next come round: 0 when
    // that is today. A 29th of Sun's Dawn cannot happen, so it never comes.
    std::int32_t DaysUntilYearly(const Date& a_date, const Date& a_today);

    // THE LIST (the read API's ListDates; Api.cpp keeps a copy). Game thread.
    // A JSON array, by game day, the holidays last in the year's order:
    //   { "kind", "formId", "other", "gameDay", "year", "month", "day",
    //     "yearly", ... }
    // kind:
    //   "wedding"          a marriage to the player was made. formId the
    //                      spouse; "status" what it is now (married,
    //                      separated, widowed, divorced); "exact" false when
    //                      the day is the day it was first seen, not the day
    //                      it was made (a marriage made outside
    //                      Relationships). yearly while married or separated:
    //                      the anniversary.
    //   "wedding_planned"  the day a wedding is planned for. formId the
    //                      betrothed; "hour" (-1 not set) and "place".
    //   "engagement"       the day they became engaged, while they are.
    //   "birth"            a child of the player's was born (Kinship; only a
    //                      known birth, not the day a child was recorded).
    //                      formId the child (0 a record with no body),
    //                      "other" their other parent, "name"; yearly: the
    //                      birthday.
    //   "divorce"          the day a divorce was granted. formId the ex.
    //   "widowed"          the day a spouse or betrothed was found dead.
    //   "joined"           the day someone on the roster joined it, their
    //                      first time (Joined.h). formId them; "exact" false
    //                      for an estimate (a bond from before join dates
    //                      were kept). yearly: the joining anniversary.
    //   "holiday"          a holiday of Tamriel, every year: "name" (in
    //                      English), "month", "day"; formId 0, gameDay and
    //                      year null.
    // formId, other: reference form ids, unsigned; 0 for none. gameDay: the
    // game day (whole part the day); year, month, day: its date.
    nlohmann::json Significant();
}
