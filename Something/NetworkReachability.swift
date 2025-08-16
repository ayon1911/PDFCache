import Network

enum NetworkReachability {
    private static let queue = DispatchQueue(label: "net.reachability")
    private static let monitor = NWPathMonitor()
    static private(set) var isConnected = false

    static func start() {
        monitor.pathUpdateHandler = { isConnected = ($0.status == .satisfied) }
        monitor.start(queue: queue)
    }
    static func stop() { monitor.cancel() }
}
