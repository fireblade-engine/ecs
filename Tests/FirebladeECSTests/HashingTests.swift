//
//  HashingTests.swift
//  FirebladeECSTests
//
//  Created by Christian Treffs on 16.10.17.
//

@testable import FirebladeECS
import Testing

@Suite struct HashingTests {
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
