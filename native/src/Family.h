#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include <nlohmann/json.hpp>

namespace RE {
    class Actor;
}

// A PERSON'S FAMILY, for their detail (2.5, Build B, M8b; the author,
// 2026-10-17). Two sources, never parsed from anyone's private files:
//
// - The game's own relationship records: parent and child, as the plugins
//   declare them (BGSRelationship with a family association whose parent and
//   child titles differ, which is ParentChild and not Siblings). Laila
//   Law-Giver's sons, for example. Read once at kDataLoaded.
// - Their children with the player, from SkyrimNet Kinship's read API
//   (SNKinship_RequestApi, Kinship 1.10). Absent Kinship, or before that
//   version, that half is empty.
namespace SNRom::Family {

    // kDataLoaded: the game's parent and child records, indexed.
    void Index();

    // The snapshot's family object for a_formId (a reference):
    //   { "parents":  [{ "name": "..." }],
    //     "children": [{ "name": "...", "child": "son"|"daughter"|"",
    //                    "withPlayer": bool, "otherParent": "...",
    //                    "stage": -1..5, "adopted": bool, "inWorld": bool }] }
    // stage: Kinship's 0 newborn to 5 adult; for the game's records 3 for a
    // child, 5 for anyone grown, which is all a record says. Main thread.
    nlohmann::json Of(std::int32_t a_formId);

    // Every child of the player's that Kinship records (API v2), for the
    // calendar's birthdays: [{ name, child, born (game days; 0 unknown),
    // bornKnown (born is the birth, not the day an existing child was recorded),
    // otherParent, adopted, stage, and from 2.7 refId and otherParentId:
    // reference form ids, 0 when unrecorded }]. Empty without Kinship 1.10.
    nlohmann::json PlayerChildren();

    // The same list as Kinship gives it, every field of it (2.8): record,
    // motherId, fatherId, motherKind and the rest (Kinship 1.13's AllChildren),
    // except that each parent's id is the one they have in this load order (Drift.h). Empty without Kinship 1.10.
    nlohmann::json KinshipChildren();

    // THE PLAYER'S DESCENDANTS (wpm47), for the roster's family filter and
    // its "Your daughter" lines. Their children from Kinship, by reference
    // (Kinship 1.10.0-dev4's refId); each further generation from the game's
    // parent and child records, down from each descendant's base. Read again
    // by RefreshKin, once per snapshot, before KinOf is asked. Main thread.
    void RefreshKin();

    // { "generation": 1 child, 2 grandchild, ..., "adopted": bool }, or null
    // for someone who is not the player's descendant. Spouses are not here:
    // the page has them from the marriage record. Main thread.
    nlohmann::json KinOf(std::int32_t a_formId);

    // A PERSON'S RELATIVES BY RELATION (wpm52), for guests named as family:
    // "mother", "father", "parents", "brother(s)", "sister(s)", "siblings",
    // "son(s)", "daughter(s)", "children" (also "kids"). From the game's
    // parent and child records (siblings are their parents' other children),
    // and for the player their children from Kinship. And the player's
    // spouses from the marriage record: the player's "wives", "husbands",
    // "spouses", and "sister-wives" or "co-wives" of anyone wed or engaged
    // to the player. The living only; empty for a relation it does not
    // know. Main thread.
    std::vector<RE::Actor*> Relatives(RE::Actor* a_of, const std::string& a_relation);

    // "female", "male", or "" when a_formId is no actor. Main thread.
    std::string SexOf(std::int32_t a_formId);

    // THE FAMILY TREE (2.6; the author, 2026-11-04), for the dashboard's tree
    // view, asked for when it opens and never polled. Branches by whom the
    // player had children with, every spouse included whether or not there
    // are any:
    //   { "you": { "formId", "name", "sex" },
    //     "partners": [{ "formId" (0: known by name only), "name", "sex",
    //                    "status": "married"|"separated"|"engaged"|"divorced"|
    //                              "late"|"coparent"|"alone",
    //                    "day" (wedding, or first child born; 0 unknown),
    //                    "dead", "children": [person], "theirs": [person],
    //                    "elders": [[person]] (their parents, then grandparents,
    //                    from the game's records), "siblings": [person] }] }
    //   person: { "formId" (0: a record with no body), "name", "sex", "stage",
    //             "kind": "born"|"adopted"|"theirs"|"descendant"|"elder"|"sibling", "inWorld",
    //             "dead", "with" (their other parent's name, or ""),
    //             "children": [person] }
    // "children" are the player's with that partner (Kinship); "theirs" the
    // partner's by someone else (the game's records); every person's own
    // children follow from the game's records, as deep as they go. Current
    // spouses first, then former, then other co-parents, then the player
    // alone; each group in the order they married or had children. Main
    // thread. a_log false: no log lines (the read API's family copy, Api.cpp,
    // rebuilds from it whenever the family can change).
    nlohmann::json Tree(bool a_log = true);
}
