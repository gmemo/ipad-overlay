import Foundation
import Network

struct DiscoveredMac: Identifiable {
    let name: String
    let endpoint: NWEndpoint

    var id: String { name }
}

// Browses for Macs advertising the overlay service over Bonjour — including
// peer-to-peer (AWDL), so Macs show up even with no shared WiFi network.
final class Discovery {
    var onUpdate: (([DiscoveredMac]) -> Void)?

    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "overlay.browse")

    func start() {
        guard browser == nil else { return }
        let params = NWParameters()
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjour(type: "_ipadoverlay._tcp", domain: nil),
                          using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let macs = results
                .compactMap { result -> DiscoveredMac? in
                    guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                    return DiscoveredMac(name: name, endpoint: result.endpoint)
                }
                .sorted { $0.name < $1.name }
            self?.onUpdate?(macs)
        }
        b.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let error):
                print("[browse] failed: \(error) — restarting")
                self?.browser?.cancel()
                self?.browser = nil
                self?.queue.asyncAfter(deadline: .now() + 2) { self?.start() }
            default:
                break
            }
        }
        b.start(queue: queue)
        browser = b
    }
}
