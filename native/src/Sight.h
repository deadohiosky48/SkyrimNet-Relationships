#pragma once

#include "PCH.h"

// Whether anything solid stands between two places.
namespace SNRom::Sight {

    // A ray from a_from to a_to through the camera's own collision, which
    // walls, floors and furniture stop and people do not. True when there is
    // no world to ask. Main thread.
    inline bool Clear(const RE::NiPoint3& a_from, const RE::NiPoint3& a_to) {
        auto* player = RE::PlayerCharacter::GetSingleton();
        auto* cell = player ? player->GetParentCell() : nullptr;
        auto* world = cell ? cell->GetbhkWorld() : nullptr;
        if (!world) {
            return true;
        }
        const float     s = RE::bhkWorld::GetWorldScale();
        RE::bhkPickData pick{};
        pick.rayInput.from = RE::hkVector4(a_from.x * s, a_from.y * s, a_from.z * s, 0.0f);
        pick.rayInput.to = RE::hkVector4(a_to.x * s, a_to.y * s, a_to.z * s, 0.0f);
        pick.rayInput.filterInfo.SetCollisionLayer(RE::COL_LAYER::kCameraSphere);
        {
            RE::BSReadLockGuard lock(world->worldLock);
            world->PickObject(pick);
        }
        return !pick.rayOutput.HasHit();
    }
}
