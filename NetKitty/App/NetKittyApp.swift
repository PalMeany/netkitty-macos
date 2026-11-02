import SwiftTerm
import SwiftUI

@main
struct NetKittyApp: App {
    var body: some Scene {
        Window("NetKitty", id: "main") {
            Text(defaultServerUrl())
        }
    }
}
