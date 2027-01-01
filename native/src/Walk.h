#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

// WALKING SIDE BY SIDE (2.8, feature 3). Agreed in conversation (the actions
// WalkTogether and WalkTogetherEnd). Papyrus begins and ends one
// (SNRom_Bridge.BeginWalk, EndWalk). The engine does the moving
// (KeepOffsetFromActor, called by SNRom_Native.WalkPlace); this decides the
// spot, renews it after a door, turns them to face where they are going
// (WalkSpot.h), ends it when it can go no further (WalkOver.h, and a fight),
// and says in the log where they are and whether they are walking backwards.
// The spot is looked at five times a second and the facing every frame, only
// while a walk is on.
namespace SNRom::Walk {

    // Walk with a_formId; 0 stops. Any thread.
    void Watch(std::uint32_t a_formId);

    // Who is walking with the player, or 0. Any thread.
    std::uint32_t With();

    // Why a_formId and the player could not set off together now, or "". One
    // walk at a time; anyone with a bond that is not a bad one, and the
    // player's own children. Whether they WANT to is theirs to say.
    std::string WhyNot(std::uint32_t a_formId);

    // A FIGHT ENDS A WALK, at its first sign: either of them in combat, hit or
    // hitting, the player drawing a weapon or beginning a blow, or either
    // dead. Held at the player's side, someone was cut down by the player's
    // own sword five seconds into a fight (the author, 2026-12-23). The game's
    // combat event alone is not enough: that fight never announced itself.
    // Listens from kDataLoaded on.
    void Listen();

    // SkyrimNet's dialogue: a line was said, so whoever is walking with the
    // player may look over (WalkGlance.h). Main thread.
    void Heard(std::uint32_t a_speaker, std::uint32_t a_target, std::size_t a_letters);

    void Revert();
}
