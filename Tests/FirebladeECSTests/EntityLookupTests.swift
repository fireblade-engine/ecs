//
//  EntityLookupTests.swift
//  FirebladeECSTests
//
//  Created by Christian Treffs on 23.12.26.
//

import FirebladeECS
import Testing

/// Stores looked up values the way client code does. Optional chaining tests such a stored optional in place.
private final class Selection {
    var entity: Entity?
}

/// Overwrites unused stack memory, so that the bytes a `nil` leaves unspecified are not zero by chance.
@inline(never)
private func scribbleOverUnusedStack() {
    withUnsafeTemporaryAllocation(byteCount: 16384, alignment: 16) { bytes in
        bytes.initializeMemory(as: UInt8.self, repeating: 0xAB)
        withExtendedLifetime(bytes) {}
    }
}

/// Generic code writes only the bytes that mark a `nil`. The other bytes keep the pattern of the memory.
@inline(never)
private func withNilOverPatternedMemory<Value, Result>(_: Value.Type, _ body: (UnsafeMutablePointer<Value?>) -> Result) -> Result {
    let memory = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<Value?>.size, alignment: MemoryLayout<Value?>.alignment)
    defer { memory.deallocate() }
    memory.initializeMemory(as: UInt8.self, repeating: 0xAB, count: MemoryLayout<Value?>.size)
    let pointer = memory.bindMemory(to: Value?.self, capacity: 1)
    pointer.initialize(to: nil)
    defer { pointer.deinitialize(count: 1) }
    return body(pointer)
}

@inline(never)
private func genericFirst<S: Sequence>(of elements: S, where predicate: (S.Element) -> Bool = { _ in true }) -> S.Element? {
    elements.first(where: predicate)
}

@Suite struct EntityLookupTests {
    private typealias Lookup = (name: String, find: ([Entity], Family<Position>) -> Entity?)

    /// Lookups that hand out an `Entity?` from generic code.
    private let lookups: [Lookup] = [
        ("family first(where:)", { $1.entities.first { _ in true } }),
        ("family generic first", { genericFirst(of: $1.entities) }),
        ("family next()", { var iterator = $1.entities.makeIterator(); return iterator.next() }),
        ("array first", { entities, _ in entities.first }),
        ("array last", { entities, _ in entities.last }),
        ("array first(where:)", { entities, _ in entities.first { _ in true } }),
        ("array last(where:)", { entities, _ in entities.last { _ in true } }),
        ("array popLast()", { entities, _ in var entities = entities; return entities.popLast() }),
        ("array min(by:)", { entities, _ in entities.min { $0.identifier.rawValue < $1.identifier.rawValue } }),
        ("array generic first", { entities, _ in genericFirst(of: entities) }),
        ("dictionary", { entities, _ in Dictionary(entities.map { (1, $0) }, uniquingKeysWith: { $1 })[1] }),
        ("array of optionals", { entities, _ in ([nil] + entities.map(Optional.some)).last.flatMap(\.self) }),
        ("optional map", { entities, _ in entities.first.map(\.self) })
    ]

    @Test(arguments: [Nexus.StorageKind.archetype, .sparseSet])
    func aLookupThatFindsNothingIsNilInEveryCheck(storage: Nexus.StorageKind) {
        let nexus = Nexus(storage: storage)
        let selection = Selection()
        for lookup in lookups {
            scribbleOverUnusedStack()
            selection.entity = lookup.find([], nexus.family(requires: Position.self))
            expectNil(selection, "\(lookup.name)")
        }
    }

    @Test(arguments: [Nexus.StorageKind.archetype, .sparseSet])
    func aLookupThatFindsAnEntityReturnsIt(storage: Nexus.StorageKind) {
        let nexus = Nexus(storage: storage)
        let entity = nexus.createEntity(with: Position(x: 1, y: 2))
        let selection = Selection()
        for lookup in lookups {
            scribbleOverUnusedStack()
            selection.entity = lookup.find([entity], nexus.family(requires: Position.self))
            #expect(selection.entity != nil, "\(lookup.name)")
            #expect(selection.entity?.identifier == entity.identifier, "\(lookup.name)")
            #expect(selection.entity?.get(Position.self)?.x == 1, "\(lookup.name)")
        }
    }

    @Test func nilEntityIsNilWhateverItsOtherBytesHold() {
        withNilOverPatternedMemory(Entity.self) { entity in
            #expect(entity.pointee == nil)
            #expect(entity.pointee?.identifier == nil)
        }
    }

    @Test func nilFamilyIsNilWhateverItsOtherBytesHold() {
        withNilOverPatternedMemory(Family<Position>.self) { family in
            #expect(family.pointee?.traits == nil)
        }
    }

    private func expectNil(_ selection: Selection, _ comment: Comment) {
        #expect(selection.entity == nil, comment)
        if let entity = selection.entity { Issue.record("if let found \(entity.identifier), \(comment)") }
        // Reading a component of a wrong entity would crash the test run, so it comes last.
        guard selection.entity?.identifier == nil else {
            Issue.record("optional chaining found an entity, \(comment)")
            return
        }
        #expect(selection.entity?.get(Position.self) == nil, comment)
    }
}
