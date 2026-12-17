// SmartBoxServer.swift
// Lokalni WebSocket server na portu koji stranica ePorezi traži za SmartBox (17165, 20806, 65097).
// Sluša samo na loopback-u i prima samo vezu sa stranice ePorezi (Origin): inače bi bilo koji
// sajt mogao da šalje PIN-ove kartici i blokira je.

import Foundation
import Network
import os

final class SmartBoxServer: @unchecked Sendable {

    enum State: Equatable {
        case starting
        case listening(port: UInt16)
        /// Svi portovi su zauzeti (npr. pokrenut je pravi SmartBox) ili mreža nije dozvoljena.
        case unavailable(String)
    }

    static let ports: [UInt16] = [17165, 20806, 65097]
    static let allowedOrigins: Set<String> = ["https://eporezi.purs.gov.rs"]

    static func isAllowed(origin: String?) -> Bool {
        guard let origin else { return false }
        return allowedOrigins.contains(origin.lowercased())
    }

    private let queue = DispatchQueue(label: "rs.ekarta.smartbox")
    private let makeCard: () -> SmartBoxCard
    private let onState: (State) -> Void
    private let log = Logger(subsystem: "rs.ekarta", category: "smartbox")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: SmartBoxConnection] = [:]

    init(makeCard: @escaping () -> SmartBoxCard, onState: @escaping (State) -> Void) {
        self.makeCard = makeCard
        self.onState = onState
    }

    func start() {
        queue.async { self.listen(portIndex: 0) }
    }

    private func listen(portIndex: Int) {
        guard portIndex < Self.ports.count else {
            onState(.unavailable("Portovi \(Self.ports.map(String.init).joined(separator: ", ")) su zauzeti."))
            return
        }
        let port = Self.ports[portIndex]
        let listener: NWListener
        do {
            listener = try NWListener(using: Self.parameters(queue: queue), on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            log.error("listener \(port): \(error.localizedDescription, privacy: .public)")
            listen(portIndex: portIndex + 1)
            return
        }
        var ready = false
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                ready = true
                self.log.info("SmartBox sluša na \(port)")
                self.onState(.listening(port: port))
            case .failed(let error):
                self.log.error("listener \(port): \(error.localizedDescription, privacy: .public)")
                listener.cancel()
                self.listener = nil
                // Port zauzet → sledeći; pao posle rada (npr. buđenje iz sna) → ispočetka.
                self.queue.asyncAfter(deadline: .now() + (ready ? 2 : 0)) {
                    self.listen(portIndex: ready ? 0 : portIndex + 1)
                }
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        onState(.starting)
        listener.start(queue: queue)
    }

    private func accept(_ connection: NWConnection) {
        let session = SmartBoxSession(card: makeCard())
        let handler = SmartBoxConnection(connection: connection, session: session) { [weak self] id in
            self?.queue.async { self?.connections[id] = nil }
        }
        connections[ObjectIdentifier(handler)] = handler
        handler.start()
    }

    private static func parameters(queue: DispatchQueue) -> NWParameters {
        let websocket = NWProtocolWebSocket.Options()
        websocket.autoReplyPing = true
        websocket.maximumMessageSize = 4 * 1024 * 1024
        websocket.setClientRequestHandler(queue) { _, headers in
            let origin = headers.first { $0.name.caseInsensitiveCompare("Origin") == .orderedSame }?.value
            return NWProtocolWebSocket.Response(status: isAllowed(origin: origin) ? .accept : .reject,
                                                subprotocol: nil, additionalHeaders: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(websocket, at: 0)
        parameters.requiredInterfaceType = .loopback   // i 127.0.0.1 i ::1, ništa spolja
        parameters.acceptLocalOnly = true
        return parameters
    }
}

/// Jedna veza: ON_OPEN odmah, pa zahtev → odgovor. Kartica blokira, pa svaka veza ima svoj red.
private final class SmartBoxConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let session: SmartBoxSession
    private let queue = DispatchQueue(label: "rs.ekarta.smartbox.connection")
    private let onClose: (ObjectIdentifier) -> Void

    init(connection: NWConnection, session: SmartBoxSession, onClose: @escaping (ObjectIdentifier) -> Void) {
        self.connection = connection
        self.session = session
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.send(SmartBoxSession.onOpenMessage())
                self.receive()
            case .failed, .cancelled:
                self.onClose(ObjectIdentifier(self))
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self else { return }
            if error != nil { self.connection.cancel(); return }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                as? NWProtocolWebSocket.Metadata
            switch metadata?.opcode {
            case .close?:
                self.connection.cancel()
                return
            case .text?:
                if let data, let text = String(data: data, encoding: .utf8), let reply = self.session.handle(text) {
                    self.send(reply)
                }
            default:
                break // binarne poruke original samo beleži
            }
            self.receive()
        }
    }

    private func send(_ text: String) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "smartbox", metadata: [metadata])
        connection.send(content: Data(text.utf8), contentContext: context, isComplete: true,
                        completion: .contentProcessed { _ in })
    }
}
