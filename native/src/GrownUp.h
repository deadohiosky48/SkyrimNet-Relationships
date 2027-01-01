#pragma once

#include <cstdint>

// GROWING UP KEEPS THE BOND (2.8, F3). When Kinship gives a child an adult
// body it is a new actor, and everything Relationships keeps is kept by
// reference: enrollment, points, tier, history, joining day, their character.
// It all stayed on the child body, which was then deleted, so a grown child
// the player was close to began again as a Stranger.
//
// ONLY A GROWING-UP THAT HAPPENS IN PLAY, once, as Kinship tells of it. Adults
// from before are left exactly as they are, their bond included (the author,
// 2026-12-23): nothing here ever looks back over Kinship's records.
namespace SNRom::GrownUp {

    // SNKin_GrewUp { record, refId (the adult), wasRefId (the child's body) }.
    // The co-save's part is moved here; StorageUtil and the text store are
    // Papyrus's, told with SNRom_BondMoves (sender the child's body, strArg the
    // adult's reference as Papyrus writes one). Main thread, and at once: the
    // child's body is deleted moments later.
    void HeardKinship(const char* a_name, const char* a_json);
}
