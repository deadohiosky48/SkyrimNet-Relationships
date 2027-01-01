#pragma once

#include <cstdint>
#include <string>

// WHO IS BUSY FOR INTELENGINE (2.8), read through its own interface when it is
// installed: our questions keep out of a story somebody has with the player
// (Stories.h), and a walk leaves alone whoever it has on an errand (Walk.h).
// Never a dependency: without it, or with one from before the interface,
// everyone is free.
//
// Main thread, in a running game.
namespace SNRom::IntelEngine {

    // What a person is doing for them ("task", "escorting", "waiting",
    // "to_player"); "" when they are free.
    std::string Doing(std::uint32_t a_formId);
}
