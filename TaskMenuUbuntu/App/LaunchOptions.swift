import Foundation

/// The testing switches, a subset of the Mac's and the iPhone's.
struct LaunchOptions: Equatable {
    struct Size: Equatable { var width: Int, height: Int }

    var isTesting = false
    var isDemo = false
    var isSignedOut = false
    var isOffline = false
    var hasConflict = false
    var hasTwoAccounts = false
    var listID: String?
    /// The window's content size, for screenshots.
    var size: Size?
    /// What GTK gets: the program, and the link that opened it.
    var applicationArguments: [String] = []

    init(arguments: [String]) {
        applicationArguments = Array(arguments.prefix(1))
        var rest = arguments.dropFirst()
        while let argument = rest.popFirst() {
            switch argument {
            case "--testing-window": isTesting = true
            case "--demo": isDemo = true
            case "--signed-out": isSignedOut = true
            case "--offline": isOffline = true
            case "--conflict": hasConflict = true
            case "--accounts": hasTwoAccounts = rest.popFirst() == "2"
            case "--list": listID = rest.popFirst()
            case "--size":
                let sides = (rest.popFirst() ?? "").split(separator: "x").compactMap { Int($0) }
                if sides.count == 2 { size = Size(width: sides[0], height: sides[1]) }
            default: applicationArguments.append(argument)
            }
        }
    }
}
