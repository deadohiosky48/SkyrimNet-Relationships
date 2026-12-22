// SNRelationships_API.h - read SkyrimNet Relationships from another SKSE plugin.
//
// Copy this one header into your project. It needs nothing else from us: the
// interface is a versioned struct of C function pointers, served by the export
// SNRelationships_RequestApi(version) in SkyrimNetRelationships.dll and found
// at runtime with GetModuleHandle/GetProcAddress. Without our DLL every
// request returns null; treat that as "Relationships not installed".
//
// READ ONLY. Nothing here changes a bond; the values are what the mod itself
// decides and shows on its dashboard.
//
// VERSIONING. A version is never changed in place: new members are appended
// in a new struct with a higher number, and Values only ever grows at the end
// (set Values::size before each call, and fields past what you passed are not
// written). An unknown version returns null.
//
// THREADS. From 2.7, every read (IsReady, GetValues, ListEnrolled, and all of
// version 2) is safe from any thread: the mod answers from its own copy, kept
// under a lock, so an answer can trail a change by about half a second (see
// TIMING). AddListener and RemoveListener are safe from any thread too.
// Listeners are called on the game thread. Before 2.7 (version 1 only), call
// from game-side code: an SKSE task, a game event sink, or a Papyrus native
// registered without the NoWait flag. A thread id is no test of which thread
// is the game's.
//
// TIMING. A change reaches listeners about half a second after the mod writes
// it, batched per person. While the game is paused (a menu, the console) the
// batch waits and goes out when play resumes; several changes to one person in
// that time arrive as one, and a value changed and changed back arrives as
// nothing.
//
// WHEN VALUES ARE THERE. After a game loads, the mod publishes everyone once,
// a few seconds after the load, and calls every listener with formId 0 and
// kReloaded. Before that, IsReady() is false and GetValues finds nobody. A
// load or a new game calls listeners with formId 0 and kUnloaded first.
//
// KNOWN LIMIT. Marriages, engagements and candidacies made by another mod
// (M.A.R.A.S.) are noticed at the mod's next check, up to about two game hours
// later, unless they happen through the mod's own marriage events.
//
// THIS FILE ONLY may be copied into your own project, changed, and distributed
// with your plugin, free of charge. The rest of SkyrimNet Relationships stays
// under its own licence (LICENSE in the repository).

#pragma once

#include <cstdint>

#ifndef SNREL_API_NO_LOADER
    #include <windows.h>
#endif

namespace SNREL_API {

    inline constexpr std::uint32_t kApiVersion1 = 1;
    inline constexpr std::uint32_t kApiVersion2 = 2;  // Relationships 2.7

    // One enrolled person, as the mod sees them now.
    struct Values {
        std::uint32_t size;             // = sizeof(Values), set by the caller
        std::uint32_t formId;           // the reference's FormID
        std::int32_t  tier;             // 0 Stranger, 1 Acquaintance, 2 Friend, 3 Confidant, 4 Lover, 5 Beloved (Spouse before 2.5)
                                        // (also the rank in faction SNRom_Bond, SNRom_Integration.esl 0xD63).
                                        // Never below 0: someone below Stranger reads 0 here. See standing.
        std::int32_t  points;           // the bond's points; a tier is 500. From 2.2 they can be negative,
                                        // down to -2000: -500 and below is Disliked (see standing)
        std::int32_t  sparked;          // 1 on the romantic track, 0 platonic
        std::int32_t  stance;           // the player's answer when asked: -1 no, 0 not yet, 1 yes
        std::int32_t  romanceEnded;     // 1 when a romance between them has ended
        std::int32_t  endedAtMinutes;   // when it ended, in game minutes (game days x 1440); -1 never
        std::int32_t  commitment;       // 0 none, 1 marriage candidate, 2 engaged, 3 married to the player
        std::int32_t  orientation;      // who they are drawn to: 0 no one, 1 men, 2 women, 3 both
        std::int32_t  orientationBasis; // 0 not known, 1 implied, 2 stated
        std::int32_t  intimacyRank;     // their disposition: 0 casual, 1 romantic, 2 guarded, 3 never
        std::int32_t  intimacyGate;     // 1 when intimacy with the player is open now
        std::int32_t  followingSinceMinutes;  // first seen following, in game minutes; -1 never

        // Appended in 2.2. Check size: an older DLL leaves it unwritten.
        std::int32_t  standing;         // the signed tier, -3 to 5: 0-5 as tier, and below Stranger
                                        //  -1 Disliked:  cold and distant. Civil when they must be, no more; avoids
                                        //                the player, would rather not travel with them.
                                        //  -2 Resentful: hurt and holding it. Wants the player kept away and others
                                        //                to know what they are like; acts against them indirectly
                                        //                (shutting them out, a word in the right ear), not with harm.
                                        //  -3 Enemy:     wishes the player ill and is waiting for the chance. The
                                        //                mod itself never makes them hostile; this is the tier
                                        //                where another mod may have them act against the player.
                                        // A first betrayal lands at -2 at most; -3 comes from mistreatment that
                                        // continues, or a further betrayal. (Rank 1-3 in faction SNRom_Enmity,
                                        // 0xD64, for -1 to -3.)
    };

    // What changed, as bits, for a listener.
    enum Changed : std::uint32_t {
        kTier            = 1u << 0,
        kPoints          = 1u << 1,
        kSparked         = 1u << 2,
        kStance          = 1u << 3,
        kRomanceEnded    = 1u << 4,   // romanceEnded or endedAtMinutes
        kCommitment      = 1u << 5,
        kOrientation     = 1u << 6,   // orientation or orientationBasis
        kIntimacyRank    = 1u << 7,
        kIntimacyGate    = 1u << 8,
        kFollowingSince  = 1u << 9,
        kStanding        = 1u << 10,  // 2.2: standing
        kEnrolled        = 1u << 16,  // newly enrolled (every value bit is set as well)
        kUnenrolled      = 1u << 17,  // no longer enrolled; GetValues now finds nobody
        kReloaded        = 1u << 24,  // formId 0: everyone's values are there after a load
        kUnloaded        = 1u << 25,  // formId 0: a load or new game began; nothing is there
    };

    // Called on the game thread. Keep it short. From 2.7 a listener may call
    // RemoveListener, its own handle included; before 2.7 it must not.
    using ChangeFn = void (*)(std::uint32_t formId, std::uint32_t changed, void* user);

    struct Api1 {
        std::uint32_t apiVersion;  // = kApiVersion1

        // True once the values for this game are published (see above).
        bool (*IsReady)();

        // One person. False when they are not enrolled, or before IsReady.
        bool (*GetValues)(std::uint32_t formId, Values* out);

        // Everyone enrolled, as FormIDs. Writes up to `capacity` and returns
        // how many there are in all, so a first call with capacity 0 sizes it.
        std::uint32_t (*ListEnrolled)(std::uint32_t* out, std::uint32_t capacity);

        // A change callback, until removed. Returns a handle; 0 on failure.
        std::uint32_t (*AddListener)(ChangeFn fn, void* user);
        void (*RemoveListener)(std::uint32_t handle);
    };

    // VERSION 2 (Relationships 2.7): everything in Api1, in the same order,
    // then what the person is to the player by family and marriage. With it,
    // one API covers both: the bond from GetValues, the family from
    // KinToPlayer. On null, ask for version 1 (the bond only); Kinship's own
    // API (SNKinship_API.h) still answers for the player's children.
    struct Api2 {
        std::uint32_t apiVersion;  // = kApiVersion2
        bool (*IsReady)();
        bool (*GetValues)(std::uint32_t formId, Values* out);
        std::uint32_t (*ListEnrolled)(std::uint32_t* out, std::uint32_t capacity);
        std::uint32_t (*AddListener)(ChangeFn fn, void* user);
        void (*RemoveListener)(std::uint32_t handle);

        // What a_formId (any reference: they need not be enrolled, nor
        // loaded) is to the player, as a JSON array of every relation that
        // holds, closest first:
        //
        //     [{ "relation": "spouse", "via": 0, "generation": 1,
        //        "adopted": false, "status": "married" },
        //      { "relation": "coparent", "via": 4278190080, "generation": 1,
        //        "adopted": false, "status": "" }]
        //
        // relation, closest first:
        //   spouse          married to the player; status "married" or
        //                   "separated", or "late" (died while married or
        //                   engaged)
        //   engaged         to the player; status "engaged"
        //   child           the player's son or daughter (Kinship, born or
        //                   adopted); via: their other parent, 0 unknown
        //   grandchild      a child's child, and further down: generation 2
        //                   is a grandchild, 3 a great-grandchild; via: their
        //                   parent, the player's descendant
        //   coparent        the other parent of a child of the player's; via:
        //                   a child they share (0 when the child is a record
        //                   with no body)
        //   stepchild       a spouse's child by someone else; via: the spouse
        //   parent_in_law   a spouse's parent; via: the spouse
        //   sibling_in_law  a spouse's brother or sister; via: the spouse
        //   former_spouse   divorced from the player; status "divorced", or
        //                   "late" once they have died
        // In-laws and stepchildren are a current spouse's (married or
        // separated), never a former one's. via is a reference's form id;
        // 0 when there is none. generation is 1 except for grandchild.
        // adopted: for child. status: "late" for anyone who has died,
        // otherwise as above, or "". Fields and relations are only ever
        // added: ignore any you do not know.
        //
        // "[]" for no relation. The bond is not here: read GetValues as well.
        // Family comes from Kinship (the player's children), the game's
        // parent and child records (the rest) and the mod's marriage record,
        // the same sources as its family tree.
        //
        // Returns the size the whole answer needs, its NUL included, and
        // writes it into a_out only when a_size is at least that (otherwise,
        // when a_size > 0, it writes an empty string: never half an answer).
        // Call with a null a_out (or a_size 0) to learn the size. Returns 0
        // before IsReady, when nothing is there yet. The copy is rebuilt when
        // the family can change (a load, a marriage, Kinship's births and
        // growing up), so the answer can change between the two calls: if
        // the second returns more than you gave, ask again.
        std::uint32_t (*KinToPlayer)(std::uint32_t formId, char* out, std::uint32_t size);

        // Every significant date the mod knows, as a JSON array: what its
        // calendar shows, for a story keyed off an anniversary, a birthday
        // or a wedding day. By game day, oldest first, then the holidays in
        // the year's order:
        //
        //     [{ "kind": "wedding", "formId": 20, "other": 0,
        //        "gameDay": 41.6, "year": 201, "month": 7, "day": 30,
        //        "yearly": true, "status": "married", "exact": true },
        //      { "kind": "holiday", "formId": 0, "other": 0, "gameDay": null,
        //        "year": null, "month": 1, "day": 16, "yearly": true,
        //        "name": "Heart's Day" }]
        //
        // kind:
        //   wedding          a marriage to the player was made; formId the
        //                    spouse; status what it is now ("married",
        //                    "separated", "widowed", "divorced"); exact false
        //                    when the day is when it was first seen rather
        //                    than made (a marriage made by another mod)
        //   wedding_planned  the day a wedding is planned for; formId the
        //                    betrothed; hour (0-23, -1 not set) and place
        //   engagement       the day they became engaged, while they are
        //   birth            a child of the player's was born (Kinship; a
        //                    known birth only); formId the child (0: a record
        //                    with no body), other their other parent, name
        //   divorce          the day a divorce was granted; formId the ex
        //   widowed          the day a spouse or betrothed was found dead
        //   joined           the day someone first joined the player's bonds
        //                    (enrolled, or a spark began); formId them; while
        //                    they are enrolled. exact false when the day is
        //                    an estimate, for a bond made before join days
        //                    were kept
        //   holiday          a holiday of Tamriel; name (English), month, day
        // formId, other: reference form ids, 0 for none. gameDay: the game
        // day (GetCurrentGameTime; the whole part is the day). year, month
        // (0 Morning Star .. 11 Evening Star), day (1-31): its date, Tamriel's
        // reckoning (twelve months of 31, 28, 31, 30, 31, 30, 31, 31, 30, 31,
        // 30, 31 days; no leap years). yearly: it comes round every year on
        // the same month and day (a wedding while the marriage stands, a
        // birthday, a joining, a holiday). Kinds and fields are only ever
        // added: ignore any you do not know.
        //
        // Size, NUL and threads as KinToPlayer; rebuilt with it, and when a
        // wedding day is set or put off.
        std::uint32_t (*ListDates)(char* out, std::uint32_t size);
    };

#ifndef SNREL_API_NO_LOADER
    // Null when SkyrimNet Relationships is not installed, or older than 2.7.
    inline const Api2* RequestApi2() {
        const HMODULE mod = GetModuleHandleW(L"SkyrimNetRelationships.dll");
        if (!mod) return nullptr;
        using RequestFn = const void* (*)(std::uint32_t);
        const auto request = reinterpret_cast<RequestFn>(GetProcAddress(mod, "SNRelationships_RequestApi"));
        if (!request) return nullptr;
        return static_cast<const Api2*>(request(kApiVersion2));
    }

    // Null when SkyrimNet Relationships is not installed, or older than 2.1.
    inline const Api1* RequestApi1() {
        const HMODULE mod = GetModuleHandleW(L"SkyrimNetRelationships.dll");
        if (!mod) return nullptr;
        using RequestFn = const void* (*)(std::uint32_t);
        const auto request = reinterpret_cast<RequestFn>(GetProcAddress(mod, "SNRelationships_RequestApi"));
        if (!request) return nullptr;
        return static_cast<const Api1*>(request(kApiVersion1));
    }
#endif
}
