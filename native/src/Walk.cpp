#include "Walk.h"

#include "PCH.h"
#include "Ceremony.h"
#include "Decorators.h"
#include "IntelEngine.h"
#include "Notices.h"
#include "SAHold.h"
#include "Upbringing.h"
#include "WalkGlance.h"
#include "WalkMeet.h"
#include "WalkOver.h"
#include "WalkSpot.h"
#include "WeddingPlan.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <random>
#include <string>
#include <thread>
#include <utility>

namespace SNRom::Walk {

    namespace {

        constexpr auto  kFrame = std::chrono::milliseconds(12);
        constexpr float kEvery = 0.2f;          // seconds between looks at the spot
        constexpr int   kStuckAfter = 8;        // looks facing wrong before the other way is tried
        constexpr int   kLooksPerLine = 15;     // a log line every three seconds
        constexpr float kSpotMoved = 12.0f;     // less than this is not worth a call
        constexpr float kFarBehind = 250.0f;
        constexpr int   kRenewAfter = 15;       // looks far behind before asking again
        constexpr float kFarRound = 2.0f;       // radians: too far behind them to look at
        constexpr int   kSecondAsk = 8;         // looks after a door, asked once more
        constexpr int   kNotComing = 50;        // looks in another place: ten seconds
        constexpr float kCameOutNear = 600.0f;  // from where the player is first seen past a door
        constexpr int   kAskedOfEvery = 25;     // looks between asking IntelEngine about them: five seconds
        constexpr float kSetOffWithin = 3000.0f;

        std::atomic<std::uint32_t> g_who{ 0 };
        std::atomic<std::uint32_t> g_walk{ 0 };     // which walk a watcher belongs to
        std::atomic<bool>          g_asked{ false };  // a look is already waiting

        // One walk. Main thread only.
        struct State {
            std::uint32_t  walk{ 0 };
            Keeping        keep;
            float          headingLast{ 0.0f };
            bool           placed{ false };
            Spot           spot;
            std::uint32_t  place{ 0 };       // the player's interior cell or worldspace
            int            apart{ 0 };       // looks since they were last in one place
            bool           arrived{ false };   // past a door: where the player came out is known
            bool           brought{ false };   // they have been brought after, or cannot be
            RE::NiPoint3   cameOut;
            int            sinceAsked{ 0 };
            int            askAgainIn{ 0 };
            int            looks{ 0 };
            bool           seen{ false };
            RE::NiPoint3   herLast;
            RE::NiPoint3   playerLast;
            std::chrono::steady_clock::time_point when;
            int            backing{ 0 };     // looks in a row spent walking backwards
            int            backingInAll{ 0 };
            int            spots{ 0 };
            // Facing, every frame.
            Facing         facing;
            bool           faced{ false };
            RE::NiPoint3   herFrame;
            RE::NiPoint3   playerFrame;
            float          playerSpeed{ 0.0f };
            float          set{ 0.0f };      // the heading we last gave
            float          aim{ 0.0f };
            float          undone{ 0.0f };   // how far the game turned them itself, this line
            float          wrong{ 0.0f };    // the most they were off, this line
            float          turned{ 0.0f };   // how far we turned them, this line
            int            stuck{ 0 };
            bool           bySpeed{ false };  // our heading does not hold: turn through the offset call
            float          turnGiven{ 0.0f };
            std::chrono::steady_clock::time_point frameWhen;
            Glance         glance;
            bool           looking{ false };
            float          talking{ 0.0f };  // seconds of talk left
            int            glances{ 0 };
            bool           sheathed{ false };  // their weapon has been away during this walk
            float          stillFor{ 0.0f };   // both standing, seconds
            bool           headFree{ true };   // what we last asked for
            float          headAsked{ 0.0f };  // seconds since
            int            headTaken{ 0 };     // times something gave it back, this line
            // Stopped, and facing each other.
            Meeting        meeting;
            bool           together{ false };
            bool           resume{ false };      // walking on: a spot at once
            bool           turningTo{ false };   // the walker, to the player
            int            herSteps{ 0 };        // -1 stepping round left, 1 right
            int            playerPart{ 0 };      // 0 to come, 1 turning, 2 done or not to be
            bool           playerTurningTo{ false };
            int            playerSteps{ 0 };
            float          playerSet{ 0.0f };
            float          playerUndone{ 0.0f };
            float          cameraFrom{ 0.0f };
            float          elsewhere{ 0.0f };    // seconds the player is in talk with someone else
            // Whether it is over (WalkOver.h).
            Straying       straying;
            std::chrono::steady_clock::time_point overWhen;
            int            overLooks{ 0 };
            bool           theirsBefore{ false };  // on something of IntelEngine's as they set off
        };
        State g_state;

        // An exterior is one place however many cells it has.
        std::uint32_t PlaceOf(const RE::TESObjectREFR& a_ref) {
            const auto* cell = a_ref.GetParentCell();
            if (cell && cell->IsInteriorCell()) {
                return cell->GetFormID();
            }
            const auto* world = a_ref.GetWorldspace();
            return world ? world->GetFormID() : 0;
        }

        void Place(RE::Actor* a_who, RE::Actor* a_player, const Spot& a_spot, float a_turn) {
            auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
            if (!vm) {
                return;
            }
            auto who = a_who;
            auto by = a_player;
            auto right = a_spot.right;
            auto ahead = a_spot.ahead;
            auto turn = a_turn;
            auto* args = RE::MakeFunctionArguments(std::move(who), std::move(by), std::move(right), std::move(ahead),
                                                   std::move(turn));
            RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor> callback;
            if (!vm->DispatchStaticCall("SNRom_Native", "WalkPlace", args, callback)) {
                SKSE::log::warn("Walk: SNRom_Native.WalkPlace could not be called");
            }
            g_state.spot = a_spot;
            g_state.placed = true;
            g_state.turnGiven = a_turn;
            g_state.sinceAsked = 0;
            ++g_state.spots;
        }

        // Their head only, by the game's own scripted look: what SetLookAt sets
        // without its pathing part, which is what would turn the body.
        void LookOver(RE::Actor* a_who, RE::Actor* a_player, bool a_on) {
            auto* process = a_who->GetActorRuntimeData().currentProcess;
            auto* high = process ? process->high : nullptr;
            if (!high) {
                return;
            }
            using Type = RE::HighProcessData::HEAD_TRACK_TYPE;
            if (a_on) {
                high->SetHeadtrackTarget(Type::kScript, a_player);
            } else {
                high->ClearHeadtrackTarget(Type::kScript, false);
            }
        }

        // Whether their head may follow anything at all. Not free, it goes with
        // the body.
        void FreeHead(RE::Actor* a_who, bool a_free) {
            auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
            if (!vm) {
                return;
            }
            auto who = a_who;
            auto free = a_free;
            auto* args = RE::MakeFunctionArguments(std::move(who), std::move(free));
            RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor> callback;
            if (!vm->DispatchStaticCall("SNRom_Native", "WalkHead", args, callback)) {
                SKSE::log::warn("Walk: SNRom_Native.WalkHead could not be called");
            }
        }

        bool HeadIsFree(RE::Actor* a_who) {
            return a_who->AsActorState()->actorState2.headTracking != 0;
        }

        // For the log: everything that has a claim on their head.
        std::string HeadClaims(RE::Actor* a_who) {
            constexpr const char* kNames[]{ "default", "action", "script", "combat", "dialogue", "procedure" };
            auto*                 process = a_who->GetActorRuntimeData().currentProcess;
            auto*                 high = process ? process->high : nullptr;
            std::string           out;
            for (int i = 0; high && i < 6; ++i) {
                if (const auto target = high->headTrackTarget[i].get()) {
                    out += std::format("{}{} {}", out.empty() ? "" : ", ", kNames[i], target->GetDisplayFullName());
                }
            }
            return out.empty() ? "nothing" : out;
        }

        float Chance() {
            static std::mt19937                          engine{ std::random_device{}() };
            static std::uniform_real_distribution<float> range{ 0.0f, 1.0f };
            return range(engine);
        }

        void Glances(RE::Actor* a_who, RE::Actor* a_player, float a_dt) {
            auto& s = g_state;
            s.talking = std::max(0.0f, s.talking - a_dt);
            const auto  to = a_player->GetPosition() - a_who->GetPosition();
            const float round = AngleBetween(a_who->GetAngleZ(), std::atan2(to.x, to.y));
            const bool  now = GlanceFor(a_dt, s.talking > 0.0f, s.playerSpeed > 230.0f, s.glance, Chance) &&
                             std::abs(round) < kFarRound;

            // Standing together, their head is the game's, as in any talk.
            s.stillFor = s.facing.going || s.playerSpeed > 20.0f ? 0.0f : s.stillFor + a_dt;
            const bool free = now || s.stillFor > 1.0f;
            s.headAsked += a_dt;
            const bool taken = s.headAsked > 0.5f && HeadIsFree(a_who) != free;
            if (free != s.headFree || taken) {
                s.headTaken += free == s.headFree ? 1 : 0;
                s.headFree = free;
                s.headAsked = 0.0f;
                FreeHead(a_who, free);
            }

            if (now == s.looking) {
                return;
            }
            s.looking = now;
            // For the log: where the player is from the way they face, and
            // whether the game took the look.
            const float bearing = round * 57.3f;
            if (now) {
                ++s.glances;
                LookOver(a_who, a_player, true);
                SKSE::log::debug("Walk: looks over for {:.1f} s ({}), the player {:.0f} degrees round",
                                s.glance.left, s.talking > 0.0f ? "talking" : "quiet", bearing);
            } else {
                auto*      process = a_who->GetActorRuntimeData().currentProcess;
                const auto target = process ? process->GetHeadtrackTarget().get() : nullptr;
                SKSE::log::debug("Walk: looks away; the game had them looking at {}, the player {:.0f} degrees round",
                                !target                  ? "nobody" :
                                target.get() == a_player ? "the player" :
                                                           target->GetDisplayFullName(),
                                bearing);
                LookOver(a_who, a_player, false);
            }
        }

        // Feet for a turn on the spot, or none. Left alone, a body turned by its
        // heading spins like a statue on a plate.
        void Steps(RE::Actor* a_who, int& a_steps, float a_off) {
            const int want = std::abs(a_off) < (a_steps != 0 ? 0.12f : 0.35f) ? 0 : a_off > 0.0f ? 1 : -1;
            if (want == a_steps) {
                return;
            }
            const char* event = want == 0 ? "turnStop" : want > 0 ? "turnRight" : "turnLeft";
            const bool  taken = a_who->Is3DLoaded() && a_who->NotifyAnimationGraph(event);
            SKSE::log::debug("Walk: {} {} {}", a_who->GetDisplayFullName(), event, taken ? "taken" : "NOT taken");
            a_steps = want;
        }

        // Whatever turn is under way, let go of.
        void StopTurning(RE::Actor* a_who, RE::Actor* a_player) {
            auto& s = g_state;
            if (a_who) {
                Steps(a_who, s.herSteps, 0.0f);
            }
            if (a_player) {
                Steps(a_player, s.playerSteps, 0.0f);
            }
            s.herSteps = 0;
            s.playerSteps = 0;
            s.turningTo = false;
            s.playerTurningTo = false;
        }

        bool AskingToMove() {
            const auto* controls = RE::PlayerControls::GetSingleton();
            return controls && (controls->data.autoMove ||
                                std::hypot(controls->data.moveInputVec.x, controls->data.moveInputVec.y) > 0.1f);
        }

        // With something or someone else: neither of them turns.
        bool Busy(RE::Actor* a_who, RE::Actor* a_player) {
            if (g_state.elsewhere > 0.0f || a_player->AsActorState()->GetSitSleepState() != RE::SIT_SLEEP_STATE::kNormal ||
                a_who->AsActorState()->GetSitSleepState() != RE::SIT_SLEEP_STATE::kNormal) {
                return true;
            }
            auto* ui = RE::UI::GetSingleton();
            return ui && (ui->IsMenuOpen(RE::DialogueMenu::MENU_NAME) || ui->IsMenuOpen(RE::CraftingMenu::MENU_NAME) ||
                          ui->IsMenuOpen(RE::ContainerMenu::MENU_NAME) || ui->IsMenuOpen(RE::BarterMenu::MENU_NAME) ||
                          ui->IsMenuOpen(RE::LockpickingMenu::MENU_NAME) || ui->IsMenuOpen(RE::BookMenu::MENU_NAME));
        }

        // Where the camera itself points, for the log: it should not move.
        float CameraYaw() {
            const auto* camera = RE::PlayerCamera::GetSingleton();
            if (!camera || !camera->cameraRoot) {
                return 0.0f;
            }
            const auto& way = camera->cameraRoot->world.rotate;
            return std::atan2(way.entry[0][1], way.entry[1][1]);
        }

        // The player's own body, once at each stop. The camera stays where the
        // player has it: what the body turns is taken off the camera's own
        // rotation, as True Directional Movement does it. In first person the
        // body is the camera, so there it is left alone.
        void TurnPlayer(RE::Actor* a_player, float a_to, float a_dt) {
            auto& s = g_state;
            if (s.playerPart == 2 || s.meeting.metFor < kPlayerAfter) {
                return;
            }
            auto*       camera = RE::PlayerCamera::GetSingleton();
            const float facing = a_player->GetAngleZ();
            const auto  leave = [&](const char* a_why) {
                Steps(a_player, s.playerSteps, 0.0f);
                s.playerPart = 2;
                SKSE::log::debug("Walk: the player {}; {:.0f} degrees from facing them, camera moved {:.0f}", a_why,
                                AngleBetween(facing, a_to) * 57.3f, AngleBetween(s.cameraFrom, CameraYaw()) * 57.3f);
            };
            if (s.playerPart == 0) {
                s.cameraFrom = CameraYaw();
                s.playerSet = facing;
                s.playerUndone = 0.0f;
            }
            if (!camera || !camera->IsInThirdPerson()) {
                return leave("is not in third person, so is not turned");
            }
            if (a_player->AsActorState()->GetWeaponState() != RE::WEAPON_STATE::kSheathed) {
                return leave("has a weapon out, so is not turned");
            }
            s.playerUndone += std::abs(AngleBetween(s.playerSet, facing));
            if (s.playerUndone > 0.7f) {
                return leave("is being turned by something else, so is left to it");
            }
            const float next = TurnFor(a_dt, facing, a_to, s.playerTurningTo);
            if (!s.playerTurningTo) {
                return leave(s.playerPart == 0 ? "was facing them already" : "has turned to them");
            }
            s.playerPart = 1;
            Steps(a_player, s.playerSteps, AngleBetween(facing, a_to));
            a_player->SetHeading(next);
            s.playerSet = next;
            auto* view = static_cast<RE::ThirdPersonState*>(camera->currentState.get());
            view->freeRotation.x = std::remainder(view->freeRotation.x - AngleBetween(facing, next), 6.2831853f);
        }

        // They have stopped, or are going on.
        void Together(RE::Actor* a_who, RE::Actor* a_player, bool a_on) {
            auto& s = g_state;
            if (a_on == s.together) {
                return;
            }
            s.together = a_on;
            if (!a_on) {
                StopTurning(a_who, a_player);
                s.playerPart = 0;
                s.resume = true;
                // Whichever side they turn out to be on, as after a sharp turn.
                s.keep.turning = true;
                SKSE::log::debug("Walk: walking on");
                return;
            }
            SKSE::log::debug("Walk: stopped together, {:.0f} apart",
                            a_who->GetPosition().GetDistance(a_player->GetPosition()));
            if (auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton()) {
                auto                                                      who = a_who;
                auto                                                      by = a_player;
                auto*                                                     args = RE::MakeFunctionArguments(std::move(who), std::move(by));
                RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor> callback;
                if (!vm->DispatchStaticCall("SNRom_Native", "WalkStand", args, callback)) {
                    SKSE::log::warn("Walk: SNRom_Native.WalkStand could not be called");
                }
            }
        }

        // Every frame: turn them to face where they are going, or each other.
        void Face(RE::Actor* a_who, RE::Actor* a_player) {
            auto&      s = g_state;
            const auto now = std::chrono::steady_clock::now();
            const auto there = a_who->GetPosition();
            const auto here = a_player->GetPosition();
            const float dt = std::chrono::duration<float>(now - s.frameWhen).count();
            if (s.faced && dt < 0.004f) {
                return;  // twice in one frame
            }
            const float facing = a_who->GetAngleZ();
            float       given = facing;
            // A first frame, a hitch or a jump through a door says nothing
            // about where they are going.
            if (!s.faced || dt > 0.25f || there.GetDistance(s.herFrame) > 150.0f) {
                s.facing = Facing{};
                s.aim = facing;
                s.playerSpeed = 0.0f;
            } else {
                const float speed = std::hypot(here.x - s.playerFrame.x, here.y - s.playerFrame.y) / dt;
                s.playerSpeed += (speed - s.playerSpeed) * (1.0f - std::exp(-dt / 0.15f));
                s.undone += std::abs(AngleBetween(s.set, facing));
                const float heading = a_player->GetAngleZ();
                const float spotX = here.x + s.spot.right * std::cos(heading) + s.spot.ahead * std::sin(heading);
                const float spotY = here.y - s.spot.right * std::sin(heading) + s.spot.ahead * std::cos(heading);
                float       next = FacingFor(there.x - s.herFrame.x, there.y - s.herFrame.y, dt, facing,
                                             heading, s.playerSpeed > 20.0f, s.keep.coming,
                                             std::atan2(spotX - there.x, spotY - there.y), s.facing, s.aim);
                s.elsewhere = std::max(0.0f, s.elsewhere - dt);
                const float away = std::hypot(here.x - there.x, here.y - there.y);
                Together(a_who, a_player,
                         MeetFor(dt, s.playerSpeed <= 20.0f && !AskingToMove(), s.facing.going || s.keep.coming, away,
                                 Busy(a_who, a_player), s.meeting));
                if (s.together && !s.facing.going && away > kMeetNear) {
                    const float toPlayer = std::atan2(here.x - there.x, here.y - there.y);
                    s.aim = toPlayer;
                    next = TurnFor(dt, facing, toPlayer, s.turningTo);
                    Steps(a_who, s.herSteps, s.turningTo ? AngleBetween(facing, toPlayer) : 0.0f);
                    TurnPlayer(a_player, std::atan2(there.x - here.x, there.y - here.y), dt);
                } else if (s.together) {
                    StopTurning(a_who, a_player);
                }
                s.turned += std::abs(AngleBetween(facing, next));
                s.wrong = std::max(s.wrong, std::abs(AngleBetween(facing, s.aim)));
                if (!s.bySpeed && std::abs(AngleBetween(facing, next)) > 0.002f) {
                    a_who->SetHeading(next);
                    given = next;
                }
                Glances(a_who, a_player, dt);
            }
            s.faced = true;
            s.set = given;
            s.herFrame = there;
            s.playerFrame = here;
            s.frameWhen = now;
        }

        // Papyrus's own record of it (SNRom_Bridge.OnWalkOver). a_told: a walk
        // that came to its end, for both to remember; a fight speaks for itself.
        void Tell(RE::Actor* a_who, const std::string& a_why, bool a_told) {
            SKSE::ModCallbackEvent event{ "SNRom_WalkOver", RE::BSFixedString(a_why), a_told ? 1.0f : 0.0f, a_who };
            if (auto* source = SKSE::GetModCallbackEventSource()) {
                source->SendEvent(&event);
            }
        }

        // Over, now: the spot, the head and SeverActions' hold are let go from
        // here, without waiting on Papyrus. Main thread.
        void End(RE::Actor* a_who, const std::string& a_why, bool a_told) {
            const auto id = a_who->GetFormID();
            if (g_who.load() != id) {
                return;
            }
            SKSE::log::info("Walk: over at once, {}; {} was {:.0f} away", a_why, a_who->GetDisplayFullName(),
                            a_who->GetPosition().GetDistance(RE::PlayerCharacter::GetSingleton()->GetPosition()));
            Watch(0);
            if (auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton()) {
                auto                                                      who = a_who;
                auto*                                                     args = RE::MakeFunctionArguments(std::move(who));
                RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor> callback;
                vm->DispatchStaticCall("SNRom_Native", "WalkFree", args, callback);
            }
            SAHold::Release(id, SAHold::kWalking);
            Tell(a_who, a_why, a_told);
        }

        // The first sign of a fight in how the two of them are, or nothing.
        const char* Fighting(RE::Actor* a_who, RE::Actor* a_player) {
            if (a_who->IsDead()) {
                return "they died";
            }
            if (a_player->IsDead()) {
                return "the player died";
            }
            if (a_who->IsInCombat()) {
                return "they are in combat";
            }
            if (a_player->IsInCombat()) {
                return "the player is in combat";
            }
            const auto* state = a_player->AsActorState();
            if (state->GetAttackState() != RE::ATTACK_STATE_ENUM::kNone) {
                return "the player is attacking";
            }
            if (state->GetWeaponState() == RE::WEAPON_STATE::kSheathed) {
                g_state.sheathed = true;
            } else if (g_state.sheathed) {
                return "the player drew a weapon";
            }
            return nullptr;
        }

        // What else ends one (W3, W4), or null. a_told as Tell takes it.
        const char* Ended(RE::Actor* a_who, RE::Actor* a_player, bool& a_told) {
            auto&       s = g_state;
            const auto  now = std::chrono::steady_clock::now();
            const float dt = std::chrono::duration<float>(now - s.overWhen).count();
            if (s.overLooks > 0 && dt < kEvery) {
                return nullptr;
            }
            s.overWhen = now;
            a_told = false;
            if (Ceremony::Officiant()) {
                return "a wedding is beginning";
            }
            if (Notices::PlayerInScene() || Notices::InScene(a_who)) {
                return "a scene began";
            }
            // Theirs to take, unless they were on it as the two set off: the
            // walk was agreed to all the same.
            if (s.overLooks++ % kAskedOfEvery == 0) {
                const bool theirs = !IntelEngine::Doing(a_who->GetFormID()).empty();
                if (s.overLooks == 1) {
                    s.theirsBefore = theirs;
                } else if (theirs && !s.theirsBefore) {
                    return "they were called away";
                } else {
                    s.theirsBefore = theirs;
                }
            }
            a_told = true;
            if (a_player->IsOnMount() || a_who->IsOnMount()) {
                return "one of them is riding";
            }
            const auto* calendar = RE::Calendar::GetSingleton();
            const bool  here = a_player->Is3DLoaded() && a_who->Is3DLoaded() && PlaceOf(*a_who) == PlaceOf(*a_player);
            return OverBy(s.overLooks == 1 ? 0.0f : dt, here, a_who->GetPosition().GetDistance(a_player->GetPosition()),
                          calendar ? calendar->GetCurrentGameTime() : 0.0f, s.straying);
        }

        // Any thread: the ones that say so before the state does.
        void Sign(std::uint32_t a_who, const char* a_why) {
            SKSE::GetTaskInterface()->AddTask([a_who, a_why]() {
                auto* form = RE::TESForm::LookupByID(a_who);
                if (auto* actor = form ? form->As<RE::Actor>() : nullptr) {
                    End(actor, a_why, false);
                }
            });
        }

        class Sink final : public RE::BSTEventSink<RE::TESHitEvent>, public RE::BSTEventSink<RE::TESCombatEvent> {
        public:
            RE::BSEventNotifyControl ProcessEvent(const RE::TESHitEvent* a_event,
                                                  RE::BSTEventSource<RE::TESHitEvent>*) override {
                const auto who = g_who.load();
                if (who == 0 || !a_event) {
                    return RE::BSEventNotifyControl::kContinue;
                }
                const auto by = a_event->cause ? a_event->cause->GetFormID() : 0;
                const auto at = a_event->target ? a_event->target->GetFormID() : 0;
                // Not every "hit" is a blow: hazards and one's own potions, with
                // no one or oneself behind them, and harmless magic (a mod's
                // scanning spell lands on everyone near every few seconds).
                const auto* source = RE::TESForm::LookupByID(a_event->source);
                const auto* magic = source ? source->As<RE::MagicItem>() : nullptr;
                if (!source || (magic && !magic->IsHostile())) {
                    return RE::BSEventNotifyControl::kContinue;
                }
                if (by != 0 && by != at && (by == who || by == 0x14 || at == who || at == 0x14)) {
                    Sign(who, "a blow was struck");
                }
                return RE::BSEventNotifyControl::kContinue;
            }

            RE::BSEventNotifyControl ProcessEvent(const RE::TESCombatEvent* a_event,
                                                  RE::BSTEventSource<RE::TESCombatEvent>*) override {
                const auto who = g_who.load();
                if (who == 0 || !a_event || a_event->newState.get() != RE::ACTOR_COMBAT_STATE::kCombat) {
                    return RE::BSEventNotifyControl::kContinue;
                }
                const auto one = a_event->actor ? a_event->actor->GetFormID() : 0;
                const auto other = a_event->targetActor ? a_event->targetActor->GetFormID() : 0;
                if (one == who || one == 0x14 || other == who || other == 0x14) {
                    Sign(who, "a fight began");
                }
                return RE::BSEventNotifyControl::kContinue;
            }
        };

        // The player is past a door and they are not. Once for each door.
        void ComeAfter(RE::Actor* a_who, RE::Actor* a_player) {
            auto& s = g_state;
            if (s.brought || !a_player->Is3DLoaded()) {
                return;
            }
            if (!s.arrived) {
                s.arrived = true;
                s.cameOut = a_player->GetPosition();
                s.apart = 0;  // the wait is from here, not through the loading
            }
            const float behind = s.herLast.GetDistance(s.playerLast);
            const float after = ThroughDoorAfter(behind);
            if (after >= 0.0f && s.apart * kEvery < after) {
                return;
            }
            s.brought = true;
            if (after < 0.0f) {
                SKSE::log::info("Walk: {} was {:.0f} behind, too far to come through the door", a_who->GetDisplayFullName(),
                                behind);
            } else if (WeddingPlan::BringAfter(a_who, a_player, s.cameOut, kCameOutNear)) {
                SKSE::log::info("Walk: {} did not come through with the player, so is brought through the door after "
                                "{:.1f} s; the player has gone {:.0f} from it",
                                a_who->GetDisplayFullName(), s.apart * kEvery, a_player->GetPosition().GetDistance(s.cameOut));
            } else {
                SKSE::log::info("Walk: no door within {:.0f} of where the player came out; {} is left where they are",
                                kCameOutNear, a_who->GetDisplayFullName());
            }
        }

        // Main thread.
        void Look(std::uint32_t a_walk) {
            const auto id = g_who.load();
            if (a_walk != g_walk.load() || id == 0) {
                return;
            }
            // Menus and an alt-tab: nothing moves, and nothing is counted.
            auto* ui = RE::UI::GetSingleton();
            if (ui && ui->GameIsPaused()) {
                g_state.seen = false;
                g_state.faced = false;
                return;
            }
            auto* form = RE::TESForm::LookupByID(id);
            auto* actor = form ? form->As<RE::Actor>() : nullptr;
            auto* player = RE::PlayerCharacter::GetSingleton();
            if (!actor || !player) {
                SKSE::log::warn("Walk: {:08X} is nowhere to be found; no longer watching", id);
                g_who = 0;
                SAHold::Release(id, SAHold::kWalking);
                Tell(nullptr, "they are gone", false);
                return;
            }
            auto& s = g_state;
            if (s.walk != a_walk) {
                StopTurning(actor, player);
                s = State{};
                s.walk = a_walk;
                s.place = PlaceOf(*player);
            }
            if (const auto* why = Fighting(actor, player)) {
                End(actor, why, false);
                return;
            }
            bool told = false;
            if (const auto* why = Ended(actor, player, told)) {
                End(actor, why, told);
                return;
            }

            // A door. The engine forgets the offset when either body is
            // rebuilt on the far side, so it is asked for again once both are
            // there, and once more a moment later.
            const auto now = std::chrono::steady_clock::now();
            const auto place = PlaceOf(*player);
            if (place != s.place) {
                SKSE::log::info("Walk: the player went from {:08X} to {:08X}; {} was {:.0f} away", s.place, place,
                                actor->GetDisplayFullName(), s.herLast.GetDistance(s.playerLast));
                s.place = place;
                s.placed = false;
                s.apart = 0;
                s.arrived = false;
                s.brought = false;
            }
            if (!player->Is3DLoaded() || !actor->Is3DLoaded() || PlaceOf(*actor) != place) {
                s.placed = false;
                s.seen = false;
                s.faced = false;
                s.meeting = Meeting{};
                Together(actor, player, false);
                if (now - s.when < std::chrono::duration<float>(kEvery)) {
                    return;
                }
                s.when = now;
                if (++s.apart == kNotComing) {
                    SKSE::log::warn("Walk: {} is not where the player is after ten seconds ({:08X}{})",
                                    actor->GetDisplayFullName(), PlaceOf(*actor),
                                    actor->Is3DLoaded() ? "" : ", not loaded");
                }
                if (PlaceOf(*actor) != place) {
                    ComeAfter(actor, player);
                }
                return;
            }
            Face(actor, player);
            if (s.placed && !s.resume && now - s.when < std::chrono::duration<float>(kEvery)) {
                return;
            }
            const bool arrived = s.apart > 0 || !s.placed;
            if (s.apart > 0) {
                SKSE::log::info("Walk: {} is here too, after {:.1f} s apart", actor->GetDisplayFullName(),
                                s.apart * kEvery);
                s.apart = 0;
            }

            const auto  here = player->GetPosition();
            const auto  there = actor->GetPosition();
            const auto  dx = there.x - here.x;
            const auto  dy = there.y - here.y;
            const auto  heading = player->GetAngleZ();
            const float ahead = dx * std::sin(heading) + dy * std::cos(heading);
            const float right = dx * std::cos(heading) - dy * std::sin(heading);
            const float away = here.GetDistance(there);

            // Their real speeds, and hers along the way she faces.
            float playerSpeed = 0.0f;
            float turn = 0.0f;
            float herSpeed = 0.0f;
            float herForward = 0.0f;
            if (s.seen) {
                const float dt = std::max(0.05f, std::chrono::duration<float>(now - s.when).count());
                playerSpeed = std::hypot(here.x - s.playerLast.x, here.y - s.playerLast.y) / dt;
                turn = std::remainder(heading - s.headingLast, 6.2831853f) / dt;
                const float hx = (there.x - s.herLast.x) / dt;
                const float hy = (there.y - s.herLast.y) / dt;
                const float facing = actor->GetAngleZ();
                herSpeed = std::hypot(hx, hy);
                herForward = hx * std::sin(facing) + hy * std::cos(facing);
            }
            s.seen = true;
            s.when = now;
            s.herLast = there;
            s.playerLast = here;
            s.headingLast = heading;

            if (herSpeed > 20.0f && herForward < -0.5f * herSpeed) {
                ++s.backingInAll;
                if (++s.backing == 2) {
                    SKSE::log::debug("Walk: BACKWARDS at {:.0f} a second ({:.0f} right, {:.0f} ahead; her spot {:.0f} "
                                    "right, {:.0f} ahead), player {:.0f} a second",
                                    herSpeed, right, ahead, s.spot.right, s.spot.ahead, playerSpeed);
                }
            } else {
                s.backing = 0;
            }

            ++s.sinceAsked;
            // Standing together, there is no spot to keep to. Setting off again,
            // they keep their ground for this look while the player turns.
            const bool resuming = std::exchange(s.resume, false);
            const auto spot = s.together ? s.spot :
                                           SpotFor(right, ahead, playerSpeed > 20.0f || resuming,
                                                   resuming ? 2.0f * kSharp : turn, s.keep);
            // For the log: the way over, at every look, until it is right.
            if (s.keep.coming && herSpeed > 20.0f) {
                SKSE::log::debug("Walk: coming, {:.0f} away ({:.0f} right, {:.0f} ahead), {:.0f} a second; going {:.0f}, "
                                "facing {:.0f}, player at {:.0f}{}; spot {:.0f} right, {:.0f} ahead",
                                away, right, ahead, herSpeed,
                                std::atan2(s.facing.vx, s.facing.vy) * 57.3f, actor->GetAngleZ() * 57.3f,
                                std::atan2(-dx, -dy) * 57.3f, s.facing.round ? ", going round" : "", spot.right,
                                spot.ahead);
            }
            const bool moved =
                std::abs(spot.right - s.spot.right) > kSpotMoved || std::abs(spot.ahead - s.spot.ahead) > kSpotMoved;
            // Our heading should hold. If they stay turned away all the same,
            // the offset call's own turning speed is used instead (it is a
            // speed, not an angle, by the modders who measured it).
            const float off = AngleBetween(actor->GetAngleZ(), s.aim);
            if (std::abs(off) > 0.8f && herSpeed > 45.0f) {
                if (++s.stuck == kStuckAfter && !s.bySpeed) {
                    s.bySpeed = true;
                    SKSE::log::warn("Walk: turning them does not hold ({:.0f} degrees off for {:.1f} s); turning by "
                                    "speed instead",
                                    off * 57.3f, kStuckAfter * kEvery);
                }
            } else {
                s.stuck = 0;
            }
            const float turnWanted = !s.bySpeed || std::abs(off) < 0.25f ? 0.0f : std::clamp(off * 7.0f, -20.0f, 20.0f);
            const bool  turning = std::abs(turnWanted - s.turnGiven) > 2.0f || (turnWanted == 0.0f) != (s.turnGiven == 0.0f);
            const bool lost = !s.together && away > kFarBehind && s.sinceAsked >= kRenewAfter;
            if (s.together && s.placed) {
                // Nothing to ask.
            } else if (arrived || resuming || moved || lost || turning || (s.askAgainIn > 0 && --s.askAgainIn == 0)) {
                if (arrived) {
                    s.askAgainIn = kSecondAsk;
                }
                if (lost) {
                    SKSE::log::debug("Walk: {} is {:.0f} away, so asked again", actor->GetDisplayFullName(), away);
                }
                Place(actor, player, spot, turnWanted);
            }

            if (s.looks++ % kLooksPerLine == 0) {
                SKSE::log::debug(
                    "Walk: {} is {:.0f} away ({:.0f} right, {:.0f} ahead, {:.0f} up), {:.0f} a second ({:.0f} "
                    "forward){}{}; player {:.0f} a second; spot {:.0f} right, {:.0f} ahead; {} spots given, {} looks "
                    "backwards{}; facing {:.0f} off at most, turned {:.0f} by us and {:.0f} by the game itself{}; head {} ({}), "
                    "claimed by {}, given back {} times; package {:08X}, sit state {}",
                    actor->GetDisplayFullName(), away, right, ahead, there.z - here.z, herSpeed, herForward,
                    actor->IsRunning() ? ", running" : "", actor->IsInCombat() ? ", IN COMBAT" : "", playerSpeed,
                    s.spot.right, s.spot.ahead, s.spots, s.backingInAll, s.together ? "; STANDING TOGETHER" : "", s.wrong * 57.3f,
                    s.turned * 57.3f, s.undone * 57.3f,
                    s.bySpeed ? ", BY SPEED" : "", s.headFree ? "free" : "ahead",
                    HeadIsFree(actor) ? "tracking" : "not tracking", HeadClaims(actor), s.headTaken,
                    actor->GetCurrentPackage() ? actor->GetCurrentPackage()->GetFormID() : 0u,
                    static_cast<int>(actor->AsActorState()->GetSitSleepState()));
                s.headTaken = 0;
                s.wrong = 0.0f;
                s.turned = 0.0f;
                s.undone = 0.0f;
            }
        }
    }

    std::uint32_t With() {
        return g_who.load();
    }

    std::string WhyNot(std::uint32_t a_formId) {
        if (g_who.load() != 0) {
            return "a walk is on already";
        }
        auto* player = RE::PlayerCharacter::GetSingleton();
        auto* form = a_formId ? RE::TESForm::LookupByID(a_formId) : nullptr;
        auto* who = form ? form->As<RE::Actor>() : nullptr;
        if (!player || !who || who == player || who->IsDead() || !who->Is3DLoaded() || !player->Is3DLoaded()) {
            return "they are not here";
        }
        if (Upbringing::RecordOf(a_formId) == 0) {
            const auto standing = Decorators::StandingOf(static_cast<std::int32_t>(a_formId));
            if (!standing || standing->tier < 0) {
                return "there is nothing between them to walk on";
            }
        }
        if (player->IsInCombat() || who->IsInCombat() || who->IsHostileToActor(player) ||
            who->AsActorState()->IsBleedingOut()) {
            return "there is a fight";
        }
        if (who->AsActorState()->GetSitSleepState() == RE::SIT_SLEEP_STATE::kIsSleeping) {
            return "they are asleep";
        }
        if (player->IsOnMount() || who->IsOnMount()) {
            return "one of them is riding";
        }
        if (Ceremony::Officiant()) {
            return "a wedding is going on";
        }
        if (Notices::PlayerInScene() || Notices::InScene(who)) {
            return "there is a scene";
        }
        return who->GetPosition().GetDistance(player->GetPosition()) > kSetOffWithin ? "they are too far off" : "";
    }

    void Watch(std::uint32_t a_formId) {
        const auto before = g_who.exchange(a_formId);
        if (before != 0 && before != a_formId) {
            // The walk is over: their head is their own again.
            SKSE::GetTaskInterface()->AddTask([before]() {
                auto* form = RE::TESForm::LookupByID(before);
                auto* actor = form ? form->As<RE::Actor>() : nullptr;
                StopTurning(actor, RE::PlayerCharacter::GetSingleton());
                if (actor) {
                    if (g_state.looking && actor->Is3DLoaded()) {
                        LookOver(actor, nullptr, false);
                    }
                    FreeHead(actor, true);
                }
                g_state.looking = false;
                g_state.headFree = true;
            });
        }
        const auto walk = ++g_walk;
        if (a_formId == 0) {
            return;
        }
        std::thread([walk]() {
            while (g_walk.load() == walk && g_who.load() != 0) {
                // One look at a time: tasks pile up while the game is out of
                // focus and then all run at once.
                auto* tasks = SKSE::GetTaskInterface();
                if (tasks && !g_asked.exchange(true)) {
                    tasks->AddTask([walk]() {
                        Look(walk);
                        g_asked = false;
                    });
                }
                std::this_thread::sleep_for(kFrame);
            }
        }).detach();
    }

    void Listen() {
        static Sink sink;
        auto*       events = RE::ScriptEventSourceHolder::GetSingleton();
        if (!events) {
            SKSE::log::error("Walk: no event source; a fight is only seen by how the two of them are");
            return;
        }
        events->AddEventSink<RE::TESHitEvent>(&sink);
        events->AddEventSink<RE::TESCombatEvent>(&sink);
        SKSE::log::info("Walk: a fight will end a walk");
    }

    void Heard(std::uint32_t a_speaker, std::uint32_t a_target, std::size_t a_letters) {
        const auto who = g_who.load();
        if (who == 0 || g_state.walk != g_walk.load() || a_letters == 0) {
            return;
        }
        if ((a_speaker == who && (a_target == 0x14 || a_target == 0)) || (a_speaker == 0x14 && a_target == who)) {
            g_state.talking = std::max(g_state.talking, SecondsToSay(static_cast<float>(a_letters)));
        } else if ((a_speaker == 0x14 && a_target != 0) || a_target == 0x14) {
            // The player is in talk with someone else, and is not to be turned
            // away from them; a while longer, for the answer.
            g_state.elsewhere = SecondsToSay(static_cast<float>(a_letters)) + 8.0f;
        }
    }

    void Revert() {
        Watch(0);
    }
}
