#pragma once

#include <cstdint>
#include <string>

// MAY THIS PERSON TAKE THIS ACTION NOW (2.7, E1 of the plan's seventh
// feature). One decorator, snrom_may(currentActor, "<ActionName>"), "yes" or
// "no", for SkyrimNet's action eligibility rules: until SkyrimNet API 18 a
// decorator of ours could not take part in one, so every action was gated by
// faction ranks alone, and a rank says only a coarse state. The model was
// offered actions that cannot apply: agreeing to a divorce nobody asked for,
// reconciling with nothing to reconcile, a petition before a refusal's wait
// was over. Each one offered in vain is one more it can pick wrongly.
//
// An action's YAML adds the rule beside its faction rules, which stay. The
// answer is the WORD "yes" or "no", never true/false. Measured in play
// (wpm117, Laila, by probing the eligibility cache): SkyrimNet's eligibility
// check reads a decorator's "true"/"false" as a JSON boolean, and no
// expectedValue ever equals it - not true, "true", 1, nor contains "true",
// for our decorator or another mod's. Plain text compares as text ("" == ""
// passed) and a JSON object read by resultPath compares as a number. So:
//   - decoratorName: "snrom_may"
//     arguments: ["currentActor", "<its own name>"]
//     comparisonOperator: "=="
//     expectedValue: "yes"
//
// SkyrimNet calls it on its render and eligibility workers, caching each
// answer for the turn: it reads only our own records, under their locks, and
// the game's calendar, as the other decorators do. An action not in the
// table answers "yes": its faction rules decide, as before.
//
// SKYRIMNET 1.4 IS REQUIRED (the author, 2026-12-09). On an older SkyrimNet
// the decorator cannot be registered, a rule naming it never passes, and the
// actions that use it are never offered; the log says so at load.
namespace SNRom::May {

    // From Decorators::Register, kDataLoaded. a_api: SkyrimNet's
    // PublicGetVersion. False when it could not be registered.
    bool Register(int a_api);

    // The answer itself (also for the log and a probe). a_formId the actor.
    bool May(std::uint32_t a_formId, const std::string& a_action);
}
