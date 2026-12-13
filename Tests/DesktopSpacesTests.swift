@main
enum DesktopSpacesTests {
    static func main() {
        let memberships: [UInt32: [UInt64]] = [1: [11], 2: [11], 3: [12], 4: [15], 5: [11, 15], 6: [0]]
        let spaces = DesktopSpaces(active: [11, 12]) { memberships[$0] ?? [] }
        precondition(spaces.isCurrent(1) == true && spaces.isCurrent(2) == true)
        precondition(spaces.matches(1, desktop: 11) && spaces.matches(2, desktop: 11))
        // A different monitor's current Space is not the anchor's Space.
        precondition(spaces.isCurrent(3) == true && !spaces.matches(3, desktop: 11))
        precondition(spaces.isCurrent(4) == false && !spaces.matches(4, desktop: 15))
        for number: UInt32 in [5, 6, 7] {
            precondition(spaces.isCurrent(number) == nil && !spaces.matches(number, desktop: 11))
        }
        let changed = DesktopSpaces(active: [15]) { memberships[$0] ?? [] }
        precondition(!changed.matches(1, desktop: 11) && !changed.matches(2, desktop: 11))
        print("DesktopSpacesTests passed")
    }
}
