#include "Dates.h"

#include "PCH.h"

#include "Family.h"
#include "Joined.h"
#include "Model.h"
#include "Marriage.h"
#include "WeddingPlan.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace SNRom::Dates {

    namespace {

        using json = nlohmann::json;

        constexpr std::array<std::int32_t, 12> kLengths{ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };

        constexpr std::array<const char*, 12> kMonths{ "Morning Star", "Sun's Dawn", "First Seed",  "Rain's Hand",
                                                       "Second Seed",  "Midyear",    "Sun's Height", "Last Seed",
                                                       "Hearthfire",   "Frostfall",  "Sun's Dusk",   "Evening Star" };

        // The holidays of Tamriel, as calendar.js has them: month, day, name.
        struct Holiday {
            std::int32_t month;
            std::int32_t day;
            const char*  name;
        };
        constexpr std::array<Holiday, 16> kHolidays{ {
            { 0, 1, "New Life Festival" },      { 0, 15, "South Wind's Prayer" },  { 1, 16, "Heart's Day" },
            { 2, 7, "First Planting" },         { 3, 28, "Jester's Day" },         { 4, 7, "Second Planting" },
            { 5, 16, "Mid Year Celebration" },  { 6, 10, "Merchants' Festival" },  { 6, 20, "Sun's Rest" },
            { 7, 27, "Harvest's End" },         { 8, 3, "Tales and Tallows" },     { 9, 13, "Witches' Festival" },
            { 10, 20, "Warriors' Festival" },   { 11, 15, "North Wind's Prayer" }, { 11, 25, "Saturalia" },
            { 11, 31, "Old Life" },
        } };

        // Days from the first of Morning Star, year 0.
        std::int64_t Ordinal(const Date& a_date) {
            std::int64_t n = static_cast<std::int64_t>(a_date.year) * 365;
            for (std::int32_t m = 0; m < a_date.month && m < 12; ++m) {
                n += kLengths[m];
            }
            return n + a_date.day - 1;
        }

        Date FromOrdinal(std::int64_t a_n) {
            Date d;
            d.year = static_cast<std::int32_t>(a_n >= 0 ? a_n / 365 : (a_n - 364) / 365);
            auto rest = a_n - static_cast<std::int64_t>(d.year) * 365;
            d.month = 0;
            while (d.month < 11 && rest >= kLengths[d.month]) {
                rest -= kLengths[d.month];
                ++d.month;
            }
            d.day = static_cast<std::int32_t>(rest) + 1;
            return d;
        }

        std::string Nth(std::int32_t a_day) {
            const auto tens = a_day % 100;
            const char* suffix = "th";
            if (tens < 11 || tens > 13) {
                switch (a_day % 10) {
                case 1:
                    suffix = "st";
                    break;
                case 2:
                    suffix = "nd";
                    break;
                case 3:
                    suffix = "rd";
                    break;
                default:
                    break;
                }
            }
            return std::to_string(a_day) + suffix;
        }

        json Entry(const char* a_kind, std::uint32_t a_formId, std::uint32_t a_other, float a_gameDay, const Now& a_now,
                   bool a_yearly) {
            const auto date = OfGameDay(a_gameDay, a_now);
            return { { "kind", a_kind },        { "formId", a_formId }, { "other", a_other },
                     { "gameDay", a_gameDay },  { "year", date.year },  { "month", date.month },
                     { "day", date.day },       { "yearly", a_yearly } };
        }
    }

    std::optional<Now> Today() {
        const auto* calendar = RE::Calendar::GetSingleton();
        if (!calendar) {
            return std::nullopt;
        }
        Now now;
        now.gameDay = calendar->GetCurrentGameTime();
        now.date.year = static_cast<std::int32_t>(calendar->GetYear());
        now.date.month = std::clamp(static_cast<std::int32_t>(calendar->GetMonth()), 0, 11);
        now.date.day = std::clamp(static_cast<std::int32_t>(calendar->GetDay()), 1, 31);
        return now;
    }

    Date OfGameDay(float a_gameDay, const Now& a_now) {
        const auto diff = static_cast<std::int64_t>(std::floor(a_gameDay)) -
                          static_cast<std::int64_t>(std::floor(a_now.gameDay));
        return FromOrdinal(Ordinal(a_now.date) + diff);
    }

    std::string Words(const Date& a_date) {
        const auto month = std::clamp(a_date.month, 0, 11);
        return "the " + Nth(a_date.day) + " of " + kMonths[month] + ", 4E " + std::to_string(a_date.year);
    }

    std::int32_t YearsBetween(const Date& a_from, const Date& a_to) {
        auto years = a_to.year - a_from.year;
        if (a_to.month < a_from.month || (a_to.month == a_from.month && a_to.day < a_from.day)) {
            --years;
        }
        return std::max(0, years);
    }

    std::int32_t DaysUntilYearly(const Date& a_date, const Date& a_today) {
        const auto today = Ordinal(a_today);
        for (std::int32_t year = a_today.year; year <= a_today.year + 1; ++year) {
            const Date next{ year, a_date.month, a_date.day };
            if (a_date.day > kLengths[std::clamp(a_date.month, 0, 11)]) {
                return -1;
            }
            if (Ordinal(next) >= today) {
                return static_cast<std::int32_t>(Ordinal(next) - today);
            }
        }
        return -1;
    }

    json Significant() {
        json       out = json::array();
        const auto now = Today();
        if (!now) {
            return out;
        }

        // The marriage record: weddings, engagements, divorces, deaths.
        using Marriage::State;
        for (const auto state :
             { State::kMarried, State::kSeparated, State::kEngaged, State::kWidowed, State::kDivorced }) {
            for (const auto id : Marriage::WithState(state)) {
                const auto record = Marriage::Of(id);
                if (!record.is_object()) {
                    continue;
                }
                const auto formId = static_cast<std::uint32_t>(id);
                const auto why = record.value("why", std::string{});
                // Brought over from MARAS: its days are the import's, not when
                // anything happened (Marriage.cpp drops them as wedding days).
                const bool imported = why.starts_with("imported from MARAS");
                const bool outside = why == "married outside Relationships";
                const auto wedding = record.value("weddingDay", 0.0f);
                const auto since = record.value("since", 0.0f);
                if (wedding > 0.0f) {
                    auto e = Entry("wedding", formId, 0, wedding, *now,
                                   state == State::kMarried || state == State::kSeparated);
                    e["status"] = Marriage::Name(state);
                    e["exact"] = !outside;
                    out.push_back(std::move(e));
                }
                if (imported || since <= 0.0f) {
                    continue;
                }
                if (state == State::kEngaged) {
                    out.push_back(Entry("engagement", formId, 0, since, *now, false));
                    const auto plan = WeddingPlan::ForSnapshot(id);
                    if (plan.is_object() && plan["day"].is_number()) {
                        auto e = Entry("wedding_planned", formId, 0, plan["day"].get<float>(), *now, false);
                        e["hour"] = plan.value("hour", -1);
                        e["place"] = plan.value("place", std::string{});
                        out.push_back(std::move(e));
                    }
                } else if (state == State::kDivorced) {
                    out.push_back(Entry("divorce", formId, 0, since, *now, false));
                } else if (state == State::kWidowed) {
                    out.push_back(Entry("widowed", formId, 0, since, *now, false));
                }
            }
        }

        // The player's children (Kinship): known births only, as the
        // calendar shows them.
        for (const auto& c : Family::PlayerChildren()) {
            const auto born = c.value("born", 0.0f);
            if (!c.value("bornKnown", false) || born <= 0.0f) {
                continue;
            }
            auto e = Entry("birth", c.value("refId", std::uint32_t{ 0 }), c.value("otherParentId", std::uint32_t{ 0 }),
                           born, *now, true);
            e["name"] = c.value("name", std::string{});
            out.push_back(std::move(e));
        }

        // Joining the roster (2.7): anyone on it now, by their first join.
        for (const auto& [formId, joined] : Joined::All()) {
            if (Model::Get().Enrolled(static_cast<std::int32_t>(formId)) == false) {
                continue;
            }
            auto e = Entry("joined", formId, 0, joined.day, *now, true);
            e["exact"] = !joined.estimated;
            out.push_back(std::move(e));
        }

        std::stable_sort(out.begin(), out.end(), [](const json& a_l, const json& a_r) {
            return a_l["gameDay"].get<float>() < a_r["gameDay"].get<float>();
        });

        for (const auto& h : kHolidays) {
            out.push_back({ { "kind", "holiday" },
                            { "formId", 0 },
                            { "other", 0 },
                            { "gameDay", nullptr },
                            { "year", nullptr },
                            { "month", h.month },
                            { "day", h.day },
                            { "yearly", true },
                            { "name", h.name } });
        }
        return out;
    }
}
