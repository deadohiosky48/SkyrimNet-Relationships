#include "Upbringing.h"

#include "PCH.h"

#include "Divorce.h"
#include "Family.h"
#include "Marriage.h"
#include "Notices.h"
#include "OurPlugin.h"
#include "Together.h"

#include <algorithm>
#include <chrono>
#include <deque>
#include <functional>
#include <map>
#include <mutex>
#include <random>
#include <set>
#include <thread>
#include <unordered_map>
#include <vector>

namespace SNRom::Upbringing {

    namespace {

        using json = nlohmann::json;
        using VersionFn = int (*)();
        using CustomPromptFn = bool (*)(const char*, const char*, const char*, std::function<void(const char*, int)>);

        constexpr std::uint32_t kRecordVersion = 1;
        constexpr std::uint32_t kMaxChildren = 10000;
        constexpr std::uint32_t kPlayer = 0x14;

        // Kinship's stages.
        constexpr std::int32_t kToddler = 2;
        constexpr std::int32_t kChild = 3;
        constexpr std::int32_t kAdolescent = 4;
        constexpr std::int32_t kAdult = 5;

        constexpr float kChapterDays = 30.0f;
        constexpr int   kPerTick = 3;
        constexpr int   kMaxAttempts = 3;
        // A grown child's memories come across when Kinship declares them the
        // same person, which can wait for SkyrimNet to know the new body.
        constexpr auto kAfterGrowing = std::chrono::seconds{ 30 };

        // As Kinship has them now.
        struct Kid {
            std::int32_t  record = 0;
            std::string   name;
            bool          daughter = false;
            std::int32_t  stage = -1;
            std::uint32_t refId = 0;
            std::uint32_t motherId = 0;
            std::uint32_t fatherId = 0;
            std::string   mother;
            std::string   father;
            bool          motherAdoptive = false;
            bool          fatherAdoptive = false;
        };

        struct Chapter {
            float        from = 0.0f;
            float        to = 0.0f;
            std::int32_t stage = 0;
            bool         closing = false;  // written at the stage's end
            std::string  text;
            std::string  shaped;  // who shaped it, "" nobody
            std::string  drawn;   // what they are drawn to, and why, ""  nothing yet
        };

        struct Childhood {
            std::int32_t         stage = -1;  // the last stage seen
            std::int32_t         takes = 0;   // 1..5, kTakes; 0 not drawn
            float                natureDay = 0.0f;
            float                asked = 0.0f;   // a 30-day chapter asked for, and nothing to tell
            std::int32_t         daysAt = 0;     // Together's count at the last chapter
            std::string          nature;
            std::string          influence;
            std::vector<Chapter> chapters;
        };

        // A stage that ended and has no chapter yet.
        struct Owed {
            std::int32_t record = 0;
            std::int32_t stage = 0;
            std::int32_t attempts = 0;
        };

        struct Job {
            bool         nature = false;
            std::int32_t record = 0;
            std::int32_t stage = 0;
            bool         closing = false;
            std::int32_t takes = 0;
            float        day = 0.0f;
            std::int32_t days = 0;
        };

        std::mutex                                      g_lock;
        std::map<std::int32_t, Kid>                     g_kids;
        std::unordered_map<std::uint32_t, std::int32_t> g_byRef;
        std::map<std::int32_t, Childhood>               g_children;
        std::deque<Owed>                                g_owed;

        CustomPromptFn g_prompt = nullptr;
        std::string    g_variant;
        std::string    g_language;
        int            g_budget = 0;
        bool           g_inFlight = false;
        std::chrono::steady_clock::time_point g_sentAt{};
        std::map<std::int32_t, int> g_failures;  // natures and 30-day chapters, this session
        // Raised when a save is left: an answer to a question asked in it
        // belongs to nobody.
        std::uint32_t g_timeline = 0;

        // How a child takes to other people's influence, for the prompts.
        constexpr std::array<const char*, 6> kTakes{
            "",
            "eagerly: they copy whoever they admire, and it sticks",
            "readily: they are open to it when it comes from someone they love",
            "slowly: it takes years of it, and then it holds",
            "seldom: they follow their own curiosity whoever is watching",
            "contrarily: pushed one way, they lean the other",
        };

        // Leanings that are nobody's doing. Two are drawn for each child.
        constexpr std::array<const char*, 28> kLeanings{
            "bold before they are careful",
            "watchful, slow to join in",
            "talks to everyone",
            "keeps things to themselves",
            "stubborn once decided",
            "easily moved to tears, and to laughter",
            "cannot leave a locked box or a closed door alone",
            "wants things fair, and minds when they are not",
            "collects small things and will not say why",
            "restless indoors",
            "happiest with animals",
            "hates to lose",
            "gentle with anything smaller",
            "quick to anger and quick to forget it",
            "remembers every slight",
            "always making something out of something else",
            "fond of the dark and the quiet",
            "asks why until nobody has an answer",
            "sings, badly and often",
            "anxious when anyone leaves",
            "a born mimic",
            "likes to be useful",
            "tells stories that are not quite true",
            "patient past anything expected of someone small",
            "drawn to fire, water and high places",
            "proud, and hides being hurt",
            "tidy, and upset by disorder",
            "gives things away",
        };

        float GameDay() {
            const auto* calendar = RE::Calendar::GetSingleton();
            return calendar ? calendar->GetCurrentGameTime() : 0.0f;
        }

        const char* StageWord(std::int32_t a_stage) {
            switch (a_stage) {
            case 0:
                return "a newborn";
            case 1:
                return "an infant";
            case kToddler:
                return "a toddler";
            case kChild:
                return "a child";
            case kAdolescent:
                return "an adolescent";
            default:
                return "grown";
            }
        }

        std::string Trim(std::string a_text) {
            const auto first = a_text.find_first_not_of(" \t\r\n\"*`<>");
            if (first == std::string::npos) {
                return {};
            }
            const auto last = a_text.find_last_not_of(" \t\r\n\"*`<>");
            return a_text.substr(first, last - first + 1);
        }

        // Never cut through a character.
        void Truncate(std::string& a_text, std::size_t a_max) {
            if (a_text.size() <= a_max) {
                return;
            }
            auto at = a_max;
            while (at > 0 && (static_cast<unsigned char>(a_text[at]) & 0xC0) == 0x80) {
                --at;
            }
            a_text.resize(at);
        }

        bool SaysNothing(const std::string& a_text) {
            static constexpr std::array<const char*, 6> kNone{ "", "none", "nothing", "nobody", "no one", "n/a" };
            auto v = Trim(a_text);
            while (!v.empty() && v.back() == '.') {
                v.pop_back();
            }
            return std::ranges::any_of(kNone, [&](const char* n) { return _stricmp(n, v.c_str()) == 0; });
        }

        // "KEY: value", a key a line; a line that starts with no key goes on
        // with the one before it.
        std::map<std::string, std::string> Fields(const std::string& a_text, const std::vector<std::string>& a_keys) {
            std::map<std::string, std::string> out;
            std::string                        current;
            std::size_t                        start = 0;
            while (start <= a_text.size()) {
                auto end = a_text.find('\n', start);
                if (end == std::string::npos) {
                    end = a_text.size();
                }
                const auto line = Trim(a_text.substr(start, end - start));
                start = end + 1;
                bool found = false;
                for (const auto& key : a_keys) {
                    if (line.size() > key.size() && _strnicmp(line.c_str(), key.c_str(), key.size()) == 0) {
                        const auto rest = line.find_first_not_of(" *", key.size());
                        if (rest != std::string::npos && line[rest] == ':') {
                            current = key;
                            out[key] = Trim(line.substr(rest + 1));
                            found = true;
                            break;
                        }
                    }
                }
                if (!found && !current.empty() && !line.empty()) {
                    auto& value = out[current];
                    value += (value.empty() ? "" : " ") + line;
                }
            }
            return out;
        }

        RE::Actor* ActorOf(std::uint32_t a_formId) {
            auto* form = a_formId ? RE::TESForm::LookupByID(a_formId) : nullptr;
            return form ? form->As<RE::Actor>() : nullptr;
        }

        // What someone is good at: up to three skills that stand out, in
        // words. Never a number.
        std::string BestSkills(RE::Actor* a_actor) {
            struct Skill {
                RE::ActorValue value;
                const char*    words;
            };
            static constexpr std::array<Skill, 18> kSkills{ {
                { RE::ActorValue::kOneHanded, "swords and one-handed weapons" },
                { RE::ActorValue::kTwoHanded, "two-handed weapons" },
                { RE::ActorValue::kArchery, "the bow" },
                { RE::ActorValue::kBlock, "the shield" },
                { RE::ActorValue::kSmithing, "smithing" },
                { RE::ActorValue::kHeavyArmor, "fighting in heavy armor" },
                { RE::ActorValue::kLightArmor, "fighting in light armor" },
                { RE::ActorValue::kPickpocket, "picking pockets" },
                { RE::ActorValue::kLockpicking, "opening locks" },
                { RE::ActorValue::kSneak, "going unseen" },
                { RE::ActorValue::kAlchemy, "alchemy" },
                { RE::ActorValue::kSpeech, "talk and trade" },
                { RE::ActorValue::kAlteration, "alteration magic" },
                { RE::ActorValue::kConjuration, "conjuration" },
                { RE::ActorValue::kDestruction, "destruction magic" },
                { RE::ActorValue::kIllusion, "illusion magic" },
                { RE::ActorValue::kRestoration, "healing magic" },
                { RE::ActorValue::kEnchanting, "enchanting" },
            } };
            auto* values = a_actor ? a_actor->AsActorValueOwner() : nullptr;
            if (!values) {
                return {};
            }
            std::vector<std::pair<float, const char*>> found;
            for (const auto& skill : kSkills) {
                const auto v = values->GetBaseActorValue(skill.value);
                if (v >= 30.0f) {
                    found.emplace_back(v, skill.words);
                }
            }
            std::ranges::stable_sort(found, [](const auto& a, const auto& b) { return a.first > b.first; });
            std::string out;
            for (std::size_t i = 0; i < found.size() && i < 3; ++i) {
                out += (out.empty() ? "" : ", ") + std::string(found[i].second);
            }
            return out;
        }

        // One person as the prompt is told of them. is_player and can_read are
        // numbers: the template branches on them.
        json Person(std::uint32_t a_formId, const std::string& a_name, const std::string& a_relation) {
            auto*       actor = ActorOf(a_formId);
            const char* shown = actor ? actor->GetDisplayFullName() : nullptr;
            auto*       base = actor ? actor->GetActorBase() : nullptr;
            const char* trade = base && base->npcClass && a_formId != kPlayer ? base->npcClass->GetFullName() : nullptr;
            return { { "name", shown && *shown ? shown : a_name },
                     { "formid", a_formId },
                     { "relation", a_relation },
                     { "is_player", a_formId == kPlayer ? 1 : 0 },
                     { "dead", actor && actor->IsDead() ? 1 : 0 },
                     { "skills", BestSkills(actor) },
                     { "trade", trade ? trade : "" } };
        }

        bool SamePlace(RE::Actor* a_a, RE::Actor* a_b) {
            if (!a_a || !a_b) {
                return false;
            }
            const auto* cellA = a_a->GetParentCell();
            if (cellA && cellA == a_b->GetParentCell()) {
                return true;
            }
            const auto* here = a_a->GetCurrentLocation();
            return here && here == a_b->GetCurrentLocation();
        }

        std::string PlaceOf(RE::Actor* a_actor) {
            if (!a_actor) {
                return {};
            }
            if (const auto* location = a_actor->GetCurrentLocation(); location && location->GetFullName()) {
                if (std::string name = location->GetFullName(); !name.empty()) {
                    return name;
                }
            }
            const auto* cell = a_actor->GetParentCell();
            const char* name = cell && cell->IsInteriorCell() ? cell->GetFullName() : nullptr;
            return name ? name : "";
        }

        // Kinship's roster, taken in. Main thread.
        void ReadKinship() {
            const auto raw = Family::KinshipChildren();
            std::map<std::int32_t, Kid>                     kids;
            std::unordered_map<std::uint32_t, std::int32_t> byRef;
            for (const auto& k : raw) {
                if (!k.is_object()) {
                    continue;
                }
                Kid kid;
                kid.record = k.value("record", 0);
                if (kid.record <= 0) {
                    continue;  // Kinship before 1.13 gives no record ids
                }
                kid.name = k.value("name", std::string{});
                kid.daughter = _stricmp(k.value("child", std::string{}).c_str(), "daughter") == 0;
                kid.stage = k.value("stage", -1);
                kid.refId = k.value("refId", 0u);
                kid.motherId = k.value("motherId", 0u);
                kid.fatherId = k.value("fatherId", 0u);
                kid.mother = k.value("mother", std::string{});
                kid.father = k.value("father", std::string{});
                kid.motherAdoptive = _stricmp(k.value("motherKind", std::string{}).c_str(), "adoptive") == 0;
                kid.fatherAdoptive = _stricmp(k.value("fatherKind", std::string{}).c_str(), "adoptive") == 0;
                if (kid.refId != 0 && kid.stage < kAdult) {
                    byRef[kid.refId] = kid.record;
                }
                kids[kid.record] = std::move(kid);
            }
            const std::scoped_lock lock{ g_lock };
            g_kids = std::move(kids);
            g_byRef = std::move(byRef);
        }

        // Under the lock. A stage's end is owed one chapter, however many
        // times it is announced.
        void Owe(std::int32_t a_record, std::int32_t a_stage, const char* a_why) {
            if (a_stage < kToddler || a_stage > kAdolescent) {
                return;
            }
            const auto& child = g_children[a_record];
            if (std::ranges::any_of(g_owed, [&](const Owed& o) { return o.record == a_record && o.stage == a_stage; }) ||
                std::ranges::any_of(child.chapters,
                                    [&](const Chapter& c) { return c.closing && c.stage == a_stage; })) {
                return;
            }
            g_owed.push_back({ a_record, a_stage, 0 });
            SKSE::log::info("Upbringing: record {} was {}, and that is over ({}); a chapter is owed", a_record,
                            StageWord(a_stage), a_why);
        }

        // Under the lock: stages against the last ones seen. This, not only
        // the event, is what a chapter waits on, so one missed is still found.
        void FollowStages() {
            for (auto& [record, child] : g_children) {
                const auto it = g_kids.find(record);
                if (it == g_kids.end() || it->second.stage < 0 || it->second.stage == child.stage) {
                    continue;
                }
                const auto now = it->second.stage;
                if (child.stage >= kToddler && now > child.stage) {
                    Owe(record, child.stage, "seen in Kinship's roster");
                }
                child.stage = now;
            }
        }

        // Under the lock: the next thing to write, or nothing.
        std::optional<Job> Choose() {
            const float now = GameDay();
            for (const auto& owed : g_owed) {
                const auto& child = g_children[owed.record];
                Job         job;
                job.record = owed.record;
                job.stage = owed.stage;
                job.closing = true;
                job.nature = child.nature.empty();
                return job;
            }
            // Natures, whoever the player was with last first.
            const Kid* next = nullptr;
            float      nextLast = -1.0f;
            for (const auto& [record, kid] : g_kids) {
                if (kid.stage < kToddler || kid.stage >= kAdult || kid.name.empty()) {
                    continue;
                }
                if (const auto* body = ActorOf(kid.refId); body && body->IsDead()) {
                    continue;
                }
                const auto it = g_children.find(record);
                if ((it != g_children.end() && !it->second.nature.empty()) || g_failures[record] >= kMaxAttempts) {
                    continue;
                }
                const auto last = Together::OfChild(record).last;
                if (last > nextLast) {
                    next = &kid;
                    nextLast = last;
                }
            }
            if (next) {
                Job job;
                job.record = next->record;
                job.stage = next->stage;
                job.nature = true;
                return job;
            }
            // The long middle of childhood, about once a month.
            for (const auto& [record, kid] : g_kids) {
                const auto it = g_children.find(record);
                if (it == g_children.end() || it->second.nature.empty() || kid.stage >= kAdult ||
                    kid.stage < kToddler) {
                    continue;
                }
                const auto& child = it->second;
                const auto  since = (std::max)(child.asked, child.chapters.empty() ? child.natureDay :
                                                                                     child.chapters.back().to);
                if (kid.stage == kChild && now - since >= kChapterDays && g_failures[record] < kMaxAttempts) {
                    Job job;
                    job.record = record;
                    job.stage = kid.stage;
                    return job;
                }
            }
            return std::nullopt;
        }

        // A span of game days in words, for a prompt that must not count.
        std::string Span(float a_days) {
            if (a_days < 2.0f) {
                return "a day or two";
            }
            if (a_days < 6.0f) {
                return "a few days";
            }
            if (a_days < 11.0f) {
                return "about a week";
            }
            if (a_days < 21.0f) {
                return "a couple of weeks";
            }
            if (a_days < 45.0f) {
                return "about a month";
            }
            if (a_days < 100.0f) {
                return "a season";
            }
            return "many months";
        }

        // How much of it the player was there for.
        const char* Share(std::int32_t a_with, float a_days) {
            if (a_with <= 0) {
                return "none of it";
            }
            const float share = static_cast<float>(a_with) / (std::max)(a_days, 1.0f);
            return share < 0.08f ? "a day or so of it" :
                   share < 0.25f ? "a few days here and there" :
                   share < 0.6f  ? "a good part of it" :
                                   "nearly every day of it";
        }

        // Everything the two prompts are told. Main thread, not under the lock.
        json Context(Job& a_job, const Kid& a_kid, const Childhood& a_child, const std::vector<std::pair<Kid, Childhood>>& a_siblings) {
            const float now = GameDay();
            a_job.day = now;
            const auto  together = Together::OfChild(a_job.record);
            a_job.days = together.days;
            const bool  first = a_child.chapters.empty();
            const float from = first ? 0.0f : a_child.chapters.back().to;
            const float told = first ? (a_child.natureDay > 0.0f ? a_child.natureDay : now) : from;
            const float span = now - told;

            auto people = json::array();
            std::set<std::uint32_t> named;
            const auto              add = [&](std::uint32_t a_id, const std::string& a_name, const std::string& a_relation) {
                if ((a_id == 0 && a_name.empty()) || (a_id != 0 && !named.insert(a_id).second) || people.size() >= 9) {
                    return;
                }
                people.push_back(Person(a_id, a_name, a_relation));
            };
            // Kinship writes the player's own reference as a parent; a record
            // that only has their name is still them.
            const auto*       me = RE::PlayerCharacter::GetSingleton();
            const std::string myName = me && me->GetName() ? me->GetName() : "";
            const auto        parent = [&](std::uint32_t a_id, const std::string& a_name, bool a_adoptive, const char* a_word) {
                const auto id = a_id == 0 && !a_name.empty() && _stricmp(a_name.c_str(), myName.c_str()) == 0 ? kPlayer : a_id;
                add(id, a_name, a_adoptive ? std::string("adoptive ") + a_word : a_word);
            };
            parent(a_kid.motherId, a_kid.mother, a_kid.motherAdoptive, "mother");
            parent(a_kid.fatherId, a_kid.father, a_kid.fatherAdoptive, "father");
            auto* body = ActorOf(a_kid.refId);
            // Who is under the same roof now.
            for (const auto id : Marriage::WithState(Marriage::State::kMarried)) {
                if (SamePlace(body, ActorOf(static_cast<std::uint32_t>(id)))) {
                    add(static_cast<std::uint32_t>(id), "", "their parent's spouse, in the same home");
                }
            }
            for (const auto& [kid, childhood] : a_siblings) {
                if (kid.refId != 0 && SamePlace(body, ActorOf(kid.refId))) {
                    add(kid.refId, kid.name, kid.daughter ? "sister, in the same home" : "brother, in the same home");
                }
            }
            if (body && body->Is3DLoaded()) {
                static RE::TESFaction* bond = nullptr;
                if (!bond) {
                    if (auto* data = RE::TESDataHandler::GetSingleton()) {
                        bond = data->LookupForm<RE::TESFaction>(0xD63, OurPlugin());
                    }
                }
                if (auto* lists = RE::ProcessLists::GetSingleton(); lists && bond) {
                    for (auto& handle : lists->highActorHandles) {
                        const auto ptr = handle.get();
                        auto*      actor = ptr.get();
                        if (actor && actor != body && actor->IsInFaction(bond) && SamePlace(body, actor)) {
                            add(actor->GetFormID(), "", "often around the player, and here now");
                        }
                    }
                }
            }

            auto siblings = json::array();
            for (const auto& [kid, childhood] : a_siblings) {
                if (!childhood.nature.empty() && siblings.size() < 6) {
                    siblings.push_back({ { "name", kid.name }, { "nature", childhood.nature } });
                }
            }
            auto chapters = json::array();
            for (const auto& c : a_child.chapters) {
                chapters.push_back({ { "stage", StageWord(c.stage) },
                                     { "text", c.text },
                                     { "shaped", c.shaped },
                                     { "drawn", c.drawn } });
            }
            json ctx{ { "child_name", a_kid.name },
                      { "child_formid", a_kid.refId },
                      { "child_is", a_kid.daughter ? "daughter" : "son" },
                      { "stage", StageWord(a_job.stage) },
                      { "stage_n", a_job.stage },
                      { "closing", a_job.closing ? 1 : 0 },
                      { "first_account", first ? 1 : 0 },
                      { "from_seconds", from * 86400.0f },
                      { "span", Span(span) },
                      { "player_share", Share(together.days - a_child.daysAt, span) },
                      { "home", PlaceOf(body) },
                      { "nature", a_child.nature },
                      { "influence", a_child.influence },
                      { "people", std::move(people) },
                      { "siblings", std::move(siblings) },
                      { "chapters", std::move(chapters) },
                      { "standing", Divorce::Standing(nullptr) } };
            if (a_job.nature) {
                std::random_device  seed;
                std::mt19937        random{ seed() };
                // Most children can be reached, some slowly, a few hardly.
                std::discrete_distribution<int> grade{ 20, 30, 25, 17, 8 };
                a_job.takes = grade(random) + 1;
                std::uniform_int_distribution<std::size_t> pick{ 0, kLeanings.size() - 1 };
                const auto one = pick(random);
                auto       two = pick(random);
                while (two == one) {
                    two = pick(random);
                }
                ctx["leanings"] = json::array({ kLeanings[one], kLeanings[two] });
            } else {
                a_job.takes = a_child.takes;
            }
            ctx["takes"] = kTakes[static_cast<std::size_t>(std::clamp(a_job.takes, 1, 5))];
            if (!g_language.empty() && _stricmp(g_language.c_str(), "English") != 0) {
                ctx["out_language"] = g_language;
            }
            return ctx;
        }

        void Answered(std::uint32_t a_timeline, Job a_job, const std::string& a_text, bool a_ok);

        // Sends the next one, if there is one and nothing is out. What it
        // started, in words, or "". Main thread.
        std::string Next() {
            if (!g_prompt) {
                return {};
            }
            ReadKinship();
            Job                                    job;
            Kid                                    kid;
            Childhood                              child;
            std::vector<std::pair<Kid, Childhood>> siblings;
            std::string                            variant;
            std::uint32_t                          timeline = 0;
            {
                const std::scoped_lock lock{ g_lock };
                FollowStages();
                if (g_inFlight && std::chrono::steady_clock::now() - g_sentAt > std::chrono::minutes(5)) {
                    SKSE::log::warn("Upbringing: no answer in five minutes; asking again");
                    g_inFlight = false;
                }
                if (g_inFlight || g_variant.empty() || g_budget <= 0) {
                    return {};
                }
                const auto chosen = Choose();
                if (!chosen) {
                    return {};
                }
                job = *chosen;
                const auto it = g_kids.find(job.record);
                if (it == g_kids.end()) {
                    // Their record is gone; nothing is owed to nobody.
                    std::erase_if(g_owed, [&](const Owed& o) { return o.record == job.record; });
                    return {};
                }
                kid = it->second;
                child = g_children[job.record];
                for (const auto& [record, other] : g_kids) {
                    if (record == job.record || other.name.empty()) {
                        continue;
                    }
                    const auto had = g_children.find(record);
                    const bool same = other.motherId == kid.motherId && other.fatherId == kid.fatherId;
                    auto       entry = std::pair{ other, had == g_children.end() ? Childhood{} : had->second };
                    siblings.insert(same ? siblings.begin() : siblings.end(), std::move(entry));
                }
                variant = g_variant;
                timeline = g_timeline;
                g_inFlight = true;
                g_sentAt = std::chrono::steady_clock::now();
                --g_budget;
            }
            const auto ctx = Context(job, kid, child, siblings);
            const auto text = ctx.dump(-1, ' ', false, json::error_handler_t::replace);
            const char* prompt = job.nature ? "snrom_child_nature" : "snrom_child_chapter";
            SKSE::log::debug("Upbringing: asking {} for {} (record {}, {:08X}), {}{}; facts {}", prompt, kid.name, job.record,
                            kid.refId, StageWord(job.stage), job.closing ? ", now over" : "", text);
            const bool sent = g_prompt(prompt, variant.c_str(), text.c_str(), [timeline, job](const char* a_response, int a_success) {
                std::string answer = a_response ? a_response : "";
                SKSE::GetTaskInterface()->AddTask(
                    [timeline, job, answer, ok = a_success != 0]() { Answered(timeline, job, answer, ok); });
            });
            if (!sent) {
                SKSE::log::warn("Upbringing: SkyrimNet would not send {}", prompt);
                const std::scoped_lock lock{ g_lock };
                g_inFlight = false;
                return {};
            }
            return std::format("Writing {} for {}.", job.nature ? "who they are" : "a chapter", kid.name);
        }

        void Answered(std::uint32_t a_timeline, Job a_job, const std::string& a_text, bool a_ok) {
            std::string name;
            bool        kept = false;
            {
                const std::scoped_lock lock{ g_lock };
                if (a_timeline != g_timeline) {
                    SKSE::log::info("Upbringing: an answer from the save just left; dropped");
                    return;
                }
                g_inFlight = false;
                const auto kid = g_kids.find(a_job.record);
                name = kid == g_kids.end() ? "?" : kid->second.name;
                auto& child = g_children[a_job.record];
                if (!a_ok) {
                    SKSE::log::warn("Upbringing: no answer for {}: {}", name, a_text.substr(0, 200));
                } else if (a_job.nature) {
                    auto fields = Fields(a_text, { "NATURE", "INFLUENCE" });
                    if (!SaysNothing(fields["NATURE"]) && !SaysNothing(fields["INFLUENCE"])) {
                        child.nature = fields["NATURE"];
                        child.influence = fields["INFLUENCE"];
                        Truncate(child.nature, 700);
                        Truncate(child.influence, 500);
                        child.takes = a_job.takes;
                        child.natureDay = a_job.day;
                        child.daysAt = a_job.days;
                        if (child.stage < 0) {
                            child.stage = a_job.stage;
                        }
                        kept = true;
                        SKSE::log::info("Upbringing: {} (record {}) - nature: {} | influence, {}: {}", name, a_job.record,
                                        child.nature, kTakes[static_cast<std::size_t>(a_job.takes)], child.influence);
                    }
                } else {
                    auto fields = Fields(a_text, { "CHAPTER", "SHAPED_BY", "DRAWN_TO" });
                    if (!SaysNothing(fields["CHAPTER"])) {
                        Chapter c;
                        c.from = child.chapters.empty() ? child.natureDay : child.chapters.back().to;
                        c.to = a_job.day;
                        c.stage = a_job.stage;
                        c.closing = a_job.closing;
                        c.text = fields["CHAPTER"];
                        c.shaped = SaysNothing(fields["SHAPED_BY"]) ? "" : fields["SHAPED_BY"];
                        c.drawn = SaysNothing(fields["DRAWN_TO"]) ? "" : fields["DRAWN_TO"];
                        Truncate(c.text, 1000);
                        Truncate(c.shaped, 200);
                        Truncate(c.drawn, 500);
                        SKSE::log::info("Upbringing: {} (record {}) - chapter {}, {}{}: {} | shaped by: {} | drawn to: {}",
                                        name, a_job.record, child.chapters.size() + 1, StageWord(c.stage),
                                        c.closing ? ", now over" : "", c.text, c.shaped.empty() ? "nobody" : c.shaped,
                                        c.drawn.empty() ? "nothing yet" : c.drawn);
                        child.chapters.push_back(std::move(c));
                        child.daysAt = a_job.days;
                        kept = true;
                    } else if (!a_job.closing && fields.contains("CHAPTER")) {
                        // A month with nothing in it is not a chapter; the next
                        // one covers both.
                        child.asked = a_job.day;
                        kept = true;
                        SKSE::log::info("Upbringing: {} (record {}) - nothing to tell of these weeks", name, a_job.record);
                    }
                }
                if (kept) {
                    g_failures.erase(a_job.record);
                    if (a_job.closing && !a_job.nature) {
                        std::erase_if(g_owed, [&](const Owed& o) {
                            return o.record == a_job.record && o.stage == a_job.stage;
                        });
                    }
                } else {
                    SKSE::log::warn("Upbringing: nothing usable for {} (record {}): {}", name, a_job.record,
                                    a_text.substr(0, 600));
                    if (a_job.closing) {
                        for (auto it = g_owed.begin(); it != g_owed.end(); ++it) {
                            if (it->record == a_job.record && it->stage == a_job.stage) {
                                if (++it->attempts >= kMaxAttempts) {
                                    SKSE::log::warn("Upbringing: given up on that chapter for {}", name);
                                    g_owed.erase(it);
                                } else {
                                    // Behind the others, so one that fails
                                    // never holds the rest up.
                                    const auto again = *it;
                                    g_owed.erase(it);
                                    g_owed.push_back(again);
                                }
                                break;
                            }
                        }
                    } else {
                        ++g_failures[a_job.record];
                    }
                }
            }
            Next();
        }

        // Ask a little later, off the game's thread.
        void Later(std::chrono::seconds a_wait, int a_budget) {
            std::thread([a_wait, a_budget]() {
                std::this_thread::sleep_for(a_wait);
                if (auto* tasks = SKSE::GetTaskInterface()) {
                    tasks->AddTask([a_budget]() {
                        {
                            const std::scoped_lock lock{ g_lock };
                            g_budget = (std::max)(g_budget, a_budget);
                        }
                        Next();
                    });
                }
            }).detach();
        }
    }

    void Register() {
        const auto mod = GetModuleHandleW(L"SkyrimNet.dll");
        const auto version = mod ? reinterpret_cast<VersionFn>(GetProcAddress(mod, "PublicGetVersion")) : nullptr;
        if (version && version() >= 8) {
            g_prompt = reinterpret_cast<CustomPromptFn>(GetProcAddress(mod, "PublicSendCustomPromptToLLM"));
        }
        SKSE::log::info("Upbringing: {}", g_prompt ? "childhoods are written with SkyrimNet's prompts" :
                                                     "SkyrimNet has no custom prompts; no childhoods are written");
    }

    void Refresh() {
        ReadKinship();
        std::size_t growing = 0;
        std::size_t known = 0;
        std::size_t owed = 0;
        std::size_t all = 0;
        {
            const std::scoped_lock lock{ g_lock };
            FollowStages();
            all = g_kids.size();
            owed = g_owed.size();
            for (const auto& [record, kid] : g_kids) {
                if (kid.stage >= kToddler && kid.stage < kAdult) {
                    ++growing;
                    const auto it = g_children.find(record);
                    known += it != g_children.end() && !it->second.nature.empty() ? 1 : 0;
                }
            }
        }
        SKSE::log::info("Upbringing: {} children in Kinship's records, {} growing up, {} of those known, {} chapter(s) owed",
                        all, growing, known, owed);
    }

    void Tick(std::string a_variant, std::string a_language) {
        {
            const std::scoped_lock lock{ g_lock };
            g_variant = std::move(a_variant);
            g_language = std::move(a_language);
            g_budget = kPerTick;
        }
        Next();
    }

    void HeardKinship(const char* a_name, const char* a_json) {
        const bool stage = a_name && _stricmp(a_name, "SNKin_StageReached") == 0;
        const bool grew = a_name && _stricmp(a_name, "SNKin_GrewUp") == 0;
        if (!stage && !grew) {
            return;
        }
        const auto facts = json::parse(a_json ? a_json : "", nullptr, false);
        SKSE::log::debug("Upbringing: heard {} {}", a_name, a_json ? a_json : "");
        const auto record = facts.is_object() ? facts.value("record", 0) : 0;
        if (record <= 0) {
            return;
        }
        ReadKinship();
        {
            const std::scoped_lock lock{ g_lock };
            const auto             it = g_children.find(record);
            const auto             last = it == g_children.end() ? -1 : it->second.stage;
            if (stage) {
                Owe(record, facts.value("was", -1), "told by Kinship");
                g_children[record].stage = facts.value("stage", -1);
            } else {
                // The event says they are grown, not what they were before.
                Owe(record, last >= kToddler && last < kAdult ? last : kAdolescent, "grew up");
                g_children[record].stage = kAdult;
            }
            // Nothing owed and nothing known: too young to have a childhood
            // yet. Not kept.
            const auto& child = g_children[record];
            if (child.nature.empty() && child.chapters.empty() &&
                std::ranges::none_of(g_owed, [&](const Owed& o) { return o.record == record; })) {
                g_children.erase(record);
            }
        }
        Later(kAfterGrowing, 2);
    }

    std::int32_t RecordOf(std::uint32_t a_formId) {
        const std::scoped_lock lock{ g_lock };
        const auto             it = g_byRef.find(a_formId);
        return it == g_byRef.end() ? 0 : it->second;
    }

    void Save(SKSE::SerializationInterface* a_intfc) {
        const std::scoped_lock lock{ g_lock };
        if (!a_intfc->OpenRecord(kRecordType, kRecordVersion)) {
            SKSE::log::error("Upbringing: could not open the co-save record; this save keeps no childhoods");
            return;
        }
        const auto text = [&](const std::string& a_text) {
            const auto length = static_cast<std::uint16_t>(a_text.size());
            a_intfc->WriteRecordData(length);
            if (length > 0) {
                a_intfc->WriteRecordData(a_text.data(), length);
            }
        };
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_children.size()));
        for (const auto& [record, c] : g_children) {
            a_intfc->WriteRecordData(record);
            a_intfc->WriteRecordData(c.stage);
            a_intfc->WriteRecordData(c.takes);
            a_intfc->WriteRecordData(c.natureDay);
            a_intfc->WriteRecordData(c.asked);
            a_intfc->WriteRecordData(c.daysAt);
            text(c.nature);
            text(c.influence);
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(c.chapters.size()));
            for (const auto& ch : c.chapters) {
                a_intfc->WriteRecordData(ch.from);
                a_intfc->WriteRecordData(ch.to);
                a_intfc->WriteRecordData(ch.stage);
                a_intfc->WriteRecordData(static_cast<std::uint8_t>(ch.closing ? 1 : 0));
                text(ch.text);
                text(ch.shaped);
                text(ch.drawn);
            }
        }
        a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_owed.size()));
        for (const auto& o : g_owed) {
            a_intfc->WriteRecordData(o.record);
            a_intfc->WriteRecordData(o.stage);
            a_intfc->WriteRecordData(o.attempts);
        }
    }

    void Load(SKSE::SerializationInterface* a_intfc, std::uint32_t a_version) {
        const std::scoped_lock lock{ g_lock };
        if (a_version != kRecordVersion) {
            SKSE::log::warn("Upbringing: co-save record version {} is not one this DLL reads; skipped", a_version);
            return;
        }
        const auto damaged = []() {
            SKSE::log::error("Upbringing: the co-save record is damaged; this save's childhoods are empty");
            g_children.clear();
            g_owed.clear();
        };
        const auto read = [&](auto& a_value) { return a_intfc->ReadRecordData(a_value) == sizeof(a_value); };
        const auto text = [&](std::string& a_text) {
            std::uint16_t length = 0;
            if (!read(length)) {
                return false;
            }
            a_text.resize(length);
            return length == 0 || a_intfc->ReadRecordData(a_text.data(), length) == length;
        };
        std::uint32_t count = 0;
        if (!read(count) || count > kMaxChildren) {
            damaged();
            return;
        }
        std::size_t chapters = 0;
        for (std::uint32_t i = 0; i < count; ++i) {
            std::int32_t  record = 0;
            std::uint32_t told = 0;
            Childhood     c;
            if (!read(record) || !read(c.stage) || !read(c.takes) || !read(c.natureDay) || !read(c.asked) ||
                !read(c.daysAt) || !text(c.nature) || !text(c.influence) || !read(told) || told > kMaxChildren) {
                damaged();
                return;
            }
            for (std::uint32_t j = 0; j < told; ++j) {
                Chapter      ch;
                std::uint8_t closing = 0;
                if (!read(ch.from) || !read(ch.to) || !read(ch.stage) || !read(closing) || !text(ch.text) ||
                    !text(ch.shaped) || !text(ch.drawn)) {
                    damaged();
                    return;
                }
                ch.closing = closing != 0;
                c.chapters.push_back(std::move(ch));
            }
            chapters += c.chapters.size();
            g_children[record] = std::move(c);
        }
        if (!read(count) || count > kMaxChildren) {
            damaged();
            return;
        }
        for (std::uint32_t i = 0; i < count; ++i) {
            Owed o;
            if (!read(o.record) || !read(o.stage) || !read(o.attempts)) {
                damaged();
                return;
            }
            g_owed.push_back(o);
        }
        SKSE::log::info("Upbringing: {} childhoods and {} chapters loaded from the save; {} owed", g_children.size(),
                        chapters, g_owed.size());
    }

    void Revert() {
        const std::scoped_lock lock{ g_lock };
        ++g_timeline;
        g_kids.clear();
        g_byRef.clear();
        g_children.clear();
        g_owed.clear();
        g_failures.clear();
        g_inFlight = false;
        g_budget = 0;
        g_variant.clear();
    }
}
