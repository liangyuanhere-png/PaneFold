import Foundation
import Darwin

// Read-only, optional WindowServer queries. Never infer a Space from window
// geometry: an overflow window and a window on another desktop look alike.
struct DesktopSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias Membership = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static func lookup<T>(_ name: String, _ type: T.Type) -> T? {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }
    private static let connection = lookup("CGSMainConnectionID", Connection.self)
    private static let displays = lookup("CGSCopyManagedDisplaySpaces", Displays.self)
    private static let membership = lookup("CGSCopySpacesForWindows", Membership.self)

    let active: Set<UInt64>
    let spacesForWindow: (UInt32) -> [UInt64]

    static func current() -> Self? {
        guard let connection, let displays, let membership else { return nil }
        let client = connection()
        guard let screens = displays(client)?.takeRetainedValue() as? [[String: Any]] else { return nil }
        let active = Set(screens.compactMap { screen -> UInt64? in
            guard let space = screen["Current Space"] as? [String: Any],
                  let id = space["ManagedSpaceID"] as? NSNumber, id.uint64Value != 0 else { return nil }
            return id.uint64Value
        })
        guard !active.isEmpty else { return nil }
        return Self(active: active) { number in
            // All Spaces, including inactive ones, so multi-Space membership
            // cannot be mistaken for a single active desktop.
            let list = membership(client, 7, [number] as CFArray)?.takeRetainedValue() as? [NSNumber]
            return list?.map(\.uint64Value) ?? []
        }
    }

    func uniqueSpace(_ number: UInt32) -> UInt64? {
        let ids = spacesForWindow(number)
        guard ids.count == 1, let id = ids.first, id != 0 else { return nil }
        return id
    }

    func isCurrent(_ number: UInt32) -> Bool? {
        uniqueSpace(number).map(active.contains)
    }

    func matches(_ number: UInt32, desktop: UInt64) -> Bool {
        active.contains(desktop) && uniqueSpace(number) == desktop
    }
}
