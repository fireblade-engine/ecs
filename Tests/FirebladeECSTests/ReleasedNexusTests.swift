//
//  ReleasedNexusTests.swift
//  FirebladeECSTests
//
//  Created by Christian Treffs on 22.12.26.
//

import FirebladeECS
import Testing

// Debug builds only: release builds do not check, so there is nothing defined to expect. Exit tests are unavailable on
// iOS, tvOS, watchOS and WebAssembly.
#if DEBUG && (os(macOS) || os(Linux) || os(Windows))

    private func entityOfAReleasedNexus(_ storage: Nexus.StorageKind) -> Entity {
        Nexus(storage: storage).createEntity(with: Position(x: 1, y: 1))
    }

    private func expectReleasedNexusMessage(_ result: ExitTest.Result?) {
        let stderr = String(decoding: result?.standardErrorContent ?? [], as: UTF8.self)
        #expect(stderr.contains("unowned reference"))
    }

    @Suite struct ReleasedNexusTests {
        @available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *)
        @Test func readingThroughAnEntityOfAReleasedNexusTraps() async {
            await expectReleasedNexusMessage(#expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                print(entityOfAReleasedNexus(.archetype).get(Position.self) as Any)
            })
            await expectReleasedNexusMessage(#expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                print(entityOfAReleasedNexus(.sparseSet).get(Position.self) as Any)
            })
        }

        @available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *)
        @Test func writingThroughAnEntityOfAReleasedNexusTraps() async {
            await expectReleasedNexusMessage(#expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                entityOfAReleasedNexus(.archetype).set(Position(x: 2, y: 2))
            })
            await expectReleasedNexusMessage(#expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
                entityOfAReleasedNexus(.sparseSet).set(Position(x: 2, y: 2))
            })
        }
    }
#endif
