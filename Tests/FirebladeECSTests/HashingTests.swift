//
//  HashingTests.swift
//  FirebladeECSTests
//
//  Created by Christian Treffs on 16.10.17.
//

@testable import FirebladeECS
import Testing

/// SplitMix64 with a fixed seed: every run on every platform tests the same values.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

@Suite struct HashingTests {
    /// The number of bits in the lower half of a hash: 32 on 64-bit platforms, 16 on 32-bit platforms.
    private static let halfWidth = Int.bitWidth / 2

    /// 1000 component hashes that all differ in their lower half: the edge cases, then generated values.
    private static let componentHashes: [ComponentTypeHash] = {
        var generator = SeededGenerator(state: 2017)
        var hashes: [ComponentTypeHash] = [0, 1, 2, .max - 1, .max]
        var lowerHalves = Set(hashes.map { $0 & (1 << halfWidth - 1) })
        while hashes.count < 1000 {
            let hash = ComponentTypeHash(truncatingIfNeeded: generator.next())
            if lowerHalves.insert(hash & (1 << halfWidth - 1)).inserted {
                hashes.append(hash)
            }
        }
        return hashes
    }()

    /// Slot indices that fit into half an `Int` only change the upper half of the hash.
    /// Hashes of components that differ in their lower half can therefore never collide.
    @Test func collisionsInCriticalRange() {
        var hashes = Set<EntityComponentHash>()

        for index in 0..<min(1_000_000, 1 << Self.halfWidth) {
            let entityId = EntityIdentifier(index: UInt32(index), generation: 0)
            let componentHash = Self.componentHashes[index % Self.componentHashes.count]

            let hash = EntityComponentHash.compose(entityId: entityId, componentTypeHash: componentHash)

            #expect(hashes.insert(hash).inserted)
            #expect(EntityComponentHash.decompose(hash, with: componentHash) == entityId)
            #expect(EntityComponentHash.decompose(hash, with: entityId) == componentHash)
        }
    }

    /// For a single entity, different components never collide, whatever the slot index.
    @Test(arguments: [0, 1, 2, .max / 2, .max - 1, .max] as [EntityIdentifier.Index])
    func componentsOfOneEntityNeverCollide(index: EntityIdentifier.Index) {
        let entityId = EntityIdentifier(index: index, generation: 0)
        var hashes = Set<EntityComponentHash>()

        for componentHash in Self.componentHashes + [-1, .min] {
            let hash = EntityComponentHash.compose(entityId: entityId, componentTypeHash: componentHash)

            #expect(hashes.insert(hash).inserted)
            #expect(EntityComponentHash.decompose(hash, with: componentHash) == entityId)
            #expect(EntityComponentHash.decompose(hash, with: entityId) == componentHash)
        }
    }

    @Test func stringHashes() throws {
        let string = "EiMersaufEn1"

        #expect(StringHashing.bernstein_djb2(string) == 13_447_802_024_599_246_090)
        #expect(StringHashing.singer_djb2(string) == 5_428_736_256_651_916_664)
        #expect(StringHashing.sdbm(string) == 15_559_770_072_020_577_201)

        #expect(StringHashing.bernstein_djb2("gamedev") == 229_466_792_000_542)
        #expect(StringHashing.singer_djb2("gamedev") == 2_867_840_411_746_895_486)
        #expect(StringHashing.sdbm("gamedev") == 2_761_443_862_055_442_870)
    }
}
