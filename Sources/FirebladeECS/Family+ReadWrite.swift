//
//  Family+ReadWrite.swift
//  FirebladeECS
//
//  Created by Christian Treffs on 25.10.26.
//

// The fixed arity overloads of `forEach(reading:writing:)` (0 to 4 read, 0 to 4 written types) are generated into
// Generated/Family+ReadWrite.generated.swift by Scripts/generate-read-write-api.sh.

extension Family {
    /// Traps if `type` is not a required component of this family.
    ///
    /// The member list is the iteration domain, so only required types are guaranteed to exist for every member.
    @inlinable
    func requireRequired<T: Component>(_: T.Type) {
        precondition(filter.requires.contains(T.componentIndex), "component type is not required by the family")
    }
}

// MARK: - parameter pack fallback

extension Family {
    /// Iterates the members of this family with any number of read and written component types.
    ///
    /// This is the fallback for more than 4 read or 4 written types; fewer are served by the overloads with fixed arity,
    /// which are faster because their loop specializes. The contract is the one of those overloads (see
    /// the overload that reads 1 and writes 1 type), with two differences in shape:
    /// - `body` receives the written components first, as one `inout` tuple, then the read components. Swift can not
    ///   express `inout` pack parameters in a closure, and two packs in one closure type can not be inferred.
    /// - The written components are copied out of the storage into the tuple and back after `body` returned, so a
    ///   write is not visible in the storage before `body` returns.
    ///
    /// ```swift
    /// family.forEach(reading: A.self, B.self, C.self, D.self, E.self, writing: X.self, Y.self) { (written: inout (X, Y), a, b, c, d, e) in
    ///     written.0.value += a.value
    /// }
    /// ```
    ///
    /// Specialization is disabled for this slow path: the Swift 6.4 SIL GenericSpecializer crashes on it in release builds
    /// (`TypeSubstituter.transformPackElementType`).
    ///
    /// - Complexity: O(N) where N is the number of members, plus one hash lookup per component type.
    @inlinable
    @_disfavoredOverload
    @_semantics("optimize.sil.specialize.generic.never")
    public func forEach<each R: Component, each W: Component>(
        reading rTypes: repeat (each R).Type,
        writing wTypes: repeat (each W).Type,
        body: (inout (repeat each W), repeat each R) throws -> Void
    ) rethrows {
        _ = (repeat requireRequired((each R).self))
        _ = (repeat requireRequired((each W).self))
        switch nexus.backend {
        case let .sparseSet(sparse):
            try forEachPack(in: sparse, reading: repeat (each R).self, writing: repeat (each W).self, body: body)

        case let .archetype(archetype):
            try forEachPack(in: archetype, reading: repeat (each R).self, writing: repeat (each W).self, body: body)
        }
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    func forEachPack<each R: Component, each W: Component>(
        in sparse: Nexus.SparseSetStorage,
        reading rTypes: repeat (each R).Type,
        writing wTypes: repeat (each W).Type,
        body: (inout (repeat each W), repeat each R) throws -> Void
    ) rethrows {
        let members = memberIds
        guard !members.isEmpty else {
            return
        }
        let reads = (repeat Self.storage(in: sparse, (each R).self))
        let writes = (repeat Self.storage(in: sparse, (each W).self))
        sparse.lockDepth += 1
        _ = (repeat sparse.beginWrite((each W).componentIndex))
        _ = (repeat sparse.requireReadable((each R).componentIndex))
        var visited = 0
        defer {
            _ = (repeat sparse.endWrite((each W).componentIndex))
            sparse.lockDepth -= 1
            if visited > 0 {
                _ = (repeat nexus.emitModified((each W).self, count: visited))
            }
        }
        let entries = members.storage.dense
        try entries.withUnsafeBufferPointer { entries in
            for entry in entries {
                let key = entry.key
                let readValues = (repeat Self.value(of: each reads, at: key))
                let writePointers = (repeat Self.address(in: each writes, at: key))
                var written = (repeat Self.load(each writePointers))
                visited += 1
                // The write back uses an immutable copy: a pack expansion over a `var` tuple is an l-value (crashes SILGen on 6.2).
                // It is written out twice rather than in a local function: an optimized build fails SIL verification on a local
                // function capturing the packs (Swift 6.4.3 for Windows, an Asserts toolchain).
                do {
                    try body(&written, repeat each readValues)
                } catch {
                    let final = written
                    _ = (repeat Self.store(each final, to: each writePointers))
                    throw error
                }
                let final = written
                _ = (repeat Self.store(each final, to: each writePointers))
            }
        }
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    func forEachPack<each R: Component, each W: Component>(
        in archetype: Nexus.ArchetypeStorage,
        reading rTypes: repeat (each R).Type,
        writing wTypes: repeat (each W).Type,
        body: (inout (repeat each W), repeat each R) throws -> Void
    ) rethrows {
        guard !memberIds.isEmpty, let query = archetypeQuery(in: archetype) else {
            return
        }
        archetype.lockDepth += 1
        _ = (repeat archetype.beginWrite((each W).componentIndex))
        _ = (repeat archetype.requireReadable((each R).componentIndex))
        var visited = 0
        defer {
            _ = (repeat archetype.endWrite((each W).componentIndex))
            archetype.lockDepth -= 1
            if visited > 0 {
                _ = (repeat nexus.emitModified((each W).self, count: visited))
            }
        }
        for entry in query.tables {
            let table = entry.takeUnretainedValue()
            let readBases = (repeat Self.base(in: table, (each R).self))
            let writeBases = (repeat Self.base(in: table, (each W).self))
            for row in 0 ..< table.entities.count {
                let readValues = (repeat Self.value(of: each readBases, at: row))
                let writePointers = (repeat Self.address(of: each writeBases, at: row))
                var written = (repeat Self.load(each writePointers))
                visited += 1
                // The write back uses an immutable copy: a pack expansion over a `var` tuple is an l-value (crashes SILGen on 6.2).
                // It is written out twice rather than in a local function: an optimized build fails SIL verification on a local
                // function capturing the packs (Swift 6.4.3 for Windows, an Asserts toolchain).
                do {
                    try body(&written, repeat each readValues)
                } catch {
                    let final = written
                    _ = (repeat Self.store(each final, to: each writePointers))
                    throw error
                }
                let final = written
                _ = (repeat Self.store(each final, to: each writePointers))
            }
        }
    }

    /// The storage of a type that a non-empty family requires, so it exists.
    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func storage<T: Component>(in sparse: Nexus.SparseSetStorage, _ type: T.Type) -> Nexus.ComponentStorage<T> {
        guard let storage = sparse.existing(type, at: T.componentIndex) else {
            preconditionFailure("member without a required component storage")
        }
        return storage
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func value<T: Component>(of storage: Nexus.ComponentStorage<T>, at key: UInt32) -> T {
        let slot = storage.slot(of: key)
        precondition(slot >= 0, "member without a required component")
        return storage[slot]
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func address<T: Component>(in storage: Nexus.ComponentStorage<T>, at key: UInt32) -> UnsafeMutablePointer<T> {
        let slot = storage.slot(of: key)
        precondition(slot >= 0, "member without a required component")
        return storage.base + slot
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func base<T: Component>(in table: Nexus.ArchetypeTable, _ type: T.Type) -> UnsafeMutablePointer<T> {
        table.base(type, at: T.componentIndex)
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func value<T: Component>(of base: UnsafeMutablePointer<T>, at row: Int) -> T {
        base[row]
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func address<T: Component>(of base: UnsafeMutablePointer<T>, at row: Int) -> UnsafeMutablePointer<T> {
        base + row
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func load<T: Component>(_ pointer: UnsafeMutablePointer<T>) -> T {
        pointer.pointee
    }

    @inlinable
    @_semantics("optimize.sil.specialize.generic.never")
    static func store<T: Component>(_ value: T, to pointer: UnsafeMutablePointer<T>) {
        pointer.pointee = value
    }
}
