import Foundation

/// The New Rule wizard, as Termius has it: first the kind of forwarding with a picture of
/// where the traffic goes, then the fields. This is what the picture and the steps say;
/// the view only draws it.
enum ForwardWizard {
    enum Step: Int, CaseIterable {
        case kind, details

        var number: Int { rawValue + 1 }
        static var count: Int { allCases.count }
    }

    /// One plain sentence or two under the picture.
    static func summary(_ kind: ForwardForm.Kind) -> String {
        switch kind {
        case .local:
            "Reach a service the host can see as if it ran on this Mac. Apps here connect to a local port, and the host passes the traffic on."
        case .remote:
            "Let the server reach a service on this Mac or your network. The server listens on a port and sends what arrives back through the tunnel."
        case .dynamic:
            "Use the host as a SOCKS proxy. Point a browser or an app at the local port, and its traffic leaves from the host."
        }
    }

    // MARK: The picture

    struct Node: Equatable {
        enum Role: Equatable { case mac, host, destination, anywhere }

        let role: Role
        let title: String
        /// The address under the title: what listens there, or where traffic goes.
        let caption: String
        /// Where the forward listens for connections.
        let listens: Bool
    }

    struct Link: Equatable {
        let label: String
        /// The SSH connection itself, drawn as the tunnel.
        let isTunnel: Bool
    }

    /// Three nodes left to right with a link between each pair. Traffic goes the way
    /// `flowsRight` says: Local and Dynamic left to right, Remote right to left, from the
    /// server's port back to this Mac and on.
    struct Diagram: Equatable {
        let nodes: [Node]
        let links: [Link]
        let flowsRight: Bool
        /// For VoiceOver: the route in words.
        let spoken: String
    }

    /// The picture for a kind, with the addresses typed so far, so it follows the form.
    static func diagram(
        kind: ForwardForm.Kind, hostLabel: String?, bindAddress: String, bindPort: String,
        destAddress: String, destPort: String
    ) -> Diagram {
        let host = hostLabel.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        let listen = endpoint(bindAddress, bindPort, fallback: "a port")
        let target = endpoint(destAddress, destPort, fallback: "an address")
        let hostNode = Node(
            role: .host, title: host ?? "SSH host", caption: kind == .remote ? "Listens on \(listen)" : "Passes it on",
            listens: kind == .remote)
        switch kind {
        case .local:
            return Diagram(
                nodes: [
                    Node(role: .mac, title: "This Mac", caption: "Listens on \(listen)", listens: true),
                    hostNode,
                    Node(role: .destination, title: "Destination", caption: target, listens: false),
                ],
                links: [Link(label: "SSH", isTunnel: true), Link(label: "", isTunnel: false)],
                flowsRight: true,
                spoken: "Apps on this Mac connect to \(listen). The traffic goes through \(host ?? "the host") to \(target).")
        case .remote:
            return Diagram(
                nodes: [
                    Node(role: .destination, title: "Destination", caption: target, listens: false),
                    Node(role: .mac, title: "This Mac", caption: "Passes it on", listens: false),
                    hostNode,
                ],
                links: [Link(label: "", isTunnel: false), Link(label: "SSH", isTunnel: true)],
                flowsRight: false,
                spoken: "\(host ?? "The host") listens on \(listen). The traffic comes back to this Mac and goes on to \(target).")
        case .dynamic:
            return Diagram(
                nodes: [
                    Node(role: .mac, title: "This Mac", caption: "SOCKS on \(listen)", listens: true),
                    hostNode,
                    Node(role: .anywhere, title: "Any address", caption: "Wherever apps ask", listens: false),
                ],
                links: [Link(label: "SSH", isTunnel: true), Link(label: "", isTunnel: false)],
                flowsRight: true,
                spoken: "A SOCKS proxy on \(listen). Apps that use it reach any address from \(host ?? "the host").")
        }
    }

    /// `127.0.0.1:8080`, `:8080` with no address, the fallback with no port.
    private static func endpoint(_ address: String, _ port: String, fallback: String) -> String {
        let address = address.trimmingCharacters(in: .whitespaces)
        let port = port.trimmingCharacters(in: .whitespaces)
        guard !port.isEmpty else { return address.isEmpty ? fallback : "a port on \(address)" }
        let shown = address.contains(":") ? "[\(address)]" : address
        return "\(shown):\(port)"
    }
}

extension ForwardForm {
    /// The fields of the form, in the order they are filled in.
    enum Field: CaseIterable {
        case label, host, bindAddress, bindPort, destAddress, destPort
    }

    /// What is wrong with each field, for the message under it. Empty when the rule can be
    /// saved. `problem` is the first of these.
    static func problems(
        kind: Kind, label: String, hostId: String, bindAddress: String, bindPort: String,
        destAddress: String, destPort: String
    ) -> [Field: String] {
        var found: [Field: String] = [:]
        if label.trimmingCharacters(in: .whitespaces).isEmpty { found[.label] = "Give the rule a label." }
        if hostId.isEmpty { found[.host] = "Pick the host to forward through." }
        if bindAddress.trimmingCharacters(in: .whitespaces).isEmpty {
            found[.bindAddress] = "Enter a bind address."
        } else if kind == .dynamic, !isLoopback(bindAddress) {
            // The SOCKS proxy has no password, so anyone who can reach it uses the host.
            found[.bindAddress] = "A SOCKS proxy has no password, so keep it on 127.0.0.1."
        }
        if !isPort(bindPort) { found[.bindPort] = "The port to listen on is a number from 1 to 65535." }
        guard kind != .dynamic else { return found }
        if destAddress.trimmingCharacters(in: .whitespaces).isEmpty {
            found[.destAddress] = "Enter the destination address."
        }
        if !isPort(destPort) { found[.destPort] = "The destination port is a number from 1 to 65535." }
        return found
    }

    private static func isPort(_ text: String) -> Bool {
        guard let port = UInt16(text.trimmingCharacters(in: .whitespaces)) else { return false }
        return port > 0
    }
}
