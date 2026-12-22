#pragma once

#include <cstdint>
#include <string>

#include <nlohmann/json.hpp>

// WP-A (2.1): the read API for other SKSE plugins. Public header:
// include/SkyrimNetRelationships/SNRelationships_API.h, served by the export
// SNRelationships_RequestApi (Api.cpp). Other mods build against that
// header: a version in it is never changed in place.
//
// It reads the dashboard's read model (Model.h), which Papyrus keeps current
// from 2.1 even when nobody opens the dashboard: everyone once after a load,
// then each person as their values are written (SNRom_Bridge.ApiTouch). What
// the model does not hold - commitment, whether romance applies at all, the
// intimacy gate - is worked out here with the same display copies the
// dashboard uses (Display.h), which the developer view's "Check the display"
// compares against Papyrus in play.
//
// THREADS (2.7, decided 2026-12-13). Every exported
// read is safe from any thread: the values and the family are COPIES, built on
// the game thread (in SKSE tasks) and read under a lock. Thread ids are no test
// of which thread is the game's on SE (seen in play), so nothing here checks
// one. Changed/ChangedAll/Loaded/FamilyChanged/Signal may be called from any
// thread and only post an SKSE task; Reset takes the locks itself.
namespace SNRom::Api {

    // kDataLoaded: listens for Kinship's family events (a birth recorded, a
    // child grown up), which rebuild the family copy.
    void Register();

    // A row was pushed or dropped (Dashboard::PushNumbers, DropBond).
    void Changed(std::int32_t a_formId);
    // The MARAS / SeverActions / kin-guard facts were pushed, or a dashboard
    // refresh finished: anyone's derived values may have moved.
    void ChangedAll();
    // Papyrus finished publishing everyone after a load (SNRom_Native.ApiLoaded).
    void Loaded(std::int32_t a_count);
    // kPreLoadGame / kNewGame: nothing is there until Loaded.
    void Reset();
    // The family may have changed (a marriage state, a birth, a child grown),
    // or a significant date (a wedding day set or put off): the copies
    // KinToPlayer and ListDates answer from are rebuilt once, soon, on the
    // game thread. Calls that arrive together are folded into one rebuild.
    void FamilyChanged();
    // The interface table for a version, or null (the export calls this).
    const void* Request(std::uint32_t a_version);
    // DEV TOOL (SNRom_Native.ApiSelfTest): uses the API exactly as another
    // plugin would - the export looked up by name - logs what it reads, and
    // leaves a listener that logs every change it hears. From 2.7 it also
    // reads version 2 from a thread of its own, as a background caller would.
    void SelfTest();

    // MOMENT SIGNALS (2.7), for other mods to hear. An SKSE mod event a_name, sender the person, string
    // argument a_facts as a JSON object ("{}" when null), number 0. Sent from
    // an SKSE task; logged as sent. All off at once with kSignalsOn (Api.cpp).
    void Signal(const char* a_name, std::int32_t a_formId, nlohmann::json a_facts = nullptr);
}
